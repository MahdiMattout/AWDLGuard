#include "json.hpp"

#include <cstdio>

namespace awdl {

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

JsonObject& JsonObject::raw(const char* key, const std::string& json) {
    fields_ += (fields_.empty() ? "\"" : ",\"") + std::string(key) + "\":" + json;
    return *this;
}

std::string json_number(double value, int decimals) {
    char buf[352];  // the longest double has 309 digits before the point
    std::snprintf(buf, sizeof buf, "%.*f", decimals, value);
    return buf;
}

}  // namespace awdl
