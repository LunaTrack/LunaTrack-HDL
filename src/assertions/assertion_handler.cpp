#include "assertions/assertion_handler.hpp"

#include <cstdio>

// TODO: Add reset (reboot) logic when in release build

namespace ft::assertions {

[[noreturn]] void AssertionHandler::fail(const AssertionInfo& info) {
    // Clear mstatus.MIE (bit 3) so no interrupt can run while the failure is reported.
    asm volatile("csrci mstatus, 8" ::: "memory");

    // Print the failed expression, then the message if one was given, then the location.
    std::printf("\nPanic: %s\n", info.expr != nullptr ? info.expr : "unknown assertion");

    if (info.msg != nullptr && info.msg[0] != '\0') {
        std::printf("  msg: %s\n", info.msg);
    }

    std::printf("  location: %s:%u\n", info.file != nullptr ? info.file : "unknown", (unsigned) info.line);

    // Flush so the whole report is written before the core parks.
    std::fflush(stdout);

    // Then the reporter, once: a failure while it runs comes back here.
    if (report != nullptr) {
        void (*const reporter)(const AssertionInfo& info, void* context) = report;
        report = nullptr;
        reporter(info, report_context);
    }

    // In debug builds, break into the attached debugger so the failure can be inspected.
#ifdef SDK_DEBUG
    asm volatile("ebreak");
#endif

    // Park the core. The device stays halted until it is reset or debugged.
    while (true) {
        asm volatile("wfi" ::: "memory");
    }
}

} // namespace ft::assertions
