#pragma once

#include <optional>
#include <string>

// Line protocol between the menu bar app and the daemon over a Unix socket.
// Requests (one line each):
//   STATUS            -> status JSON
//   GUARD ON|OFF      -> status JSON
//   TARGET <host>     -> status JSON ("command_error" set if rejected)
// Every response is one line of JSON.
namespace ipc {

inline constexpr const char* kDefaultSocketPath = "/var/run/awdlguard.sock";

// $AWDLGUARD_SOCKET if set (handy for testing), else the default path.
std::string socket_path();

// Sends one request line and returns the response line, or nullopt if the
// daemon is unreachable.
std::optional<std::string> request(const std::string& line, const std::string& path, int timeout_ms = 1500);

}  // namespace ipc
