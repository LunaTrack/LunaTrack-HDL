#pragma once

#include <cstdint>

namespace ft::assertions {

struct AssertionInfo {
    const char* expr;
    const char* msg;
    const char* file;
    std::uint32_t line;
};

class AssertionHandler {
public:
    [[noreturn]] static void fail(const AssertionInfo& info);
};

} // namespace ft::assertions

#ifdef ASSERT
#undef ASSERT
#endif

#ifdef ASSERT_MSG
#undef ASSERT_MSG
#endif

#ifdef PANIC
#undef PANIC
#endif

#define ASSERT_MSG(condition, message)                                                                                           \
    do {                                                                                                                         \
        if (!(condition)) {                                                                                                      \
            ::ft::assertions::AssertionHandler::fail(                                                                            \
                { .expr = #condition, .msg = (message), .file = __FILE__, .line = (std::uint32_t) __LINE__ });                   \
        }                                                                                                                        \
    } while (0)

#define ASSERT(condition) ASSERT_MSG((condition), "assertion failed")

#define PANIC(message)                                                                                                           \
    ::ft::assertions::AssertionHandler::fail(                                                                                    \
        { .expr = "panic", .msg = (message), .file = __FILE__, .line = (std::uint32_t) __LINE__ })

#ifdef SDK_DEBUG
#define DEBUG_ASSERT_MSG(condition, message) ASSERT_MSG((condition), (message))
#define DEBUG_ASSERT(condition) ASSERT((condition))
#else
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
