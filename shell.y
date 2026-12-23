/*
 * Operating Systems - Final Project: Mini Shell
 * shell.y: parser.  COMPLETE - no changes needed.
 *
 * Grammar:
 *   cmd [arg]* [ | cmd [arg]* ]* [ > f | >> f | < f | >& f | >>& f ]* [&]
 *
 * The actions below fill current_command, then call command_execute()
 * when a full line has been read.
 */

%{
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "command.h"

int  yylex(void);
void yyerror(const char *s);
%}

%union {
	char *str;
}

%token <str> WORD
%token NEWLINE GREAT GREATGREAT LESS PIPE AMP GREATAMP GREATGREATAMP

%%

goal:
	  lines
	;

lines:
	  lines line
	| /* empty */
	;

line:
	  pipeline io_list background_opt NEWLINE {
		command_execute(&current_command);
	  }
	| NEWLINE {
		prompt();
	  }
	| error NEWLINE {
		/* Bad syntax: throw away the half-built command. */
		yyerrok;
		if (current_simple) {
			simple_command_free(current_simple);
			current_simple = NULL;
		}
		command_clear(&current_command);
		prompt();
	  }
	;

pipeline:
	  pipeline PIPE simple_command
	| simple_command
	;

simple_command:
	  command_word arg_list {
		command_add_simple(&current_command, current_simple);
		current_simple = NULL;
	  }
	;

command_word:
	  WORD {
		current_simple = simple_command_new();
		simple_command_add_arg(current_simple, $1);
	  }
	;

arg_list:
	  arg_list WORD {
		/* Bonus: this is where "*" and "?" get expanded. */
		add_arg_with_wildcards(current_simple, $2);
	  }
	| /* empty */
	;

io_list:
	  io_list io_modifier
	| /* empty */
	;

io_modifier:
	  GREAT WORD {                          /* >   */
		command_set_file(&current_command.out_file, $2);
		current_command.append = 0;
	  }
	| GREATGREAT WORD {                     /* >>  */
		command_set_file(&current_command.out_file, $2);
		current_command.append = 1;
	  }
	| LESS WORD {                           /* <   */
		command_set_file(&current_command.in_file, $2);
	  }
	| GREATAMP WORD {                       /* >&  */
		command_set_file(&current_command.err_file, strdup($2));
		command_set_file(&current_command.out_file, $2);
		current_command.append = 0;
	  }
	| GREATGREATAMP WORD {                  /* >>& */
		command_set_file(&current_command.err_file, strdup($2));
		command_set_file(&current_command.out_file, $2);
		current_command.append = 1;
	  }
	;

background_opt:
	  AMP {
		current_command.background = 1;
	  }
	| /* empty */
	;

%%

void yyerror(const char *s)
{
	fprintf(stderr, "myshell: %s\n", s);
}
