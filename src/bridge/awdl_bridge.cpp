#include "awdl_bridge.h"

#include "games.hpp"
#include "helper.hpp"
#include "ipc.hpp"
#include "json.hpp"
#include "netusage.hpp"

#include <libproc.h>
#include <sys/param.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>

namespace {

char *dup(const std::string &s) { return ::strdup(s.c_str()); }
std::string str(const char *s) { return s ? s : ""; }

}  // namespace

extern "C" {

char *awdl_request(const char *command) {
    const auto reply = ipc::request(str(command), ipc::socket_path());
    return reply ? dup(*reply) : nullptr;
}

int awdl_helper_state(bool daemon_reachable, const char *daemon_version, const char *app_version,
                      bool launchd_plist_installed) {
    switch (awdl::helper_state(daemon_reachable, str(daemon_version), str(app_version), launchd_plist_installed)) {
        case awdl::HelperState::NotInstalled: return AWDL_HELPER_NOT_INSTALLED;
        case awdl::HelperState::NotRunning: return AWDL_HELPER_NOT_RUNNING;
        case awdl::HelperState::Outdated: return AWDL_HELPER_OUTDATED;
        case awdl::HelperState::Ready: return AWDL_HELPER_READY;
    }
    return AWDL_HELPER_NOT_INSTALLED;
}

char *awdl_helper_shell_command(const char *bundle_path, const char *script) {
    return dup(awdl::helper_shell_command(str(bundle_path), str(script)));
}

char *awdl_applescript_quote(const char *s) { return dup(awdl::applescript_quote(str(s))); }

bool awdl_running_from_disk_image(const char *bundle_path) { return awdl::running_from_disk_image(str(bundle_path)); }

char *awdl_net_usage_json(int seconds, int limit) {
    const auto sample = awdl::sample_net_usage(seconds);
    if (!sample) return nullptr;
    auto rows = awdl::aggregate_by_process(*sample);
    if (rows.size() > static_cast<std::size_t>(std::max(limit, 0))) rows.resize(static_cast<std::size_t>(std::max(limit, 0)));
    return dup(awdl::json_array(rows, [](const awdl::NetUsage &u) {
        return awdl::JsonObject().add("process", u.process).add("pid", u.pid).add("in", u.bytes_in).add("out", u.bytes_out).str();
    }));
}

char *awdl_game_kind_for_process(const char *process_name) {
    const auto game = awdl::game_for_process(str(process_name));
    if (!game) return nullptr;
    return dup(awdl::game_kind(*game).value_or("game"));
}

char *awdl_process_name(int pid) {
    char buf[2 * MAXCOMLEN + 1] = {};
    if (pid <= 0 || proc_name(pid, buf, sizeof buf) <= 0) return nullptr;
    return ::strdup(buf);
}

void awdl_free(char *p) { std::free(p); }

}  // extern "C"
