#include "procs.hpp"

#include <libproc.h>
#include <sys/proc_info.h>

namespace awdl {

std::vector<std::string> running_process_names() {
    std::vector<std::string> names;
    const int count = ::proc_listallpids(nullptr, 0);
    if (count <= 0) return names;
    std::vector<pid_t> pids(static_cast<std::size_t>(count) + 64);
    const int n = ::proc_listallpids(pids.data(), static_cast<int>(pids.size() * sizeof(pid_t)));
    if (n <= 0) return names;
    names.reserve(static_cast<std::size_t>(n));
    char buf[2 * MAXCOMLEN + 1];
    char path[PROC_PIDPATHINFO_MAXSIZE];
    for (int i = 0; i < n; ++i) {
        const pid_t pid = pids[static_cast<std::size_t>(i)];
        if (pid <= 0) continue;
        // macOS's own programs can share a name with a game's (Apple's parsecd and Parsec's).
        // A path that can't be read keeps the process listed.
        if (::proc_pidpath(pid, path, sizeof path) > 0 && is_macos_program(path)) continue;
        if (::proc_name(pid, buf, sizeof buf) > 0) names.emplace_back(buf);
    }
    return names;
}

bool is_macos_program(const std::string& path) {
    auto under = [&](const char* dir) { return path.rfind(dir, 0) == 0; };
    if (under("/System/Volumes/Data/")) return false;  // the user's own files, as seen from the system volume
    for (const char* dir : {"/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/usr/lib/", "/bin/", "/sbin/"})
        if (under(dir)) return true;
    return false;
}

}  // namespace awdl
