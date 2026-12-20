#include "config.hpp"

#include <algorithm>
#include <cctype>

namespace awdl {

bool valid_host(const std::string& h) {
    if (h.empty() || h.size() > 253) return false;
    return std::all_of(h.begin(), h.end(), [](char c) {
        return std::isalnum(static_cast<unsigned char>(c)) || c == '.' || c == '-';
    });
}

Config parse_config(std::istream& in, Config base) {
    std::string line;
    while (std::getline(in, line)) {
        const auto eq = line.find('=');
        if (eq == std::string::npos) continue;
        const std::string key = line.substr(0, eq), val = line.substr(eq + 1);
        if (key == "guard") base.guard = (val == "1");
        else if (key == "target" && valid_host(val)) base.target = val;
    }
    return base;
}

std::string serialize_config(const Config& c) {
    return std::string("guard=") + (c.guard ? "1" : "0") + "\n" + "target=" + c.target + "\n";
}

std::string json_escape(const std::string& s) {
    std::string out;
    for (const char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) continue;
                out += c;
        }
    }
    return out;
}

}  // namespace awdl
