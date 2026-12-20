#pragma once

#include <string>

// Logic behind the app's "install / update helper" flow. The helper is the
// root daemon; the app bundle carries a copy of it plus install scripts in
// Contents/Resources/helper and installs it with an admin prompt.
namespace awdl {

enum class HelperState {
    NotInstalled,  // no launchd job and no daemon answering
    NotRunning,    // launchd job installed but daemon not answering
    Outdated,      // daemon answering but its version differs from the app's
    Ready,         // daemon answering with the app's version
};

HelperState helper_state(bool daemon_reachable, const std::string& daemon_version,
                         const std::string& app_version, bool launchd_plist_installed);

// "..." AppleScript string literal with quotes and backslashes escaped.
std::string applescript_quote(const std::string& s);

// Shell command that runs <bundle>/Contents/Resources/helper/<script> with the
// bundle path as its argument, single-quoted for /bin/sh.
std::string helper_shell_command(const std::string& bundle_path, const std::string& script);

// True when the app runs from a mounted disk image or from Gatekeeper's
// App Translocation, i.e. it hasn't been moved to Applications yet.
bool running_from_disk_image(const std::string& bundle_path);

}  // namespace awdl
