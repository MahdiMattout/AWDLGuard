cmake_minimum_required(VERSION 3.24)

# Both must be set before project().
# Always build native Apple silicon code. If CMake itself is an Intel binary
# (e.g. Intel Homebrew in /usr/local) it runs under Rosetta and would otherwise
# produce x86_64 binaries, which macOS flags as Intel apps.
if(NOT CMAKE_OSX_ARCHITECTURES)
  set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "Target architectures" FORCE)
endif()
set(CMAKE_OSX_DEPLOYMENT_TARGET 13.0 CACHE STRING "Minimum macOS version")

project(AWDLGuard VERSION 0.2.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

set(WARNINGS -Wall -Wextra -Wpedantic -Wshadow)
add_compile_definitions(AWDLGUARD_VERSION="${PROJECT_VERSION}")

# Shared C++ core: AWDL control, interface watcher, config, stats, pinger, IPC client.
add_library(awdlcore STATIC
  src/core/awdl.cpp
  src/core/config.cpp
  src/core/helper.cpp
  src/core/ipc.cpp
  src/core/pinger.cpp
  src/core/stats.cpp
  src/core/abtest.cpp
  src/core/events.cpp
  src/core/games.cpp
  src/core/history.cpp
  src/core/netusage.cpp
  src/core/procs.cpp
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
  src/app/HelperManager.mm
  src/app/AGTable.mm
  src/app/AGUI.mm
  src/app/ActivityTab.mm
  src/app/AppsTab.mm
  src/app/DashboardWindowController.mm
  src/app/HistoryGraphView.mm
  src/app/LatencyTab.mm
  src/app/OverviewTab.mm
  src/app/PingSavedTab.mm
)
set_target_properties(AWDLGuard PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST ${CMAKE_SOURCE_DIR}/resources/Info.plist.in
  MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
  MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION}
)
target_compile_options(AWDLGuard PRIVATE -fobjc-arc -Wall -Wextra)
target_link_libraries(AWDLGuard PRIVATE awdlcore "-framework Cocoa" "-framework ServiceManagement")

# Embed the daemon, its launchd job and the install scripts in the app (the app
# installs the helper itself), then ad-hoc sign the helper and the bundle.
set(HELPER_DIR "$<TARGET_BUNDLE_CONTENT_DIR:AWDLGuard>/Resources/helper")
set(HELPER_STAMP ${CMAKE_BINARY_DIR}/app_bundle.stamp)
set(HELPER_FILES
  ${CMAKE_SOURCE_DIR}/launchd/local.awdlguard.daemon.plist
  ${CMAKE_SOURCE_DIR}/scripts/helper/install-helper.sh
  ${CMAKE_SOURCE_DIR}/scripts/helper/uninstall-helper.sh
)
add_custom_command(OUTPUT ${HELPER_STAMP}
  COMMAND ${CMAKE_COMMAND} -E rm -rf ${HELPER_DIR}
  COMMAND ${CMAKE_COMMAND} -E make_directory ${HELPER_DIR}
  COMMAND install -m 755 $<TARGET_FILE:awdlguardd> ${HELPER_DIR}/awdlguardd
  COMMAND install -m 644 ${CMAKE_SOURCE_DIR}/launchd/local.awdlguard.daemon.plist ${HELPER_DIR}/
  COMMAND install -m 755 ${CMAKE_SOURCE_DIR}/scripts/helper/install-helper.sh
          ${CMAKE_SOURCE_DIR}/scripts/helper/uninstall-helper.sh ${HELPER_DIR}/
  COMMAND codesign --force --sign - --timestamp=none ${HELPER_DIR}/awdlguardd
  COMMAND codesign --force --sign - --timestamp=none $<TARGET_BUNDLE_DIR:AWDLGuard>
  COMMAND ${CMAKE_COMMAND} -E touch ${HELPER_STAMP}
  DEPENDS AWDLGuard awdlguardd ${HELPER_FILES}
  COMMENT "Embedding helper in AWDLGuard.app and signing it"
  VERBATIM)
add_custom_target(app_bundle ALL DEPENDS ${HELPER_STAMP})

# Drag-to-Applications disk image: cmake --build build --target dmg
set(DMG_PATH ${CMAKE_BINARY_DIR}/AWDLGuard-${PROJECT_VERSION}.dmg)
add_custom_target(dmg
  COMMAND bash ${CMAKE_SOURCE_DIR}/scripts/make-dmg.sh $<TARGET_BUNDLE_DIR:AWDLGuard> ${DMG_PATH}
  DEPENDS app_bundle
  COMMENT "Building ${DMG_PATH}"
  VERBATIM)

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
  # Stand-in game process: the daemon must see a process named RobloxPlayer.
  add_executable(fake_game tests/fake_game.cpp)
  set_target_properties(fake_game PROPERTIES OUTPUT_NAME RobloxPlayer
                                             RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/fakegame)
  target_compile_definitions(daemon_tests PRIVATE
    AWDLGUARDD_PATH="$<TARGET_FILE:awdlguardd>"
    FAKE_GAME_PATH="$<TARGET_FILE:fake_game>")
  add_dependencies(daemon_tests awdlguardd fake_game)
  add_test(NAME daemon_tests COMMAND daemon_tests)
  set_tests_properties(daemon_tests PROPERTIES TIMEOUT 120)

  add_test(NAME helper_scripts
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/helper_scripts_test.sh $<TARGET_BUNDLE_DIR:AWDLGuard>)
  set_tests_properties(helper_scripts PROPERTIES TIMEOUT 60)

  add_test(NAME dmg
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/dmg_test.sh ${CMAKE_SOURCE_DIR}/scripts/make-dmg.sh $<TARGET_BUNDLE_DIR:AWDLGuard>)
  set_tests_properties(dmg PROPERTIES TIMEOUT 180)
endif()
