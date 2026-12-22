#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <string>
#include <utility>

#include <netinet/in.h>

// Now, on two clocks: `awake` stands still while the Mac sleeps, `total` runs on.
struct PingTime {
    std::chrono::nanoseconds awake;
    std::chrono::nanoseconds total;
    static PingTime now();
};

// ICMP echo over a SOCK_DGRAM/IPPROTO_ICMP socket, which macOS allows without
// root. Synchronous: one echo in flight at a time.
class Pinger {
public:
    // What ping_once returns for a ping the Mac slept through: neither a
    // round-trip time nor a lost packet.
    static constexpr double kSlept = -2;

    // Looks up a host's IPv4 address.
    using Resolver = std::function<bool(const std::string& host, sockaddr_in& address, std::string* err)>;
    static bool resolve(const std::string& host, sockaddr_in& address, std::string* err);

    explicit Pinger(std::function<PingTime()> now = PingTime::now, Resolver resolver = resolve);
    Pinger(const Pinger&) = delete;
    Pinger& operator=(const Pinger&) = delete;
    ~Pinger();

    // Makes host the target. False if it can't be looked up (now); each ping then tries again.
    bool set_target(const std::string& host, std::string* err = nullptr);
    bool has_target() const { return has_target_; }

    // Round-trip time in milliseconds, -1 on timeout, error or while the target is unknown, or kSlept.
    double ping_once(int timeout_ms);

private:
    std::function<PingTime()> now_;
    Resolver resolver_;
    std::string host_;
    uint8_t token_[16];  // sent with each ping: tells its reply from those to other programs' pings
    int fd_ = -1;
    uint16_t seq_ = 0;
    bool has_target_ = false;
    sockaddr_in addr_{};
};
