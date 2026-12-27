/*
 * Helpers referenced by the native-mode startup object in the Windows SDK's
 * um\...\nt.lib (startup.obj).  The modern MSVC build uses /GS- and no CRT,
 * so the cookie initializer can be a no-op and isspace is all the startup
 * needs while normalizing argv.
 *
 * This file is not listed in "sources"; the WDK build ignores it.
 */
int __cdecl isspace(int c)
{
    return (c == ' ' || (c >= 0x09 && c <= 0x0D)) ? 1 : 0;
}

void __cdecl __security_init_cookie(void)
{
}
