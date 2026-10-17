#include "assertions/assertion_handler.hpp"

#include <cstdio>

// TODO: Add reset (reboot) logic when in release build

namespace ft::assertions {

[[noreturn]] void AssertionHandler::fail(const AssertionInfo& info) {
    asm volatile("csrci mstatus, 8" ::: "memory");

    std::printf("\nPanic: %s\n", info.expr != nullptr ? info.expr : "unknown assertion");

    if (info.msg != nullptr && info.msg[0] != '\0') {
        std::printf("  msg: %s\n", info.msg);
    }

    std::printf("  location: %s:%u\n", info.file != nullptr ? info.file : "unknown", (unsigned) info.line);

    std::fflush(stdout);

#ifdef SDK_DEBUG
    asm volatile("ebreak");
#endif

    while (true) {
        asm volatile("wfi" ::: "memory");
    }
}

} // namespace ft::assertions