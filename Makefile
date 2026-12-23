# Final Project - Mini Shell (C version)
# Needs: sudo apt install build-essential flex bison

CC     = gcc
CFLAGS = -g -Wall -std=gnu11
LEX    = flex
YACC   = bison -y

all: shell

y.tab.c y.tab.h: shell.y
	$(YACC) -d shell.y

lex.yy.c: shell.l y.tab.h
	$(LEX) shell.l

shell: y.tab.c lex.yy.c command.c executor.c command.h
	$(CC) $(CFLAGS) -Wno-unused-function -o shell y.tab.c lex.yy.c command.c executor.c

test: shell
	./tests.sh ./shell

clean:
	rm -f shell lex.yy.c y.tab.c y.tab.h shell.log *.o

.PHONY: all clean test
