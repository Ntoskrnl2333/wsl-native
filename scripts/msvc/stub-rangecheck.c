/*
 * Helper required when NativeShell is built with a modern MSVC and /GS.
 *
 * Newer compilers emit calls to __report_rangecheckfailure for array-bounds
 * checks, but the WDK 7.1.0 libraries do not provide this symbol.  A native
 * program can simply break here: this path only runs after a failed check.
 */
void __cdecl __report_rangecheckfailure(void)
{
    __debugbreak();
    for (;;) { }
}
