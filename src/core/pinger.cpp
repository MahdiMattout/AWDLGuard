#include "pinger.hpp"

#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cstring>
#include <ctime>

namespace {

uint16_t checksum(const uint8_t* data, size_t len) {
    uint32_t sum = 0;
    for (size_t i = 0; i + 1 < len; i += 2) sum += static_cast<uint32_t>(data[i] << 8 | data[i + 1]);
    if (len & 1) sum += static_cast<uint32_t>(data[len - 1] << 8);
    while (sum >> 16) sum = (sum & 0xffff) + (sum >> 16);
    return htons(static_cast<uint16_t>(~sum));
}

}  // namespace

PingTime PingTime::now() {
    return {std::chrono::nanoseconds(::clock_gettime_nsec_np(CLOCK_UPTIME_RAW)),
            std::chrono::nanoseconds(::clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW))};
}

namespace {

bool slept_between(const PingTime& a, const PingTime& b) {
    // The clocks are read one after the other, so allow for a small difference.
    return (b.total - a.total) - (b.awake - a.awake) > std::chrono::milliseconds(100);
}

}  // namespace

Pinger::~Pinger() {
    if (fd_ >= 0) ::close(fd_);
}

bool Pinger::set_target(const std::string& host, std::string* err) {
    has_target_ = false;
    addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    addrinfo* res = nullptr;
    const int rc = ::getaddrinfo(host.c_str(), nullptr, &hints, &res);
    if (rc != 0 || !res) {
        if (err) *err = ::gai_strerror(rc);
        return false;
    }
    std::memcpy(&addr_, res->ai_addr, sizeof addr_);
    ::freeaddrinfo(res);
    ident_ = static_cast<uint16_t>(::getpid() & 0xffff);
    has_target_ = true;
    return true;
}

double Pinger::ping_once(int timeout_ms) {
    if (!has_target_) return -1;
    if (fd_ < 0) {
        fd_ = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
        if (fd_ < 0) return -1;
    }

    const uint16_t seq = ++seq_;
    uint8_t pkt[64] = {};
    pkt[0] = ICMP_ECHO;  // type
    pkt[1] = 0;          // code
    const uint16_t nid = htons(ident_), nseq = htons(seq);
    std::memcpy(pkt + 4, &nid, 2);
    std::memcpy(pkt + 6, &nseq, 2);
    std::memcpy(pkt + 8, "AWDLGuard-probe", 15);
    const uint16_t ck = checksum(pkt, sizeof pkt);
    std::memcpy(pkt + 2, &ck, 2);

    const PingTime sent = now_();
    if (::sendto(fd_, pkt, sizeof pkt, 0, reinterpret_cast<const sockaddr*>(&addr_), sizeof addr_) < 0)
        return -1;

    const auto deadline = sent.awake + std::chrono::milliseconds(timeout_ms);
    uint8_t buf[1500];
    for (;;) {
        const PingTime now = now_();
        if (slept_between(sent, now)) return kSlept;
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now.awake).count();
        if (left <= 0) return -1;
        pollfd p{fd_, POLLIN, 0};
        if (::poll(&p, 1, static_cast<int>(left)) <= 0) return slept_between(sent, now_()) ? kSlept : -1;
        const ssize_t n = ::recv(fd_, buf, sizeof buf, 0);
        if (n <= 0) continue;

        // macOS hands back the IP header on ICMP datagram sockets; skip it.
        size_t off = 0;
        if ((buf[0] >> 4) == 4) off = static_cast<size_t>(buf[0] & 0x0f) * 4;
        if (static_cast<size_t>(n) < off + 8) continue;
        const uint8_t* icmp = buf + off;
        uint16_t rseq;
        std::memcpy(&rseq, icmp + 6, 2);
        if (icmp[0] == ICMP_ECHOREPLY && ntohs(rseq) == seq) {
            const PingTime got = now_();
            if (slept_between(sent, got)) return kSlept;
            return std::chrono::duration<double, std::milli>(got.awake - sent.awake).count();
        }
        // Stale reply from an earlier, timed-out probe: keep waiting.
    }
}
