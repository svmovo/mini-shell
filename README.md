# Mini Shell (C)

A small Unix shell written in C for the Operating Systems final project.

A flex scanner and a bison parser turn each input line into a command table; the executor
forks and execs the programs and wires up pipes, redirections and background jobs.

```
myshell> ls -al | grep command | grep command.c
myshell> ls -al > out
myshell> sleep 5 &
myshell> echo /etc/p*
```

## Features

- **Prompt** `myshell> ` (printed only when stdin is a terminal).
- **Run any program** found in `PATH` with its arguments: `fork` + `execvp` + `waitpid`.
- **Built-ins:** `cd [dir]` (no argument goes to `$HOME`) and `exit` (prints `Good bye!!`).
- **Redirection:** `>`, `>>`, `<`, `>&` (stdout and stderr to the same file), `>>&` (append).
- **Pipelines** of any length: `cat f | grep a | sort -r | wc -l`.
- **Background jobs** with `&`: the prompt comes back immediately.
- **Ctrl-C does not kill the shell**: `SIGINT` is ignored in the shell and restored to the
  default in every child, so the running program still dies.
- **No zombies:** a `SIGCHLD` handler reaps every finished child.
- **Wildcards** (bonus): `*` and `?`, including inside paths such as `echo /etc/p*`.
  Hidden files are skipped unless the pattern starts with a dot, and a pattern with no
  match is passed through unchanged.
- **Child log:** every finished child is appended to `shell.log`
  (`child 4812 terminated (exit 0)`), in the directory the shell started in.

Operators do not need spaces around them: `ls|grep a>out` works.

## Build and run

Needs `gcc`, `flex` and `bison`:

```sh
sudo apt install build-essential flex bison
make
./shell
```

## Tests

`tests.sh` feeds lines to the shell on stdin and checks the output, the files it created,
how long it took and whether it survived:

```sh
make test
```

Result on this code: **38 / 38 required tests passed, 5 / 5 bonus tests passed.**

## How it works

| File | Role |
| --- | --- |
| `shell.l` | Scanner: turns the line into `WORD` and operator tokens. |
| `shell.y` | Parser: fills one `Command` (an array of `SimpleCommand`, plus the file names, `append` and `background` flags) and calls `command_execute()`. |
| `executor.c` | `run_pipeline()` (fds, pipes, fork, wait), `handle_builtin()`, `setup_signals()` + the `SIGCHLD` handler, and the wildcard expansion. |
| `command.c` | The command table and its helpers, `open_input_file` / `open_output_file`, `exec_simple_command`, and the child log. |
| `command.h` | The two structures and the function prototypes. |

For `ls -al | grep cmd > out &` the table is:

```
count = 2
cmds[0] = { "ls",  "-al", NULL }
cmds[1] = { "grep", "cmd", NULL }
out_file = "out"   in_file = NULL   err_file = NULL
append = 0         background = 1
```

`run_pipeline()` saves `0`, `1` and `2` with `dup()`, then for each command `dup2()`s the
right pipe end (or the file) onto `0`/`1`, forks, and the child closes what it does not
need and calls `execvp()`. After the loop the saved descriptors are restored, and the last
pid is waited for unless the line ends with `&`.

## System calls and library functions used

| Call | Where | Why |
| --- | --- | --- |
| `fork` | `executor.c:79` | one child per command in the line |
| `execvp` | `command.c:153` | replace the child with the program, searching `PATH` |
| `waitpid` | `executor.c:108`, `executor.c:171` | wait for the last command; reap every finished child |
| `dup`, `dup2` | `executor.c:36-38`, `50`, `72`, `77`, `98-100` | save the shell's fds, then redirect `0`/`1`/`2` |
| `pipe` | `executor.c:65` | connect one command to the next |
| `open`, `close` | `command.c:131`, `command.c:142`, `executor.c:51`, `executor.c:73` | open the redirection files, close the extra descriptors |
| `chdir` | `executor.c:150` | `cd` inside the shell itself |
| `getenv` | `executor.c:147` | `$HOME` for a bare `cd` |
| `exit`, `_exit` | `executor.c:140`, `command.c:155` | leave the shell / leave a child without flushing inherited buffers |
| `signal`, `sigaction` | `executor.c:182`, `executor.c:188`, `command.c:152` | ignore `SIGINT` in the shell, reset it in children, handle `SIGCHLD` |
| `opendir`, `readdir`, `fnmatch` | `executor.c:219`, `executor.c:227`, `executor.c:233` | walk a directory and match names for the wildcards |
| `getcwd` | `command.c:165` | fix the `shell.log` path before any `cd` |

## Limits

No quoting, no variables, no `;` / `&&`, no job control (`jobs`, `fg`, `bg`), no `~`
expansion. Redirections must come after the last command of a pipeline, and bracket
patterns such as `[abc]` are not expanded.
