#include "native_api.h"
#include "native_io.h"

/*
 * Keep the boot screen readable for a few seconds after printing.  Set this to
 * 0 (or delete the wait below) for a program that should return immediately.
 */
#ifndef STARTER_BOOT_DELAY_SECONDS
#define STARTER_BOOT_DELAY_SECONDS 5
#endif

int __cdecl main(int argc, char **argv)
{
    int i;

    NativePrintf("native-starter: hello from Windows Native Mode (%s)\n",
                 sizeof(void *) == 8 ? "x64" : "x86");
    NativePrintf("argc = %d\n", argc);

    for (i = 0; i < argc; i++)
    {
        NativePrintf("  argv[%d] = %s\n", i, argv[i]);
    }

#if STARTER_BOOT_DELAY_SECONDS > 0
    NativePrintf("Holding the screen for %d seconds...\n",
                 STARTER_BOOT_DELAY_SECONDS);
    {
        LARGE_INTEGER delay;

        delay.QuadPart = -10000000LL * STARTER_BOOT_DELAY_SECONDS;
        NtDelayExecution(FALSE, &delay);
    }
#endif

    NativePrintf("Returning 0; the boot process continues.\n");
    return 0;
}
