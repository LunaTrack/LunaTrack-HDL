# MCU C++ Style Guide

This document is the canonical style guide for the MCU C++ migration. It applies to new C++ code and to any C or header code touched as part of that migration. Existing C modules may retain their C-compatible API shape until they are migrated; do not mix a partial naming or formatting rewrite into an unrelated functional change.

## Source layout and entry point

- Production MCU entry point: `src/main.cpp`.
- `src/example.c` is an automatically generated/example filename and is not a production entry point.
- C++ implementation files use `.cpp` and are kept under `src` or its feature subdirectories.
- Project C++ headers use `.hpp` and are kept under `src/include`, separate from implementation files.
- Every project header starts with `#pragma once`.

## Formatting

- Indent with exactly four spaces. Do not use tabs or two-space indentation.
- Keep the opening brace of a function, class, struct, enum-related block, or other declaration on the same line as the declaration.
- Put pointer and reference declarators next to the type: `int8_t* value`, not `int8_t *value`.
- Use the project's required C-style cast spacing: `(uint8_t) value`, not `(uint8_t)value`.
- Keep short declarations, expressions, and calls on one line when they remain readable.
- For long expressions, format the controlling expression or arguments as a vertically aligned block instead of using a hanging continuation indentation:

  ```cpp
  if (
      divider == 0U ||
      divider > PLL_OUTPUT_DIVIDER_MAX ||
      !encode_divider((uint32_t) divider, &xclk_divider)
  ) {
      return XCLK_STATUS_INVALID_FREQUENCY;
  }
  ```

- For functions or calls with many parameters, put the opening parenthesis on the declaration/call line, put each argument on its own line, and put the closing parenthesis on its own line. The opening brace follows the closing parenthesis inline:

  ```cpp
  void many_params(
      int x,
      int y,
      int z
  ) {
      // ...
  }
  ```

- A call with three or four short parameters should normally remain inline. Use the multiline form when the line becomes too long or the argument list is otherwise difficult to scan.
- Prefer inline guard clauses for `return`, `continue`, `break`, and similar single-statement exits:

  ```cpp
  if ((changed & bit) == 0U) continue;
  ```

- Avoid nested ternary operators. If one is genuinely clearer than a temporary variable, parenthesize the inner ternary explicitly, for example `a ? (b ? c : d) : e`.

## Naming and design

- Use PascalCase for classes, structs, and enum types.
- Use snake_case for variables, functions, and members.
- Do not add `_t` to a struct, class, or enum name unless it is specifically a C typedef compatibility name.
- Use OOP actively: encapsulate state and behavior in classes where the ownership and lifecycle are clear instead of accumulating unrelated global functions and state.
- Keep the production `main` small. Initialization and runtime behavior belong in focused objects or services, not in the entry-point function.

## Includes and preprocessor definitions

- Include project-owned headers with quotes: `#include "camera_service.hpp"`.
- Include SDK, toolchain, and library headers with angle brackets: `#include <board.h>`.
- Group includes by origin and put a blank line between groups when the list is long enough to benefit from separation.
- Group related `#define` statements with blank lines between groups. Do not insert blank lines between simple constants in the same group; align whitespace within a group for readability.
- Prefer typed constants, enums, and `constexpr` in C++ code over new preprocessor constants unless conditional compilation or an SDK contract requires `#define`.

## C and C++ interoperability during migration

- C and C++ modules may coexist during the migration.
- A header declaring functions implemented in a remaining `.c` file must expose those declarations inside an `extern "C"` block when included from C++.
- Keep such boundary headers C-compatible until the implementation is migrated. Once a module becomes native C++, remove the C ABI wrapper only when all callers and linkage points have moved with it.
- A C glue entry point such as `cpp_main` is not required solely because the application entry point is written in C++. The AgRV PlatformIO build already compiles `.cpp` sources with `riscv64-unknown-elf-g++` and links the final image with the same C++ driver. Use a C glue function only for an external C-only startup contract or another demonstrated linkage constraint.
