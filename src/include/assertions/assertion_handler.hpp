#pragma once

#include <cstdint>

namespace ft::assertions {

// Source information captured by an assertion macro: the failed expression (or
// "panic"), the message, and the file and line where it was raised.
struct AssertionInfo {
    const char*   expr;
    const char*   msg;
    const char*   file;
    std::uint32_t line;
};

// Reports a failed assertion and halts. fail() never returns.
class AssertionHandler {
public:
    // Disables interrupts, prints the assertion details, then breaks into the debugger
    // in debug builds before parking the core in wfi forever.
    [[noreturn]] static void fail(const AssertionInfo& info);

    // While set, fail() calls reporter with interrupts off before it parks, so a
    // release build, which prints nothing on UART0, can still tell the C5 why it
    // stopped. A failure inside the reporter does not call it again. nullptr clears it.
    static void set_reporter(void (*reporter)(const AssertionInfo& info, void* context), void* context) {
        report = reporter;
        report_context = context;
    }

private:
    static inline void (*report)(const AssertionInfo& info, void* context) = nullptr;
    static inline void* report_context = nullptr;
};

} // namespace ft::assertions

// The SDK may define its own ASSERT and PANIC. Undefine them here so the macros below
// are the ones every project file uses.
#ifdef ASSERT
#undef ASSERT
#endif

#ifdef ASSERT_MSG
#undef ASSERT_MSG
#endif

#ifdef PANIC
#undef PANIC
#endif

// Always-on checks. These stay active in release builds.

// Halts through AssertionHandler::fail when condition is false, reporting message.
#define ASSERT_MSG(condition, message)                                                                                           \
    do {                                                                                                                         \
        if (!(condition)) {                                                                                                      \
            ::ft::assertions::AssertionHandler::fail(                                                                            \
                { .expr = #condition, .msg = (message), .file = __FILE__, .line = (std::uint32_t) __LINE__ });                   \
        }                                                                                                                        \
    } while (0)

// ASSERT with a generic message.
#define ASSERT(condition) ASSERT_MSG((condition), "assertion failed")

// Unconditionally halts with message. Use it for states that must never be reached.
#define PANIC(message)                                                                                                           \
    ::ft::assertions::AssertionHandler::fail(                                                                                    \
        { .expr = "panic", .msg = (message), .file = __FILE__, .line = (std::uint32_t) __LINE__ })

// Debug-only checks. They compile to nothing unless SDK_DEBUG is defined. The
// sizeof() calls still type-check the arguments, so release builds catch typos.

#ifdef SDK_DEBUG
// In debug builds these are the same as ASSERT_MSG and ASSERT.
#define DEBUG_ASSERT_MSG(condition, message) ASSERT_MSG((condition), (message))
#define DEBUG_ASSERT(condition) ASSERT((condition))
#else
// Release builds evaluate nothing. The sizeof() operands are unevaluated.
#define DEBUG_ASSERT_MSG(condition, message)                                                                                     \
    do {                                                                                                                         \
        (void) sizeof(condition);                                                                                                \
        (void) sizeof(message);                                                                                                  \
    } while (0)
#define DEBUG_ASSERT(condition)                                                                                                  \
    do {                                                                                                                         \
        (void) sizeof(condition);                                                                                                \
    } while (0)
#endif
