#pragma once

#include <cstdint>
#include <string>

#include <netinet/in.h>

// ICMP echo over a SOCK_DGRAM/IPPROTO_ICMP socket, which macOS allows without
// root. Synchronous: one echo in flight at a time.
class Pinger {
public:
    Pinger() = default;
    Pinger(const Pinger&) = delete;
    Pinger& operator=(const Pinger&) = delete;
    ~Pinger();

    // Resolves host (IPv4) and makes it the target.
    bool set_target(const std::string& host, std::string* err = nullptr);
    bool has_target() const { return has_target_; }

    // Round-trip time in milliseconds, or -1 on timeout/error.
    double ping_once(int timeout_ms);

private:
    int fd_ = -1;
    uint16_t seq_ = 0;
    uint16_t ident_ = 0;
    bool has_target_ = false;
    sockaddr_in addr_{};
};
