#include <stdarg.h>
#include <stdio.h>

#include "native_api.h"
#include "native_io.h"

NTSTATUS NativePrintA(const char *text)
{
    UNICODE_STRING message;
    NTSTATUS status;

    if (text == NULL)
    {
        return STATUS_INVALID_PARAMETER;
    }

    if (!RtlCreateUnicodeStringFromAsciiz(&message, text))
    {
        return STATUS_NO_MEMORY;
    }

    status = NtDisplayString(&message);
    RtlFreeUnicodeString(&message);
    return status;
}

NTSTATUS NativePrintf(const char *format, ...)
{
    char buffer[1024];
    va_list args;
    int written;

    if (format == NULL)
    {
        return STATUS_INVALID_PARAMETER;
    }

    va_start(args, format);
    written = _vsnprintf(buffer, sizeof(buffer), format, args);
    va_end(args);

    if (written < 0 || (size_t)written >= sizeof(buffer))
    {
        buffer[sizeof(buffer) - 1] = '\0';
    }

    return NativePrintA(buffer);
}
