#!/bin/bash
# SIGTERM, SIGINT and SIGHUP must be a deferred quit request: the handler only
# sets a flag, the main loop runs Com_Quit_f. Compiles code/sys/sys_quitreq.h on
# the host and checks the wiring in sys_main.c / sys_unix.c.
set -u
cd "$(dirname "$0")/.." || exit 1
FAIL=0
bad() { echo "FAIL: $*"; FAIL=1; }
ok() { echo "ok: $*"; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

cat > "$T/h.c" <<'C'
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "sys_quitreq.h"
int main(void) {
	int sigs[3] = { SIGTERM, SIGINT, SIGHUP }, i, n;
	for (i = 0; i < 3; i++) {
		sys_quitRequested = 0;
		signal(sigs[i], Sys_QuitRequestHandler);
		raise(sigs[i]);
		if (!sys_quitRequested) { printf("signal %d did not set the flag\n", sigs[i]); return 1; }
		for (n = 0; n < 5; n++) { signal(sigs[i], Sys_QuitRequestHandler); raise(sigs[i]); }   /* repeats must be harmless */
		if (sys_quitRequested != 1) return 2;
	}
	return 0;
}
C
CC=$(command -v cc || command -v gcc || command -v clang || true)
if [ -z "$CC" ]; then echo "skip: no host C compiler (handler harness not run)"
elif "$CC" -std=gnu89 -Wall -Werror -Icode/sys "$T/h.c" -o "$T/h" 2>"$T/err" && "$T/h"; then
	ok "TERM/INT/HUP (and repeats) only set the flag"
else bad "handler harness: $(cat "$T/err")"; fi

# handler body must not call anything
body=$(sed -n '/^static void Sys_QuitRequestHandler/,/^}/p' code/sys/sys_quitreq.h)
if grep -qE 'CL_Shutdown|SV_Shutdown|Sys_Exit|_exit|printf|malloc|SDL|exit *\(' <<<"$body"; then
	bad "quit-request handler calls teardown or unsafe functions"; else ok "handler body is flag-only"; fi

for s in SIGTERM SIGINT SIGHUP; do
	grep -q "signal( $s, Sys_QuitRequestHandler )" code/sys/sys_main.c \
		&& ok "$s -> Sys_QuitRequestHandler" || bad "$s not wired to the deferred handler"
	grep -E "signal\( *$s, *Sys_SigHandler" code/sys/*.c && bad "$s still on Sys_SigHandler"
done
grep -q 'if( sys_quitRequested )' code/sys/sys_main.c && grep -q 'Com_Quit_f( );' code/sys/sys_main.c \
	&& ok "main loop polls the flag and runs Com_Quit_f" || bad "main loop does not poll the flag"
for s in SIGILL SIGFPE SIGSEGV; do grep -q "signal( $s, Sys_SigHandler )" code/sys/sys_main.c || bad "$s lost its crash handler"; done
for s in SIGQUIT SIGTRAP SIGIOT SIGBUS; do grep -q "signal( $s, Sys_SigHandler )" code/sys/sys_unix.c || bad "$s lost its crash handler"; done
grep -q 'if( com_quitting )' code/sys/sys_main.c && ok "crash-path com_quitting guard kept" || bad "com_quitting guard missing"
echo; [ $FAIL = 0 ] && echo "test-deferred-quit: all hold" || echo "test-deferred-quit: FAILURES"
exit $FAIL
