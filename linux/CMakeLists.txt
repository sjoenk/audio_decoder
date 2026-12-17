# The Flutter tooling requires that developers have CMake 3.14 or later
# installed. You should not increase this version, as doing so will cause
# the plugin to fail to compile for some customers of the plugin.
cmake_minimum_required(VERSION 3.14)

# Project-level configuration.
set(PROJECT_NAME "audio_decoder")
project(${PROJECT_NAME} LANGUAGES CXX)

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# This value is used when generating builds using this plugin, so it must
# not be changed.
set(PLUGIN_NAME "audio_decoder_plugin")

# Find GStreamer dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GSTREAMER REQUIRED
  gstreamer-1.0
  gstreamer-audio-1.0
  gstreamer-pbutils-1.0
  gstreamer-app-1.0
)

# Any new source files that you add to the plugin should be added here.
list(APPEND PLUGIN_SOURCES
  "audio_decoder_plugin.cc"
)

# Define the plugin library target. Its name must not be changed (see comment
# on PLUGIN_NAME above).
add_library(${PLUGIN_NAME} SHARED
  "include/audio_decoder/audio_decoder_plugin.h"
  ${PLUGIN_SOURCES}
)

# Apply a standard set of build settings that are configured in the
# application-level CMakeLists.txt. This can be removed for plugins that want
# full control over build settings.
apply_standard_settings(${PLUGIN_NAME})

# Symbols are hidden by default to reduce the chance of accidental conflicts
# between plugins. This should not be removed; any symbols that should be
# exported should be explicitly exported with the FLUTTER_PLUGIN_EXPORT macro.
set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

# Source include directories and library dependencies. Add any plugin-specific
# dependencies here.
target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_include_directories(${PLUGIN_NAME} PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}"
  ${GSTREAMER_INCLUDE_DIRS})
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter
  ${GSTREAMER_LIBRARIES})
target_compile_options(${PLUGIN_NAME} PRIVATE ${GSTREAMER_CFLAGS_OTHER})

# The plugin reports errors with C++ exceptions. From Flutter 3.50 on,
# libflutter_linux_gtk.so exports its own _Unwind_RaiseException, which takes
# the place of libgcc's for every library in the app, and any exception thrown
# by libstdc++ then ends in std::terminate. Linking the C++ runtime and the
# unwinder statically, with their symbols kept local, makes the plugin's
# exceptions use its own copy regardless of what the engine exports.
#
# Not every distribution installs the static C++ runtime with the compiler
# (Fedora has it in libstdc++-static), so link it statically only where it
# links; elsewhere the plugin builds as in 0.8.1.
include(CheckCXXSourceCompiles)
set(CMAKE_REQUIRED_LINK_OPTIONS -static-libstdc++ -static-libgcc)
check_cxx_source_compiles(
  "#include <stdexcept>\nint main() { try { throw std::runtime_error(\"x\"); } catch (...) {} return 0; }"
  AUDIO_DECODER_HAVE_STATIC_LIBSTDCXX)
unset(CMAKE_REQUIRED_LINK_OPTIONS)
if(AUDIO_DECODER_HAVE_STATIC_LIBSTDCXX)
  target_link_options(${PLUGIN_NAME} PRIVATE
    -static-libstdc++ -static-libgcc "-Wl,--exclude-libs,ALL")
else()
  message(WARNING "audio_decoder: the static C++ runtime (libstdc++.a) is "
    "not installed, so the plugin links it dynamically. With Flutter 3.50 "
    "and later its errors may then abort the app; install the static "
    "runtime (libstdc++-static on Fedora) to avoid that.")
endif()

# List of absolute paths to libraries that should be bundled with the plugin.
set(audio_decoder_bundled_libraries
  ""
  PARENT_SCOPE
)

# === Tests ===
if(${include_${PROJECT_NAME}_tests})
set(TEST_RUNNER "${PROJECT_NAME}_test")
enable_testing()

include(FetchContent)
FetchContent_Declare(
  googletest
  URL https://github.com/google/googletest/archive/release-1.11.0.zip
)
set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
set(INSTALL_GTEST OFF CACHE BOOL "Disable installation of googletest" FORCE)
FetchContent_MakeAvailable(googletest)

add_executable(${TEST_RUNNER}
  test/audio_decoder_plugin_test.cc
  ${PLUGIN_SOURCES}
)
apply_standard_settings(${TEST_RUNNER})
target_include_directories(${TEST_RUNNER} PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}"
  ${GSTREAMER_INCLUDE_DIRS})
target_link_libraries(${TEST_RUNNER} PRIVATE flutter
  ${GSTREAMER_LIBRARIES})
target_link_libraries(${TEST_RUNNER} PRIVATE gtest_main gmock)
target_compile_options(${TEST_RUNNER} PRIVATE ${GSTREAMER_CFLAGS_OTHER})

include(GoogleTest)
gtest_discover_tests(${TEST_RUNNER})
endif()
