#!/usr/bin/env bash
#
# Final Project - Mini Shell: automatic tests
#
# Usage:   make test            (builds ./shell first)
#     or:  ./tests.sh [path-to-shell]
#
# Each test feeds lines to your shell on stdin and checks the result:
# files it created, what it printed, how long it took, and whether it
# survived. Every test runs in a fresh temporary directory.
#
# Tests marked [bonus] do not count towards the main score.

SHELL_BIN=$(realpath "${1:-./shell}" 2>/dev/null)
if [ ! -x "$SHELL_BIN" ]; then
	echo "Cannot find an executable shell at '${1:-./shell}'. Run 'make' first."
	exit 2
fi

TIMEOUT=5          # seconds before a test counts as "hung"
pass=0; fail=0; bpass=0; bfail=0
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'; else G= R= Y= B= N=; fi

# ---------------------------------------------------------------- helpers

# new_dir: make a fresh test directory with a few known files, cd into it
new_dir() {
	T=$(mktemp -d "$ROOT/t.XXXX")
	cd "$T" || exit 2
	printf 'apple\nbanana\ncherry\navocado\n' > fruits.txt
	printf 'hello world\n' > in.txt
}

# run_shell "line1\nline2...": run the shell on these lines.
# Sets OUT (stdout+stderr), RC (exit code, 124 = timed out), ELAPSED (seconds).
run_shell() {
	local start end
	start=$(date +%s.%N)
	OUT=$(printf "$1" | timeout "$TIMEOUT" "$SHELL_BIN" 2>&1)
	RC=$?
	end=$(date +%s.%N)
	ELAPSED=$(awk "BEGIN{print $end - $start}")
}

# result <bonus 0|1> <name> <condition-result 0=ok> [hint]
result() {
	local bonus=$1 name=$2 ok=$3 hint=$4
	local tag="" ; [ "$bonus" = 1 ] && tag="${Y}[bonus]${N} "
	if [ "$ok" = 0 ]; then
		echo "  ${G}PASS${N}  $tag$name"
		if [ "$bonus" = 1 ]; then bpass=$((bpass+1)); else pass=$((pass+1)); fi
	else
		echo "  ${R}FAIL${N}  $tag$name"
		[ -n "$hint" ] && echo "        -> $hint"
		[ "$RC" = 124 ] && echo "        -> the shell did not finish within ${TIMEOUT}s (hang? open pipe end?)"
		if [ "$bonus" = 1 ]; then bfail=$((bfail+1)); else fail=$((fail+1)); fi
	fi
}

check()  { result 0 "$1" "$2" "$3"; }
bcheck() { result 1 "$1" "$2" "$3"; }

has()      { grep -qxF -- "$1" <<<"$OUT"; }      # OUT has this exact line
has_part() { grep -qF  -- "$1" <<<"$OUT"; }      # OUT contains this text
file_is()  { [ -f "$1" ] && [ "$(cat "$1")" = "$2" ]; }
lt() { awk "BEGIN{exit !($1 < $2)}"; }
ge() { awk "BEGIN{exit !($1 >= $2)}"; }

section() { echo; echo "${B}$1${N}"; }

# ======================================================== Part 2.1: processes
section "Part 2.1 - fork / exec / wait"

new_dir; run_shell 'echo hello\n'
has hello; check "single command: echo hello" $? "expected the line 'hello' in the output"

new_dir; run_shell 'ls\n'
has fruits.txt && has in.txt; check "command with no args: ls" $? "ls should list fruits.txt and in.txt"

new_dir; run_shell 'wc -l fruits.txt\n'
has_part "4 fruits.txt"; check "command with arguments: wc -l fruits.txt" $? "args[] not passed to execvp?"

new_dir; run_shell 'sleep 1\necho after\n'
ge "$ELAPSED" 1 && has after; check "foreground command is waited for (sleep 1)" $? "the shell must waitpid() for a foreground command"

new_dir; run_shell 'echo first\necho second\necho third\n'
[ "$(grep -xE 'first|second|third' <<<"$OUT" | tr '\n' ' ')" = "first second third " ]
check "output order of consecutive commands" $? "wait for each command before reading the next line"

new_dir; run_shell 'sleep 3 >& /dev/null &\necho after\n'
lt "$ELAPSED" 2 && has after; check "background command: sleep 3 & returns at once" $? "do not waitpid() when c->background is set"

new_dir; run_shell 'nosuchcommand_xyz\necho still-alive\n'
has still-alive; check "unknown command: error, shell survives" $? "a failed exec must end the child (exec_simple_command does _exit)"

