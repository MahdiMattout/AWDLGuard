#pragma once

#include <string>
#include <vector>

namespace awdl {

// Short names (proc_name) of all running processes, without macOS's own programs.
std::vector<std::string> running_process_names();

// True for an executable that is part of macOS (under /System, /usr/libexec, /bin…).
bool is_macos_program(const std::string& path);

}  // namespace awdl
