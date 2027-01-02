#ifndef NATIVE_STARTER_IO_H
#define NATIVE_STARTER_IO_H

#include "native_api.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Output helpers for native-mode programs.
 *
 * NtDisplayString draws text on the boot screen while the Win32 subsystem is
 * not running yet.  It is the native equivalent of "console output" during
 * BootExecute.  Do not expect output in the normal Windows console.
 */

NTSTATUS NativePrintA(const char *text);
NTSTATUS NativePrintf(const char *format, ...);

#ifdef __cplusplus
}
#endif

#endif /* NATIVE_STARTER_IO_H */
