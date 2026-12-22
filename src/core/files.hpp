#pragma once

#include <string>

namespace awdl {

// Replaces the file in one step (creating its folder if needed), so a crash or power
// cut leaves the old contents or the new, never half of them. False if it failed,
// with the old file untouched.
bool replace_file(const std::string& path, const std::string& contents);

}  // namespace awdl
