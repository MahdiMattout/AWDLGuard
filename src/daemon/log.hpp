#pragma once

#include <string>

// One timestamped line to stderr, which launchd sends to /var/log/awdlguard.log.
void log(const std::string& message);
