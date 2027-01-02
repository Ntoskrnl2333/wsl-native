#ifndef NATIVE_STARTER_API_H
#define NATIVE_STARTER_API_H

/*
 * Minimal NT Native API declarations used by this starter.
 *
 * The WDK 7.1.0 user-mode headers declare only a small subset of the Native
 * API.  Declare here the additional Nt- and Rtl- functions you use, or add a
 * complete header set such as phnt to the build (see docs/03-code-guide.md).
 */

#include <windows.h>

/*
 * WDK 7.1.0's windows.h does not pull in ntdef.h, and including ntdef.h after
 * windows.h conflicts with winnt.h.  Define the small subset needed here.
 * If you later add a complete header set (phnt/NDK), remove these definitions
 * and include that set instead.
 */
typedef LONG NTSTATUS;
typedef const char *PCSZ;
typedef struct _UNICODE_STRING {
    USHORT Length;
    USHORT MaximumLength;
    PWSTR Buffer;
} UNICODE_STRING, *PUNICODE_STRING;

#ifdef __cplusplus
extern "C" {
#endif

NTSYSAPI NTSTATUS NTAPI NtDisplayString(PUNICODE_STRING String);

NTSYSAPI BOOLEAN NTAPI RtlCreateUnicodeStringFromAsciiz(
    PUNICODE_STRING DestinationString,
    PCSZ SourceString);

NTSYSAPI VOID NTAPI RtlFreeUnicodeString(PUNICODE_STRING UnicodeString);

NTSYSAPI NTSTATUS NTAPI NtDelayExecution(
    BOOLEAN Alertable,
    PLARGE_INTEGER DelayInterval);

#ifdef __cplusplus
}
#endif

#endif /* NATIVE_STARTER_API_H */
