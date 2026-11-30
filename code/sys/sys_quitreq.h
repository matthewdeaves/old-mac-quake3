/*
Deferred quit request for SIGTERM, SIGINT and SIGHUP.

Included by sys_main.c only (and by tests/test-deferred-quit.sh, which compiles
it on the host). The handler does nothing but store into a volatile
sig_atomic_t: no stdio, no malloc, no SDL, no GL, no CL_Shutdown, no Sys_Exit.
The main loop polls the flag between frames and runs Com_Quit_f, the same path
as typing quit in the console. A repeated signal while a quit is pending or in
progress only stores the same value again.
*/
#ifndef SYS_QUITREQ_H
#define SYS_QUITREQ_H

#include <signal.h>

static volatile sig_atomic_t sys_quitRequested = 0;

static void Sys_QuitRequestHandler( int sig )
{
	(void)sig;
	sys_quitRequested = 1;
}

#endif
