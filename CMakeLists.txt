cmake_minimum_required(VERSION 3.20)

# Both must be set before project().
# Always build native Apple silicon code. If CMake itself is an Intel binary
# (e.g. Intel Homebrew in /usr/local) it runs under Rosetta and would otherwise
# produce x86_64 binaries, which macOS flags as Intel apps.
if(NOT CMAKE_OSX_ARCHITECTURES)
  set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "Target architectures" FORCE)
endif()
set(CMAKE_OSX_DEPLOYMENT_TARGET 13.0 CACHE STRING "Minimum macOS version")

project(AWDLGuard VERSION 0.1.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

set(WARNINGS -Wall -Wextra -Wpedantic -Wshadow)

# Shared C++ core: AWDL control, interface watcher, config, stats, pinger, IPC client.
add_library(awdlcore STATIC
  src/core/awdl.cpp
  src/core/config.cpp
  src/core/ipc.cpp
  src/core/pinger.cpp
  src/core/stats.cpp
)
target_include_directories(awdlcore PUBLIC src/core)
target_compile_options(awdlcore PRIVATE ${WARNINGS})

# Root daemon, run by launchd.
add_executable(awdlguardd src/daemon/main.cpp)
target_link_libraries(awdlguardd PRIVATE awdlcore)
target_compile_options(awdlguardd PRIVATE ${WARNINGS})

# Menu bar dashboard app.
add_executable(AWDLGuard MACOSX_BUNDLE
  src/app/main.mm
  src/app/AppDelegate.mm
  src/app/DashboardViewController.mm
  src/app/GraphView.mm
)
set_target_properties(AWDLGuard PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST ${CMAKE_SOURCE_DIR}/resources/Info.plist.in
  MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
  MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION}
)
target_compile_options(AWDLGuard PRIVATE -fobjc-arc -Wall -Wextra)
target_link_libraries(AWDLGuard PRIVATE awdlcore "-framework Cocoa" "-framework ServiceManagement")

# Tests (ctest --test-dir build --output-on-failure).
option(AWDLGUARD_BUILD_TESTS "Build the test suite" ON)
if(AWDLGUARD_BUILD_TESTS)
  enable_testing()

  add_executable(unit_tests tests/unit_tests.cpp)
  target_link_libraries(unit_tests PRIVATE awdlcore)
  target_include_directories(unit_tests PRIVATE tests)
  target_compile_options(unit_tests PRIVATE ${WARNINGS})
  add_test(NAME unit_tests COMMAND unit_tests)
  set_tests_properties(unit_tests PROPERTIES TIMEOUT 60)

  add_executable(daemon_tests tests/daemon_tests.cpp)
  target_link_libraries(daemon_tests PRIVATE awdlcore)
  target_include_directories(daemon_tests PRIVATE tests)
  target_compile_options(daemon_tests PRIVATE ${WARNINGS})
  target_compile_definitions(daemon_tests PRIVATE AWDLGUARDD_PATH="$<TARGET_FILE:awdlguardd>")
  add_dependencies(daemon_tests awdlguardd)
  add_test(NAME daemon_tests COMMAND daemon_tests)
  set_tests_properties(daemon_tests PROPERTIES TIMEOUT 120)
endif()
