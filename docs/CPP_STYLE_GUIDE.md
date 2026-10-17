# MCU C++ Style Guide

This document is the canonical style guide for the MCU C++ migration. It applies to new C++ code and to any C or header code touched as part of that migration. Existing C modules may retain their C-compatible API shape until they are migrated; do not mix a partial naming or formatting rewrite into an unrelated functional change.

## Source layout and entry point

- Production MCU entry point: `src/main.cpp`.
- C++ implementation files use `.cpp` and are kept under `src` or its feature subdirectories.
- Project C++ headers use `.hpp` and are kept under `src/include`, separate from implementation files.
- Every project header starts with `#pragma once`.

## Formatting and lint

- Format C++ with `clang-format` using the repository's `.clang-format` configuration.
- Run `clang-tidy` using the repository's `.clang-tidy` configuration. Follow its checks for style and code quality unless a rule below states otherwise.

## Naming and design

- Use PascalCase for classes, structs, and enum types.
- Use `snake_case` for variables, functions, and methods. Do not add naming prefixes or suffixes, including `k_`, `m_`, or a trailing `_`.
- Use `UPPER_SNAKE_CASE` for enum members and constants, including `constexpr` constants.
- Access private class properties and methods with an explicit `this->` prefix, for example `this->state` and `this->reset()`.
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
