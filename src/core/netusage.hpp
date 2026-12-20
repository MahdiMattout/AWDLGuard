#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace awdl {

struct NetUsage {
    std::string process;
    int pid = 0;
    std::uint64_t bytes_in = 0;   // during the sample interval
    std::uint64_t bytes_out = 0;
};

// Parses `nettop -P -d -L 2 -x -J bytes_in,bytes_out` CSV. Only the last block
// is used: with -d it holds the bytes moved during the interval.
std::vector<NetUsage> parse_nettop(const std::string& csv);

// One row per process name (bytes summed; pid of the biggest contributor),
// busiest first; rows without traffic are dropped.
std::vector<NetUsage> aggregate_by_process(const std::vector<NetUsage>& rows);

// Runs nettop for one interval of `seconds` and parses it; nullopt if it fails.
// `nettop` is the binary to run (tests pass a stand-in).
std::optional<std::vector<NetUsage>> sample_net_usage(int seconds = 1, const char* nettop = "/usr/bin/nettop");

}  // namespace awdl
