#include "helper.hpp"

namespace awdl {

HelperState helper_state(bool daemon_reachable, const std::string& daemon_version,
                         const std::string& app_version, bool launchd_plist_installed) {
    if (daemon_reachable) return daemon_version == app_version ? HelperState::Ready : HelperState::Outdated;
    return launchd_plist_installed ? HelperState::NotRunning : HelperState::NotInstalled;
}

std::string applescript_quote(const std::string& s) {
    std::string out = "\"";
    for (const char c : s) {
        if (c == '"' || c == '\\') out += '\\';
        out += c;
    }
    return out + "\"";
}

namespace {

std::string shell_quote(const std::string& s) {
    std::string out = "'";
    for (const char c : s) {
        if (c == '\'') out += "'\\''";
        else out += c;
    }
    return out + "'";
}

}  // namespace

std::string helper_shell_command(const std::string& bundle_path, const std::string& script) {
    return "/bin/bash " + shell_quote(bundle_path + "/Contents/Resources/helper/" + script) + " " +
           shell_quote(bundle_path);
}

bool running_from_disk_image(const std::string& bundle_path) {
    return bundle_path.rfind("/Volumes/", 0) == 0 || bundle_path.find("/AppTranslocation/") != std::string::npos;
}

}  // namespace awdl
