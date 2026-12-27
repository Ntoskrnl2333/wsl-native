/*
 * Minimal Windows Native Mode (NT native subsystem) smoke test.
 *
 * It intentionally uses nothing but the native entry point provided by
 * nt.lib and exits with a known status so that the toolchain can be
 * verified without a Win32 or console dependency.  Return value becomes
 * the process exit status.
 */
#include <windows.h>

int __cdecl main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    return 42;
}
