#pragma once

#include <cstdint>

namespace ft::assertions {

class AssertionHandler {
public:
    [[noreturn]] static void fail(
        const char* expression,
        const char* message,
        const char* file,
        std::uint32_t line
    );
};

}  // namespace ft::assertions

#ifdef ASSERT
#undef ASSERT
#endif

#ifdef ASSERT_MSG
#undef ASSERT_MSG
#endif

#ifdef PANIC
#undef PANIC
#endif

#define ASSERT_MSG(condition, message) \
    do { \
        if (!(condition)) { \
            ::ft::assertions::AssertionHandler::fail( \
                #condition, (message), __FILE__, (std::uint32_t) __LINE__ \
            ); \
        } \
    } while (0)

#define ASSERT(condition) ASSERT_MSG((condition), "assertion failed")

#define PANIC(message) \
    ::ft::assertions::AssertionHandler::fail( \
        "panic", (message), __FILE__, (std::uint32_t) __LINE__ \
    )

#ifdef SDK_DEBUG
#define DEBUG_ASSERT_MSG(condition, message) ASSERT_MSG((condition), (message))
#define DEBUG_ASSERT(condition) ASSERT((condition))
#else
#define DEBUG_ASSERT_MSG(condition, message) \
    do { \
        (void) sizeof(condition); \
        (void) sizeof(message); \
    } while (0)
#define DEBUG_ASSERT(condition) \
    do { \
        (void) sizeof(condition); \
    } while (0)
#endif
