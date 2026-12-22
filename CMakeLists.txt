cmake_minimum_required(VERSION 3.24)

# Both must be set before project().
# Universal binaries: native on Apple silicon and on Intel Macs. Set explicitly
# because an Intel CMake (e.g. Intel Homebrew in /usr/local) runs under Rosetta
# and would otherwise build x86_64 only, which macOS flags as an Intel app.
# Build folders configured before universal builds cached arm64; move them on.
if(NOT CMAKE_OSX_ARCHITECTURES OR CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
  set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "Target architectures" FORCE)
endif()
set(CMAKE_OSX_DEPLOYMENT_TARGET 13.0 CACHE STRING "Minimum macOS version")

project(AWDLGuard VERSION 0.6.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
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
  src/core/events.cpp
  src/core/files.cpp
  src/core/games.cpp
  src/core/helper.cpp
  src/core/history.cpp
  src/core/ipc.cpp
  src/core/json.cpp
  src/core/netusage.cpp
  src/core/pinger.cpp
  src/core/procs.cpp
  src/core/recorder.cpp
  src/core/replies.cpp
  src/core/stats.cpp
)
target_include_directories(awdlcore PUBLIC src/core)
target_compile_options(awdlcore PRIVATE ${WARNINGS})

# Plain C view of the core for the Swift app (imported as module AWDLBridge).
add_library(awdlbridge STATIC src/bridge/awdl_bridge.cpp)
target_link_libraries(awdlbridge PUBLIC awdlcore)
target_compile_options(awdlbridge PRIVATE ${WARNINGS})

