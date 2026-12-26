cmake_minimum_required(VERSION 3.25.0)

# Must be configured before project() / add_subdirectory() so all targets inherit C++20 and PIC
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

project(Azahar-ohos LANGUAGES C CXX ASM)

set(NATIVERENDER_ROOT_PATH "${CMAKE_CURRENT_SOURCE_DIR}")
get_filename_component(AZAHAR_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/azahar" ABSOLUTE)
set(AZAHAR_BINARY_DIR "${CMAKE_CURRENT_BINARY_DIR}/azahar")

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

# Auto-discover Python 3 bundled in OHOS_SDK_NATIVE (used by spirv-tools, glslang & host_shaders
# during DevEco Studio 26.0.1 GUI Sync where system Python may not be in PATH)
if(NOT Python3_EXECUTABLE AND DEFINED OHOS_SDK_NATIVE)
    find_program(_OHOS_BUNDLED_PYTHON3
        NAMES python3 python3.12 python3.11 python
        PATHS "${OHOS_SDK_NATIVE}/llvm/python3/bin"
              "${OHOS_SDK_NATIVE}/llvm/python3"
        NO_DEFAULT_PATH
    )
    if(_OHOS_BUNDLED_PYTHON3)
        set(Python3_EXECUTABLE "${_OHOS_BUNDLED_PYTHON3}" CACHE FILEPATH "OHOS NDK bundled Python3" FORCE)
        set(PYTHON_EXECUTABLE "${_OHOS_BUNDLED_PYTHON3}" CACHE FILEPATH "OHOS NDK bundled Python" FORCE)
    endif()
endif()

# HarmonyOS NDK / musl / Vulkan / EGL platform macros
add_compile_definitions(
    __OHOS__=1
    OHOS_PLATFORM=1
    VK_USE_PLATFORM_OHOS=1
    VK_USE_PLATFORM_OHOS_KHR=1
)

# Release optimization baseline (-O3 -DNDEBUG) and libc++15 C++20 <ranges> support
add_compile_options(
    $<$<COMPILE_LANGUAGE:CXX>:-fexperimental-library>
    $<$<NOT:$<CONFIG:Debug>>:-O3>
)
add_link_options(
    -fexperimental-library
)
add_compile_definitions(
    $<$<NOT:$<CONFIG:Debug>>:NDEBUG>
)

# ==============================================================================
# Azahar 2127.1.1 Offline Single-Player & Zero-JIT (FastInterp) Cropping Switches
# ==============================================================================
set(USE_SYSTEM_LIBS OFF CACHE BOOL "Always use bundled dependencies" FORCE)

# Disable desktop frontends, tests, tools, and precompiled header LTO conflicts
set(ENABLE_QT OFF CACHE BOOL "Disable Qt frontend" FORCE)
set(ENABLE_QT_TRANSLATION OFF CACHE BOOL "Disable Qt translations" FORCE)
set(ENABLE_QT_UPDATE_CHECKER OFF CACHE BOOL "Disable Qt update checker" FORCE)
set(ENABLE_SDL2 OFF CACHE BOOL "Disable SDL2" FORCE)
set(ENABLE_TESTS OFF CACHE BOOL "Disable tests" FORCE)
set(ENABLE_LIBRETRO OFF CACHE BOOL "Disable libretro target" FORCE)
set(ENABLE_FFMPEG OFF CACHE BOOL "Disable FFmpeg video dumping" FORCE)
set(ENABLE_LIBUSB OFF CACHE BOOL "Disable libusb GameCube adapter" FORCE)
set(ENABLE_MICROPROFILE OFF CACHE BOOL "Disable MicroProfile web UI" FORCE)
set(ENABLE_DEVELOPER_OPTIONS OFF CACHE BOOL "Disable developer options" FORCE)
set(CITRA_WARNINGS_AS_ERRORS OFF CACHE BOOL "Do not treat third-party warnings as errors on musl" FORCE)
set(CITRA_USE_PRECOMPILED_HEADERS OFF CACHE BOOL "Avoid PCH flag mismatch with ThinLTO" FORCE)
# Disable global Full LTO; ThinLTO (-flto=thin) is applied selectively to FastInterp core below
set(ENABLE_LTO OFF CACHE BOOL "Disable global Full LTO in favor of targeted ThinLTO" FORCE)

# Disable all networking, telemetry, RPC, GDB stub, and third-party audio backends
set(ENABLE_WEB_SERVICE OFF CACHE BOOL "Disable web services and telemetry" FORCE)
set(ENABLE_ROOM OFF CACHE BOOL "Disable multiplayer dedicated room" FORCE)
set(ENABLE_ROOM_STANDALONE OFF CACHE BOOL "Disable standalone dedicated room" FORCE)
set(ENABLE_DISCORD_RPC OFF CACHE BOOL "Disable Discord RPC" FORCE)
set(ENABLE_SCRIPTING OFF CACHE BOOL "Disable RPC scripting server" FORCE)
set(ENABLE_SCRIPTING_SYNC OFF CACHE BOOL "Disable RPC scripting sync" FORCE)
set(ENABLE_FREECAM OFF CACHE BOOL "Disable RPC freecam" FORCE)
set(ENABLE_GDBSTUB OFF CACHE BOOL "Disable GDB stub server" FORCE)
set(ENABLE_CUBEB OFF CACHE BOOL "Disable Cubeb audio backend" FORCE)
set(ENABLE_OPENAL OFF CACHE BOOL "Disable OpenAL audio backend" FORCE)

# Zero JIT: exclude Dynarmic/Oaknut/Xbyak targets via ENABLE_GENERIC while keeping Clang FastInterp
set(ENABLE_GENERIC ON CACHE BOOL "Exclude Dynarmic/Oaknut JIT targets (FastInterp only)" FORCE)

# Dual graphics backends: Vulkan (default) + OpenGL ES 3.2 (fallback)
set(ENABLE_VULKAN ON CACHE BOOL "Enable Vulkan renderer" FORCE)
set(ENABLE_OPENGL ON CACHE BOOL "Enable OpenGL / OpenGL ES 3.2 renderer" FORCE)
set(ENABLE_SOFTWARE_RENDERER OFF CACHE BOOL "Disable software renderer" FORCE)

# Pre-bind vendored Boost and tsl::robin_map (header-only) since Dynarmic is excluded
set(BOOST_ROOT "${AZAHAR_ROOT}/externals/boost" CACHE STRING "Vendored Boost root" FORCE)
set(Boost_INCLUDE_DIR "${AZAHAR_ROOT}/externals/boost" CACHE STRING "Vendored Boost include" FORCE)
set(CMAKE_DISABLE_FIND_PACKAGE_tsl-robin-map TRUE)
if(NOT TARGET tsl::robin_map)
    add_library(tsl_robin_map INTERFACE)
    target_include_directories(tsl_robin_map SYSTEM INTERFACE
        "${AZAHAR_ROOT}/externals/dynarmic/externals/robin-map/include"
    )
    add_library(tsl::robin_map ALIAS tsl_robin_map)
endif()

# Add Azahar subproject (EXCLUDE_FROM_ALL so only linked core static targets are built)
add_subdirectory("${AZAHAR_ROOT}" "${AZAHAR_BINARY_DIR}" EXCLUDE_FROM_ALL)

# Enable ThinLTO on the FastInterp CPU core in Release builds
target_compile_options(citra_core PRIVATE
    $<$<NOT:$<CONFIG:Debug>>:-flto=thin>
)

add_library(entry SHARED
    napi_init.cpp
    audio/ohaudio_sink.cpp
    input/ohos_input.cpp
    input/ohos_gamepad.cpp
    core_host/ohos_window.cpp
    core_host/rom_loader_info.cpp
    core_host/cia_installer.cpp
    core_host/core_runner.cpp
)

target_compile_definitions(entry PRIVATE
    ENABLE_VULKAN
    ENABLE_OPENGL
)

target_include_directories(entry PRIVATE
    "${NATIVERENDER_ROOT_PATH}"
    "${NATIVERENDER_ROOT_PATH}/include"
    "${AZAHAR_ROOT}/src"
    "${AZAHAR_BINARY_DIR}/src"
)

target_link_options(entry PRIVATE
    $<$<NOT:$<CONFIG:Debug>>:-flto=thin>
    $<$<NOT:$<CONFIG:Debug>>:-Wl,--thinlto-jobs=all>
    $<$<NOT:$<CONFIG:Debug>>:-Wl,--thinlto-cache-dir=${CMAKE_CURRENT_BINARY_DIR}/thinlto-cache>
)

target_link_libraries(entry PUBLIC
    citra_core
    video_core
    audio_core
    input_common
    network
    citra_common
    glad
    libace_napi.z.so
    libace_ndk.z.so
    libnative_window.so
    libEGL.so
    libGLESv3.so
    libvulkan.so
    libohaudio.so
    libhilog_ndk.z.so
    librawfile.z.so
)