new_dir; run_shell 'ls /proc/self/fd\n'
n=$(grep -cxE '[0-9]+' <<<"$OUT")
[ "$n" -ge 3 ] && [ "$n" -le 4 ]; check "no leaked file descriptors in the child" $? "child had $n fds (expected 0,1,2 and ls's own 3). Close saved_in/out/err in the child"

# ====================================================== Part 2.2: redirection
section "Part 2.2 - redirection"

new_dir; run_shell 'echo hi > out\n'
file_is out hi; check "> file" $? "out should contain exactly 'hi'"

new_dir; run_shell 'echo one > out\necho two > out\n'
file_is out two; check "> truncates an existing file" $? "use open_output_file(name, 0)"

new_dir; run_shell 'echo one > out\necho two >> out\n'
file_is out $'one\ntwo'; check ">> appends" $? "use open_output_file(name, c->append)"

new_dir; run_shell 'cat < in.txt\n'
has "hello world"; check "< file" $? "dup2 the input file onto fd 0"

new_dir; run_shell 'tr a-z A-Z < in.txt > out\n'
file_is out "HELLO WORLD"; check "< file and > file together" $?

new_dir; run_shell 'echo a > f\necho visible\n'
file_is f a && has visible; check "shell's stdout restored after > file" $? "restore fd 1 with dup2(saved_out, 1) after forking"

new_dir; run_shell 'cat < in.txt > out\ncat < fruits.txt\n'
has banana; check "shell's stdin restored after < file" $? "restore fd 0 with dup2(saved_in, 0)"

new_dir; run_shell 'ls /no/such/dir >& err\n'
[ -s err ] && grep -qi "no such" err; check ">& sends stderr to the file" $? "for err_file, dup2(1, 2) in the last command"

new_dir; run_shell 'echo first >& err\nls /no/such/dir >>& err\n'
[ "$(head -1 err 2>/dev/null)" = first ] && grep -qi "no such" err; check ">>& appends stdout and stderr" $?

new_dir; run_shell 'ls /no/such/dir >& err\necho clean\n'
has clean && ! has_part "No such"; check "shell's stderr restored after >&" $? "restore fd 2 with dup2(saved_err, 2)"

new_dir; run_shell 'cat < nofile.txt\necho still-alive\n'
has still-alive; check "missing input file: error, shell survives" $? "if open_input_file() returns -1, skip the fork"

# ============================================================ Part 2.3: pipes
section "Part 2.3 - pipes"

new_dir; run_shell 'cat fruits.txt | grep an\n'
has banana && ! has apple; check "two commands: cat | grep" $?

new_dir; run_shell 'cat fruits.txt | grep a | wc -l\n'
grep -qxE ' *3' <<<"$OUT"; check "three commands: cat | grep | wc -l" $? "expected 3"

new_dir; run_shell 'cat fruits.txt | grep a | grep v | wc -l\n'
grep -qxE ' *1' <<<"$OUT"; check "four commands" $? "expected 1"

new_dir; run_shell 'cat fruits.txt | sort -r > out\n'
file_is out $'cherry\nbanana\navocado\napple'; check "pipe with > file on the last command" $?

new_dir; run_shell 'cat | tr a-z A-Z < in.txt\n'
has "HELLO WORLD"; check "pipe with < file on the first command" $?

new_dir; run_shell 'cat fruits.txt | grep an | wc -l > out\necho next\n'
grep -qxE ' *1' out 2>/dev/null && has next; check "pipe + > file, then shell continues" $?

new_dir; run_shell 'cat fruits.txt | cat | cat | cat\necho done\n'
[ "$RC" != 124 ] && has done && has cherry; check "pipeline ends (no open write end left)" $? "close every pipe end you dup2'd, in parent and child"

new_dir; run_shell 'cat fruits.txt|grep ch>out\n'
file_is out cherry; check "operators without spaces: cat f|grep ch>out" $?

new_dir; run_shell 'sleep 1 | echo x\n'
ge "$ELAPSED" 0.9; check "waits for the last command of the pipeline" $? "(informational) waitpid the last pid; bash also waits for all"

# ==================================================== Part 3: shell features
section "Part 3 - built-ins, signals, log"

# stdin stays open after "exit", so only the exit built-in can end the shell.
new_dir
mkfifo cmds
"$SHELL_BIN" < cmds > out.txt 2>&1 &
spid=$!
exec 7> cmds
printf 'exit\necho after-exit\n' >&7
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$spid" 2>/dev/null || break; sleep 0.2; done
kill -0 "$spid" 2>/dev/null; still=$?        # 0 = still running
exec 7>&-; wait "$spid" 2>/dev/null
OUT=$(cat out.txt); RC=0
has_part "Good bye!!" && ! has after-exit && [ "$still" != 0 ]; check "exit prints 'Good bye!!' and ends the shell" $? "handle exit in handle_builtin(), before fork"

