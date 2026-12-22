#pragma once

#include <concepts>
#include <string>

namespace awdl {

// Escapes for a JSON string; control characters other than newlines are dropped.
std::string json_escape(const std::string& s);

std::string json_number(double value, int decimals = 2);

// Builds a one-line JSON object, field by field.
class JsonObject {
public:
    JsonObject& add(const char* key, const std::string& text) { return raw(key, "\"" + json_escape(text) + "\""); }
    JsonObject& add(const char* key, const char* text) { return add(key, std::string(text)); }
    JsonObject& add(const char* key, bool value) { return raw(key, value ? "true" : "false"); }
    JsonObject& add(const char* key, std::integral auto value) { return raw(key, std::to_string(value)); }
    JsonObject& add(const char* key, double value, int decimals = 2) { return raw(key, json_number(value, decimals)); }
    JsonObject& raw(const char* key, const std::string& json);  // a value that is JSON already

    std::string str() const { return "{" + fields_ + "}"; }

private:
    std::string fields_;
};

// "[...]" with to_json(item) for each item.
template <typename Items, typename ToJson>
std::string json_array(const Items& items, ToJson to_json) {
    std::string out;
    for (const auto& item : items) out += (out.empty() ? "" : ",") + to_json(item);
    return "[" + out + "]";
}

}  // namespace awdl
