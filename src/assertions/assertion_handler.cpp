#include "assertions/assertion_handler.hpp"

#include <cstdio>

namespace ft::assertions {

[[noreturn]] void AssertionHandler::fail(
    const char* expression,
    const char* message,
    const char* file,
    std::uint32_t line
) {
    std::printf(
        "\nPanic: %s\n",
        expression != nullptr ? expression : "unknown assertion"
    );
    if (message != nullptr && message[0] != '\0') {
        std::printf("  message: %s\n", message);
    }
    std::printf(
        "  location: %s:%u\n",
        file != nullptr ? file : "unknown",
        (unsigned) line
    );

    asm volatile("ebreak");
    for (;;) {
    }
}

}  // namespace ft::assertions