new_dir; mkdir sub; run_shell 'cd sub\npwd\n'
has "$T/sub"; check "cd dir changes the shell's directory" $? "call chdir() in the shell, not in a child"

new_dir; mkdir sub; run_shell 'cd sub\necho x > made_here\n'
[ -f sub/made_here ]; check "cd affects the following commands" $?

new_dir; OLDHOME=$HOME; export HOME="$T"; run_shell 'cd /\ncd\npwd\n'; export HOME="$OLDHOME"
has "$T"; check "cd with no argument goes to \$HOME" $? "use getenv(\"HOME\")"

new_dir; run_shell 'cd /no/such/dir\necho still-alive\n'
has still-alive && [ "$(grep -ci 'no such' <<<"$OUT")" -ge 1 ]; check "cd to a missing dir prints an error" $? "perror(\"cd\")"

# Ctrl-C: send SIGINT to the shell's whole process group (like a terminal does).
new_dir
mkfifo cmds
start=$(date +%s.%N)
setsid "$SHELL_BIN" < cmds > out.txt 2>&1 &
spid=$!
exec 7> cmds
printf 'sleep 10\n' >&7
sleep 0.5
kill -INT -- "-$spid" 2>/dev/null
sleep 0.3
printf 'echo alive\nexit\n' >&7; exec 7>&-
( sleep "$TIMEOUT"; kill -9 "$spid" 2>/dev/null ) & killer=$!
wait "$spid" 2>/dev/null; kill "$killer" 2>/dev/null
OUT=$(cat out.txt); RC=0; ELAPSED=$(awk "BEGIN{print $(date +%s.%N) - $start}")
has alive; check "Ctrl-C does not kill the shell" $? "signal(SIGINT, SIG_IGN) in setup_signals()"
has alive && lt "$ELAPSED" 5; check "Ctrl-C still kills the running program (sleep 10)" $? "exec_simple_command() resets SIGINT; do not block it yourself"

new_dir; run_shell 'true\nfalse\nls /no/such/dir\n'
n=$(grep -c "terminated" shell.log 2>/dev/null)
[ "${n:-0}" -ge 3 ]; check "shell.log: one line per finished child" $? "found ${n:-0} lines, expected 3. Call log_child_exit()"

new_dir; mkdir sub; run_shell 'cd sub\ntrue\n'
[ "$(grep -c terminated shell.log 2>/dev/null)" = 1 ] && [ ! -f sub/shell.log ]; check "shell.log stays where the shell started (after cd)" $?

# Zombies: keep the shell alive and look at its children.
new_dir
mkfifo cmds
"$SHELL_BIN" < cmds > /dev/null 2>&1 &
spid=$!
exec 7> cmds
printf 'sleep 0.2 &\necho ran > marker\n' >&7
sleep 1
z=$(ps -o stat= --ppid "$spid" 2>/dev/null | grep -c Z)
printf 'exit\n' >&7; exec 7>&-; wait "$spid" 2>/dev/null
RC=0; [ -f marker ] && [ "$z" = 0 ]; check "finished background child is reaped (no zombie)" $? "SIGCHLD handler: while (waitpid(-1, &status, WNOHANG) > 0)"

# ============================================================= Bonus: wildcards
section "Bonus - wildcards"

new_dir; touch a.c b.c x.h; run_shell 'echo *.c\n'
has "a.c b.c"; bcheck "echo *.c" $?

new_dir; touch a.c b.c x.h; run_shell 'echo ?.h\n'
has "x.h"; bcheck "echo ?.h" $?

new_dir; run_shell 'echo nomatch*\n'
has "nomatch*"; bcheck "no match keeps the word: echo nomatch*" $?

new_dir; touch .hidden vis; run_shell 'echo *\n'
has_part vis && ! has_part .hidden; bcheck "echo * hides dot-files" $?

new_dir; mkdir -p d1/x d2/y; run_shell 'echo d*/*\n'
has "d1/x d2/y"; bcheck "echo d*/* (directories)" $?

# ================================================================== summary
total=$((pass+fail))
echo
echo "${B}Result: $pass / $total passed${N}   (bonus: $bpass / $((bpass+bfail)))"
[ "$fail" = 0 ] && echo "${G}All required tests passed.${N}"
exit $(( fail > 0 ))
