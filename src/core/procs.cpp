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
    for (int i = 0; i < n; ++i) {
        if (pids[static_cast<std::size_t>(i)] <= 0) continue;
        if (::proc_name(pids[static_cast<std::size_t>(i)], buf, sizeof buf) > 0) names.emplace_back(buf);
    }
    return names;
}

}  // namespace awdl
