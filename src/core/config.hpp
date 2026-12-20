#pragma once

#include <istream>
#include <string>

namespace awdl {

// Persisted daemon settings, stored as key=value lines.
struct Config {
    bool guard = true;
    std::string target = "1.1.1.1";
};

// Ping target: 1-253 chars of letters, digits, '.' and '-'.
bool valid_host(const std::string& host);

// Applies "guard=" and "target=" lines on top of base. Lines without '=',
// unknown keys and invalid targets are ignored; any guard value other than
// "1" means off.
Config parse_config(std::istream& in, Config base = {});

std::string serialize_config(const Config& config);

// Escapes a string for a JSON string literal; other control characters are dropped.
std::string json_escape(const std::string& s);

}  // namespace awdl
