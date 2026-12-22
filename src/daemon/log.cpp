#include "log.hpp"

#include <ctime>
#include <iomanip>
#include <iostream>

void log(const std::string& message) {
    const std::time_t now = std::time(nullptr);
    std::tm tm{};
    ::localtime_r(&now, &tm);
    std::cerr << std::put_time(&tm, "%Y-%m-%d %H:%M:%S") << " awdlguardd: " << message << std::endl;
}
