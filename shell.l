/*
 * Operating Systems - Final Project: Mini Shell
 * shell.l: lexical analyzer (scanner).  COMPLETE - no changes needed.
 *
 * Turns the characters you type into tokens for the parser.
 * Operators do not need spaces around them: "ls|grep a>out" works.
 */

%option noyywrap nounput noinput always-interactive

%{
#include <string.h>
#include "y.tab.h"
%}

%%

\n              { return NEWLINE; }
[ \t]+          { /* skip spaces and tabs */ }

">>&"           { return GREATGREATAMP; }
">&"            { return GREATAMP; }
">>"            { return GREATGREAT; }
">"             { return GREAT; }
"<"             { return LESS; }
"|"             { return PIPE; }
"&"             { return AMP; }

[^ \t\n<>|&]+   {
                  /* Any run of non-special characters is a WORD.
                   * The copy is freed later by command_clear(). */
                  yylval.str = strdup(yytext);
                  return WORD;
                }

%%
