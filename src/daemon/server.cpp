#include "server.hpp"

#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>
#include <optional>

namespace {

constexpr std::size_t kMaxCommand = 1024;

// So that a client that stalls or leaves can't hold up or stop the daemon.
void limit_client(int client) {
    const timeval one_second{1, 0};
    ::setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &one_second, sizeof one_second);
    ::setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &one_second, sizeof one_second);
    const int on = 1;
    ::setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
}

// The client's line without its ending (\n or \r\n); nullopt if it never ended one.
std::optional<std::string> read_line(int client) {
    std::string line;
    char buf[512];
    while (line.find('\n') == std::string::npos && line.size() < kMaxCommand) {
        const ssize_t n = ::read(client, buf, sizeof buf);
        if (n <= 0) break;
        line.append(buf, static_cast<std::size_t>(n));
    }
    const auto end = line.find('\n');
    if (end == std::string::npos) return std::nullopt;
    line.resize(end);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    return line;
}

void write_all(int client, const std::string& text) {
    std::size_t done = 0;
    while (done < text.size()) {
        const ssize_t n = ::write(client, text.data() + done, text.size() - done);
        if (n <= 0) return;
        done += static_cast<std::size_t>(n);
    }
}

}  // namespace

bool CommandServer::open(std::string* err) {
    sockaddr_un addr{};
    if (path_.size() >= sizeof addr.sun_path) {
        *err = "socket path too long";
        return false;
    }
    addr.sun_family = AF_UNIX;
    ::strlcpy(addr.sun_path, path_.c_str(), sizeof addr.sun_path);

    fd_ = ::socket(AF_UNIX, SOCK_STREAM, 0);
    ::unlink(path_.c_str());  // left behind if the last daemon crashed
    if (fd_ < 0 || ::bind(fd_, reinterpret_cast<const sockaddr*>(&addr), sizeof addr) != 0 || ::listen(fd_, 8) != 0) {
        *err = "cannot listen on " + path_ + ": " + std::strerror(errno);
        return false;
    }
    // Commands only toggle the guard / ping target, so any local user may talk to us.
    ::chmod(path_.c_str(), 0666);
    return true;
}

void CommandServer::serve_next(int timeout_ms, const Handler& handler) {
    pollfd p{fd_, POLLIN, 0};
    if (::poll(&p, 1, timeout_ms) <= 0) return;
    const int client = ::accept(fd_, nullptr, nullptr);
    if (client < 0) return;
    limit_client(client);
    if (const auto command = read_line(client)) write_all(client, handler(*command) + "\n");
    ::close(client);
}

void CommandServer::close() {
    if (fd_ < 0) return;
    ::close(fd_);
    ::unlink(path_.c_str());
    fd_ = -1;
}
