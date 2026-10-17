Import("env")

env.Append(
    CXXFLAGS=[
        "-std=gnu++17",
        "-fno-exceptions",
        "-fno-rtti",
    ]
)

# Keep the clangd compile database inside the build directory instead of the project
# root. .clangd points clangd at .pio/build/debug.
env.Replace(COMPILATIONDB_PATH="$BUILD_DIR/compile_commands.json")
