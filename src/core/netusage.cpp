#include "netusage.hpp"

#include <fcntl.h>
#include <poll.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <csignal>
#include <cstdlib>
#include <sstream>

extern char** environ;

namespace awdl {

std::vector<NetUsage> parse_nettop(const std::string& csv) {
    std::vector<std::string> lines;
    std::istringstream in(csv);
    for (std::string line; std::getline(in, line);) lines.push_back(line);

    // Each sample block starts with the header ",bytes_in,bytes_out,".
    std::size_t start = lines.size();
    for (std::size_t i = 0; i < lines.size(); ++i)
        if (lines[i].rfind(",bytes_in", 0) == 0) start = i + 1;

    std::vector<NetUsage> out;
    for (std::size_t i = start; i < lines.size(); ++i) {
        const std::string& l = lines[i];
        const auto c1 = l.find(',');
        if (c1 == std::string::npos || c1 == 0) continue;
        const auto c2 = l.find(',', c1 + 1);
        if (c2 == std::string::npos) continue;
        const std::string who = l.substr(0, c1);
        const auto dot = who.rfind('.');
        if (dot == std::string::npos || dot == 0) continue;
        char* end = nullptr;
        NetUsage u;
        u.process = who.substr(0, dot);
        u.pid = static_cast<int>(std::strtol(who.c_str() + dot + 1, &end, 10));
        if (*end != '\0') continue;
        u.bytes_in = std::strtoull(l.c_str() + c1 + 1, &end, 10);
        if (end != l.c_str() + c2) continue;
        u.bytes_out = std::strtoull(l.c_str() + c2 + 1, &end, 10);
        out.push_back(std::move(u));
    }
    return out;
}

std::vector<NetUsage> aggregate_by_process(const std::vector<NetUsage>& rows) {
    std::vector<NetUsage> out;
    std::vector<std::uint64_t> top;  // biggest single-pid traffic seen for out[i]
    for (const auto& r : rows) {
        const std::uint64_t bytes = r.bytes_in + r.bytes_out;
        if (bytes == 0) continue;
        auto it = std::find_if(out.begin(), out.end(), [&](const NetUsage& u) { return u.process == r.process; });
        if (it == out.end()) {
            out.push_back(r);
            top.push_back(bytes);
            continue;
        }
        const auto i = static_cast<std::size_t>(it - out.begin());
        it->bytes_in += r.bytes_in;
        it->bytes_out += r.bytes_out;
        if (bytes > top[i]) {
            top[i] = bytes;
            it->pid = r.pid;
        }
    }
    std::stable_sort(out.begin(), out.end(), [](const NetUsage& a, const NetUsage& b) {
        return a.bytes_in + a.bytes_out > b.bytes_in + b.bytes_out;
    });
    return out;
}

std::optional<std::vector<NetUsage>> sample_net_usage(int seconds, const char* nettop) {
    int fds[2];
    if (::pipe(fds) != 0) return std::nullopt;
    const std::string interval = std::to_string(seconds > 0 ? seconds : 1);
    const char* argv[] = {nettop, "-P", "-d", "-L", "2", "-s", interval.c_str(), "-x",
                          "-J", "bytes_in,bytes_out", nullptr};
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addclose(&fa, fds[0]);
    pid_t pid = -1;
    const int rc = ::posix_spawn(&pid, argv[0], &fa, nullptr, const_cast<char**>(argv), environ);
    posix_spawn_file_actions_destroy(&fa);
    ::close(fds[1]);
    if (rc != 0) {
        ::close(fds[0]);
        return std::nullopt;
    }

    std::string out;
    char buf[8192];
    // nettop exits by itself after its samples, but it takes about 5 s on top of
    // them (macOS 26). The deadline only guards against one that hangs.
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(seconds + 20);
    for (;;) {
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - std::chrono::steady_clock::now()).count();
        if (left <= 0) break;
        pollfd p{fds[0], POLLIN, 0};
        if (::poll(&p, 1, static_cast<int>(left)) <= 0) break;
        const ssize_t n = ::read(fds[0], buf, sizeof buf);
        if (n <= 0) break;
        out.append(buf, static_cast<std::size_t>(n));
    }
    ::close(fds[0]);
    ::kill(pid, SIGTERM);
    int status = 0;
    ::waitpid(pid, &status, 0);
    if (out.empty()) return std::nullopt;
    return parse_nettop(out);
}

}  // namespace awdl
