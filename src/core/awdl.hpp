#pragma once

#include <functional>
#include <string>

namespace awdl {

inline constexpr const char* kInterface = "awdl0";

// 1 = up, 0 = down, -1 = interface missing / error.
int is_up(const std::string& name);

// Sets or clears IFF_UP on the interface (needs root). Returns false and fills
// err on failure.
bool set_up(const std::string& name, bool up, std::string* err = nullptr);

// Listens on a PF_ROUTE socket for RTM_IFINFO messages, which the kernel sends
// whenever any interface's flags change. This is how we react within
// microseconds when macOS brings awdl0 back up, without polling.
class InterfaceWatcher {
public:
    using Callback = std::function<void(unsigned ifindex, int flags)>;

    InterfaceWatcher() = default;
    InterfaceWatcher(const InterfaceWatcher&) = delete;
    InterfaceWatcher& operator=(const InterfaceWatcher&) = delete;
    ~InterfaceWatcher();

    bool open(std::string* err = nullptr);

    // Waits up to timeout_ms for one routing message and invokes cb if it is
    // an interface-info message.
    void poll_once(int timeout_ms, const Callback& cb);

private:
    int fd_ = -1;
};

}  // namespace awdl
