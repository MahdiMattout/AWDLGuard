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

# Shared C++ core: AWDL control, interface watcher, pinger, IPC client.
add_library(awdlcore STATIC
  src/core/awdl.cpp
  src/core/pinger.cpp
  src/core/ipc.cpp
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
