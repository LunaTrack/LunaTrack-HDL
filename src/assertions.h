#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__GNUC__)
#define NORETURN __attribute__((noreturn))
#else
#define NORETURN
#endif

/* Include after SDK headers: util.h also defines ASSERT in debug builds. */
/* Rust-like project assertions: these remain active in release builds. */
NORETURN void assert_fail(const char *expression,
                          const char *message,
                          const char *file,
                          uint32_t line);

#undef NORETURN

#ifdef ASSERT
#undef ASSERT
#endif

#define ASSERT_MSG(condition, message) \
    do { \
        if (!(condition)) { \
            assert_fail(#condition, (message), __FILE__, (uint32_t)__LINE__); \
        } \
    } while (0)

#define ASSERT(condition) \
    ASSERT_MSG((condition), "assertion failed")

#define PANIC(message) \
    assert_fail("panic", (message), __FILE__, (uint32_t)__LINE__)

#ifdef SDK_DEBUG
#define DEBUG_ASSERT_MSG(condition, message) \
    ASSERT_MSG((condition), (message))
#define DEBUG_ASSERT(condition) \
    ASSERT((condition))
#else
#define DEBUG_ASSERT_MSG(condition, message) \
    do { \
        (void)sizeof(condition); \
        (void)sizeof(message); \
    } while (0)
#define DEBUG_ASSERT(condition) \
    do { \
        (void)sizeof(condition); \
    } while (0)
#endif

#ifdef __cplusplus
}
#endif
