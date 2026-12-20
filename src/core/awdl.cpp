#include "awdl.hpp"

#include <net/if.h>
#include <net/route.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

namespace awdl {

namespace {

struct Fd {
    int fd;
    explicit Fd(int f) : fd(f) {}
    ~Fd() { if (fd >= 0) ::close(fd); }
};

bool get_flags(int s, const std::string& name, ifreq& ifr) {
    std::memset(&ifr, 0, sizeof ifr);
    ::strlcpy(ifr.ifr_name, name.c_str(), sizeof ifr.ifr_name);
    return ::ioctl(s, SIOCGIFFLAGS, &ifr) == 0;
}

}  // namespace

int is_up(const std::string& name) {
    Fd s(::socket(AF_INET, SOCK_DGRAM, 0));
    if (s.fd < 0) return -1;
    ifreq ifr;
    if (!get_flags(s.fd, name, ifr)) return -1;
    return (ifr.ifr_flags & IFF_UP) ? 1 : 0;
}

bool set_up(const std::string& name, bool up, std::string* err) {
    Fd s(::socket(AF_INET, SOCK_DGRAM, 0));
    if (s.fd < 0) {
        if (err) *err = std::strerror(errno);
        return false;
    }
    ifreq ifr;
    if (!get_flags(s.fd, name, ifr)) {
        if (err) *err = std::strerror(errno);
        return false;
    }
    const short old_flags = ifr.ifr_flags;
    const short new_flags = up ? static_cast<short>(old_flags | IFF_UP)
                               : static_cast<short>(old_flags & ~IFF_UP);
    if (new_flags == old_flags) return true;
    ifr.ifr_flags = new_flags;
    if (::ioctl(s.fd, SIOCSIFFLAGS, &ifr) != 0) {
        if (err) *err = std::strerror(errno);
        return false;
    }
    return true;
}

InterfaceWatcher::~InterfaceWatcher() {
    if (fd_ >= 0) ::close(fd_);
}

bool InterfaceWatcher::open(std::string* err) {
    fd_ = ::socket(PF_ROUTE, SOCK_RAW, AF_UNSPEC);
    if (fd_ < 0) {
        if (err) *err = std::strerror(errno);
        return false;
    }
    return true;
}

void InterfaceWatcher::poll_once(int timeout_ms, const Callback& cb) {
    if (fd_ < 0) return;
    pollfd p{fd_, POLLIN, 0};
    if (::poll(&p, 1, timeout_ms) <= 0) return;

    // A routing socket returns exactly one message per read.
    alignas(rt_msghdr) char buf[8192];
    const ssize_t n = ::read(fd_, buf, sizeof buf);
    if (n < static_cast<ssize_t>(sizeof(if_msghdr))) return;

    const auto* hdr = reinterpret_cast<const rt_msghdr*>(buf);
    if (hdr->rtm_version != RTM_VERSION || hdr->rtm_type != RTM_IFINFO) return;

    const auto* ifm = reinterpret_cast<const if_msghdr*>(buf);
    cb(ifm->ifm_index, ifm->ifm_flags);
}

}  // namespace awdl
