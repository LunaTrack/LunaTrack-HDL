#include "assertions.h"

#include <stdio.h>

void assert_fail(const char *expression,
                 const char *message,
                 const char *file,
                 uint32_t line)
{
    printf("\nPanic: %s\n", expression ? expression : "unknown assertion");
    if (message && message[0] != '\0') {
        printf("  message: %s\n", message);
    }
    printf("  location: %s:%u\n", file ? file : "unknown", (unsigned)line);

    /* Break when a debugger is attached, then remain halted without one. */
    asm volatile("ebreak");
    for (;;) {
    }
}