# Swift. CMake's Makefile generators can't compile Swift, so swiftc builds one
# binary per architecture and lipo joins them (universal, like the C++ targets).
execute_process(COMMAND xcrun --sdk macosx --show-sdk-path
                OUTPUT_VARIABLE MACOS_SDK OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
set(SWIFT_FLAGS -swift-version 5 -sdk ${MACOS_SDK} -parse-as-library -I ${CMAKE_SOURCE_DIR}/src/bridge)
file(GLOB APP_LOGIC_SOURCES CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/src/app/Logic/*.swift)
file(GLOB APP_UI_SOURCES CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/src/app/UI/*.swift)

# add_swift_executable(<target> OUTPUT <file> SOURCES <.swift...> [FLAGS <swiftc flags...>])
# Links awdlbridge and awdlcore.
function(add_swift_executable name)
  cmake_parse_arguments(ARG "" "OUTPUT" "SOURCES;FLAGS" ${ARGN})
  set(slices)
  foreach(arch IN LISTS CMAKE_OSX_ARCHITECTURES)
    set(slice ${CMAKE_BINARY_DIR}/swift/${name}-${arch})
    add_custom_command(OUTPUT ${slice}
      COMMAND ${CMAKE_COMMAND} -E make_directory ${CMAKE_BINARY_DIR}/swift
      COMMAND xcrun swiftc ${SWIFT_FLAGS} ${ARG_FLAGS}
              -target ${arch}-apple-macos${CMAKE_OSX_DEPLOYMENT_TARGET} -module-name ${name}
              ${ARG_SOURCES} $<TARGET_FILE:awdlbridge> $<TARGET_FILE:awdlcore> -lc++ -o ${slice}
      DEPENDS ${ARG_SOURCES} awdlbridge awdlcore ${CMAKE_SOURCE_DIR}/src/bridge/awdl_bridge.h
              ${CMAKE_SOURCE_DIR}/src/bridge/module.modulemap
      COMMENT "Compiling ${name} (Swift, ${arch})"
      VERBATIM)
    list(APPEND slices ${slice})
  endforeach()
  add_custom_command(OUTPUT ${ARG_OUTPUT}
    COMMAND lipo -create ${slices} -output ${ARG_OUTPUT}
    DEPENDS ${slices}
    COMMENT "Linking universal ${name}"
    VERBATIM)
  add_custom_target(${name} ALL DEPENDS ${ARG_OUTPUT})
endfunction()

# Root daemon, run by launchd.
add_executable(awdlguardd
  src/daemon/main.cpp
  src/daemon/daemon.cpp
  src/daemon/log.cpp
  src/daemon/server.cpp
)
target_link_libraries(awdlguardd PRIVATE awdlcore)
target_compile_options(awdlguardd PRIVATE ${WARNINGS})

# Menu bar dashboard app: SwiftUI views in an AppKit shell, all Swift. The
# bundle is put together here because the Makefile generators can't build Swift.
set(APP_BUNDLE ${CMAKE_BINARY_DIR}/AWDLGuard.app)
set(APP_BINARY ${CMAKE_BINARY_DIR}/swift/AWDLGuard)
add_swift_executable(AWDLGuard OUTPUT ${APP_BINARY} SOURCES ${APP_LOGIC_SOURCES} ${APP_UI_SOURCES} FLAGS -O)
set(MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION})
set(MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION})
configure_file(resources/Info.plist.in ${CMAKE_BINARY_DIR}/Info.plist)

# App icon: every size, from the 1024 px master (designed with Recraft).
set(APP_ICON ${CMAKE_BINARY_DIR}/AppIcon.icns)
add_custom_command(OUTPUT ${APP_ICON}
  COMMAND bash ${CMAKE_SOURCE_DIR}/scripts/make-icns.sh ${CMAKE_SOURCE_DIR}/resources/AppIcon.png ${APP_ICON}
  DEPENDS ${CMAKE_SOURCE_DIR}/resources/AppIcon.png ${CMAKE_SOURCE_DIR}/scripts/make-icns.sh
  COMMENT "Building AppIcon.icns"
  VERBATIM)

# Signing. Ad-hoc unless told otherwise (CI, GitHub releases). On a Mac where
# scripts/make-signing-identity.sh created "AWDLGuard Local Signing", builds sign
# with that certificate, so each build keeps the same signature on that Mac.
set(AWDLGUARD_SIGN_IDENTITY "" CACHE STRING
    "codesign identity for AWDLGuard.app: - for ad-hoc, a certificate name, or empty to pick")
set(SIGN_IDENTITY "${AWDLGUARD_SIGN_IDENTITY}")
if(NOT SIGN_IDENTITY)
  execute_process(COMMAND security find-identity -v -p codesigning
                  OUTPUT_VARIABLE CODESIGN_IDENTITIES ERROR_QUIET)
  if(CODESIGN_IDENTITIES MATCHES "\"AWDLGuard Local Signing\"")
    set(SIGN_IDENTITY "AWDLGuard Local Signing")
  else()
    set(SIGN_IDENTITY "-")
  endif()
endif()
message(STATUS "Signing AWDLGuard.app with: ${SIGN_IDENTITY}")

# Embed the daemon, its launchd job and the install scripts in the app (the app
# installs the helper itself), then sign the helper and the bundle.
set(HELPER_DIR ${APP_BUNDLE}/Contents/Resources/helper)
set(HELPER_STAMP ${CMAKE_BINARY_DIR}/app_bundle.stamp)
set(HELPER_FILES
  ${CMAKE_SOURCE_DIR}/launchd/local.awdlguard.daemon.plist
  ${CMAKE_SOURCE_DIR}/scripts/helper/install-helper.sh
  ${CMAKE_SOURCE_DIR}/scripts/helper/uninstall-awdlguard.sh
)
add_custom_command(OUTPUT ${HELPER_STAMP}
  COMMAND ${CMAKE_COMMAND} -E rm -rf ${APP_BUNDLE}
  COMMAND ${CMAKE_COMMAND} -E make_directory ${APP_BUNDLE}/Contents/MacOS ${HELPER_DIR}
  COMMAND install -m 755 ${APP_BINARY} ${APP_BUNDLE}/Contents/MacOS/AWDLGuard
  COMMAND install -m 644 ${CMAKE_BINARY_DIR}/Info.plist ${APP_BUNDLE}/Contents/Info.plist
  COMMAND install -m 644 ${APP_ICON} ${APP_BUNDLE}/Contents/Resources/AppIcon.icns
  COMMAND install -m 755 $<TARGET_FILE:awdlguardd> ${HELPER_DIR}/awdlguardd
  COMMAND install -m 644 ${CMAKE_SOURCE_DIR}/launchd/local.awdlguard.daemon.plist ${HELPER_DIR}/
  COMMAND install -m 755 ${CMAKE_SOURCE_DIR}/scripts/helper/install-helper.sh
          ${CMAKE_SOURCE_DIR}/scripts/helper/uninstall-awdlguard.sh ${HELPER_DIR}/
  COMMAND bash ${CMAKE_SOURCE_DIR}/scripts/sign-app.sh ${APP_BUNDLE} ${SIGN_IDENTITY}
  COMMAND ${CMAKE_COMMAND} -E touch ${HELPER_STAMP}
  DEPENDS AWDLGuard ${APP_BINARY} ${CMAKE_BINARY_DIR}/Info.plist ${APP_ICON} awdlguardd ${HELPER_FILES}
          ${CMAKE_SOURCE_DIR}/scripts/sign-app.sh
  COMMENT "Assembling AWDLGuard.app with its helper and signing it"
  VERBATIM)
add_custom_target(app_bundle ALL DEPENDS ${HELPER_STAMP})

# Installer package (app and helper in one step): cmake --build build --target pkg
set(PKG_PATH ${CMAKE_BINARY_DIR}/AWDLGuard-${PROJECT_VERSION}.pkg)
add_custom_target(pkg
  COMMAND bash ${CMAKE_SOURCE_DIR}/scripts/make-pkg.sh ${APP_BUNDLE} ${PKG_PATH}
  DEPENDS app_bundle
  COMMENT "Building ${PKG_PATH}"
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
  # Stand-in game process, under a name no real game uses: the installed helper sees it
  # too. Only a helper started with AWDLGUARD_TEST_GAME set to that name counts it.
  add_executable(fake_game tests/fake_game.cpp)
  set_target_properties(fake_game PROPERTIES OUTPUT_NAME awdlguard-test-game
                                             RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/fakegame)
  target_compile_definitions(daemon_tests PRIVATE
    AWDLGUARDD_PATH="$<TARGET_FILE:awdlguardd>"
    FAKE_GAME_PATH="$<TARGET_FILE:fake_game>"
    FAKE_GAME_NAME="$<TARGET_FILE_NAME:fake_game>")
  add_dependencies(daemon_tests awdlguardd fake_game)
  add_test(NAME daemon_tests COMMAND daemon_tests)
  set_tests_properties(daemon_tests PROPERTIES TIMEOUT 120)

  add_test(NAME helper_scripts
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/helper_scripts_test.sh ${APP_BUNDLE})
  set_tests_properties(helper_scripts PROPERTIES TIMEOUT 60)

  add_test(NAME app_icon COMMAND bash ${CMAKE_SOURCE_DIR}/tests/app_icon_test.sh ${APP_BUNDLE})
  set_tests_properties(app_icon PROPERTIES TIMEOUT 60)

  add_test(NAME signing COMMAND bash ${CMAKE_SOURCE_DIR}/tests/signing_test.sh ${CMAKE_SOURCE_DIR} ${APP_BUNDLE})
  set_tests_properties(signing PROPERTIES TIMEOUT 120)

  add_test(NAME pkg
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/pkg_test.sh ${CMAKE_SOURCE_DIR}/scripts/make-pkg.sh ${APP_BUNDLE})
  set_tests_properties(pkg PROPERTIES TIMEOUT 180)

  # The app's logic: what each screen shows, pinned by tests/swift/fixtures/golden.json.
  set(APP_TESTS ${CMAKE_BINARY_DIR}/swift/app_tests)  # not build/app_tests: make would confuse it with the target
  file(GLOB APP_TEST_SOURCES CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/tests/swift/*.swift)
  add_swift_executable(app_tests OUTPUT ${APP_TESTS} SOURCES ${APP_LOGIC_SOURCES} ${APP_TEST_SOURCES} FLAGS -Onone)
  set(SWIFT_FIXTURES ${CMAKE_SOURCE_DIR}/tests/swift/fixtures/replies.json ${CMAKE_SOURCE_DIR}/tests/swift/fixtures/golden.json)
  add_test(NAME app_tests COMMAND ${APP_TESTS} ${SWIFT_FIXTURES})
  set_tests_properties(app_tests PROPERTIES TIMEOUT 60)
  add_test(NAME app_tests_intel COMMAND bash ${CMAKE_SOURCE_DIR}/tests/run_intel.sh ${APP_TESTS} ${SWIFT_FIXTURES})
  set_tests_properties(app_tests_intel PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)

  add_test(NAME release
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/release_test.sh ${CMAKE_SOURCE_DIR} ${PROJECT_VERSION})
  set_tests_properties(release PROPERTIES TIMEOUT 30)

  # The release is universal: check every shipped binary has both halves, and
  # run the suites again as Intel code under Rosetta (skipped without it).
  add_test(NAME architectures
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/archs_test.sh ${APP_BUNDLE} $<TARGET_FILE:awdlguardd>)
  set_tests_properties(architectures PROPERTIES TIMEOUT 60)
  add_test(NAME unit_tests_intel
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/run_intel.sh $<TARGET_FILE:unit_tests>)
  set_tests_properties(unit_tests_intel PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
  add_test(NAME daemon_tests_intel
    COMMAND bash ${CMAKE_SOURCE_DIR}/tests/run_intel.sh $<TARGET_FILE:daemon_tests>)
  set_tests_properties(daemon_tests_intel PROPERTIES TIMEOUT 150 SKIP_RETURN_CODE 77)
endif()
