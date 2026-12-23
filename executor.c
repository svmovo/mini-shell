/*
 * Operating Systems - Final Project: Mini Shell
 * executor.c: runs the command table.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <dirent.h>
#include <fnmatch.h>
#include <sys/wait.h>

#include "command.h"

void log_init(void);
int  yyparse(void);

/* ================================================================== */
/* PART 2 - Execute the command table                                  */
/* ================================================================== */

/* Fork every command in the line and connect them with pipes. */
static void run_pipeline(Command *c)
{
	int fdin, fdout;
	int status;
	pid_t pid = -1;

	/* Print anything still in the buffer, so the child does not copy it. */
	fflush(stdout);

	/* Save the shell's own stdin, stdout and stderr. */
	int saved_in  = dup(0);
	int saved_out = dup(1);
	int saved_err = dup(2);

	/* The first command reads from the input file or from the terminal. */
	if (c->in_file)
		fdin = open_input_file(c->in_file);
	else
		fdin = dup(saved_in);

	for (int i = 0; i < c->count && fdin >= 0; i++) {
		int last = (i == c->count - 1);

		/* stdin of this command */
		dup2(fdin, 0);
		close(fdin);
		fdin = -1;
		pid = -1;

		/* stdout of this command */
		if (last) {
			if (c->out_file)
				fdout = open_output_file(c->out_file, c->append);
			else
				fdout = dup(saved_out);
			if (fdout < 0)
				break;
		} else {
			int fdpipe[2];
			if (pipe(fdpipe) < 0) {
				perror("pipe");
				break;
			}
			fdout = fdpipe[1];   /* this command writes here */
			fdin  = fdpipe[0];   /* the next command reads here */
		}
		dup2(fdout, 1);
		close(fdout);

		/* >& and >>& : stderr goes to the same file as stdout */
		if (last && c->err_file)
			dup2(1, 2);

		pid = fork();
		if (pid < 0) {
			perror("fork");
			if (!last)
				close(fdin);
			break;
		}
		if (pid == 0) {
			/* Child: close the fds it does not need, then run the program. */
			close(saved_in);
			close(saved_out);
			close(saved_err);
			if (!last)
				close(fdin);
			exec_simple_command(c->cmds[i]);
		}
	}

	/* Give the shell its own stdin, stdout and stderr back. */
	dup2(saved_in, 0);
	dup2(saved_out, 1);
	dup2(saved_err, 2);
	close(saved_in);
	close(saved_out);
	close(saved_err);

	/* Foreground: wait for the last command.
	 * If waitpid fails, the SIGCHLD handler already collected and logged it. */
	if (pid > 0 && !c->background) {
		if (waitpid(pid, &status, 0) == pid)
			log_child_exit(pid, status);
	}
}

void command_execute(Command *c)
{
	/* Empty line: nothing to do. */
	if (c->count == 0) {
		prompt();
		return;
	}

	/* exit and cd run inside the shell itself, everything else is forked. */
	if (!handle_builtin(c))
		run_pipeline(c);

	command_clear(c);
	prompt();
}

/* ================================================================== */
/* PART 3 - Built-in commands                                          */
/* ================================================================== */

/* Return 1 if the command was a built-in (and was handled), else 0. */
int handle_builtin(Command *c)
{
	char **args = c->cmds[0]->args;

	if (strcmp(args[0], "exit") == 0) {
		printf("Good bye!!\n");
		exit(0);
	}

	if (strcmp(args[0], "cd") == 0) {
		char *dir = args[1];

		if (dir == NULL)
			dir = getenv("HOME");
		if (dir == NULL)
			fprintf(stderr, "cd: HOME is not set\n");
		else if (chdir(dir) < 0)
			perror("cd");
		return 1;
	}

	return 0;
}

/* ================================================================== */
/* PART 3 - Signals                                                    */
/* ================================================================== */

/* Runs when a child ends: collect every finished child and log it. */
static void sigchld_handler(int sig)
{
	(void)sig;
	int saved_errno = errno;
	int status;
	pid_t pid;

	/* WNOHANG: return at once if no other child has finished. */
	while ((pid = waitpid(-1, &status, WNOHANG)) > 0)
		log_child_exit(pid, status);

	errno = saved_errno;
}

void setup_signals(void)
{
	struct sigaction sa;

	/* Ctrl-C must not kill the shell. */
	signal(SIGINT, SIG_IGN);

	memset(&sa, 0, sizeof sa);
	sa.sa_handler = sigchld_handler;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART;   /* do not interrupt reading the input */
	sigaction(SIGCHLD, &sa, NULL);
}

/* ================================================================== */
/* BONUS - Wildcards                                                   */
/* ================================================================== */

/* Compare two strings for qsort. */
static int compare(const void *a, const void *b)
{
	return strcmp(*(char **)a, *(char **)b);
}

/*
 * Add every path that matches the pattern.
 * prefix  = the part of the path already expanded, e.g. "/etc/"
 * pattern = the part still to expand,              e.g. "p*"
 */
static void expand(SimpleCommand *sc, const char *prefix, const char *pattern)
{
	char part[256];     /* the pattern up to the next '/' */
	char path[4096];
	const char *slash = strchr(pattern, '/');
	int len = slash ? (int)(slash - pattern) : (int)strlen(pattern);
	struct dirent *entry;

	if (len >= (int)sizeof part)
		return;
	memcpy(part, pattern, len);
	part[len] = '\0';

	DIR *dir = opendir(prefix[0] ? prefix : ".");
	if (dir == NULL)
		return;

	/* The pattern ended with '/', like "d*" followed by "/". */
	if (pattern[0] == '\0')
		simple_command_add_arg(sc, strdup(prefix));

	while ((entry = readdir(dir)) != NULL) {
		char *name = entry->d_name;

		/* Hide dot-files unless the pattern starts with a dot. */
		if (name[0] == '.' && part[0] != '.')
			continue;
		if (fnmatch(part, name, 0) != 0)
			continue;
		if (strlen(prefix) + strlen(name) + 2 > sizeof path)
			continue;

		strcpy(path, prefix);
		strcat(path, name);
		if (slash) {
			strcat(path, "/");
			expand(sc, path, slash + 1);   /* go one level deeper */
		} else {
			simple_command_add_arg(sc, strdup(path));
		}
	}
	closedir(dir);
}

/* Called by the parser for every argument after the command name. */
void add_arg_with_wildcards(SimpleCommand *sc, char *arg)
{
	int start = sc->argc;   /* the matches will be added from here */

	if (strchr(arg, '*') || strchr(arg, '?')) {
		if (arg[0] == '/')
			expand(sc, "/", arg + 1);
		else
			expand(sc, "", arg);
	}

	if (sc->argc == start) {
		/* No wildcard or no match: keep the word as it is. */
		simple_command_add_arg(sc, arg);
	} else {
		qsort(sc->args + start, sc->argc - start, sizeof(char *), compare);
		free(arg);
	}
}

/* ================================================================== */

int main(void)
{
	log_init();
	setup_signals();
	prompt();
	yyparse();
	printf("\nGood bye!!\n");   /* reached on Ctrl-D (end of input) */
	return 0;
}
