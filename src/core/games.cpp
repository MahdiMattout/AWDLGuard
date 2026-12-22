#include "games.hpp"

#include "files.hpp"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>

namespace awdl {

const std::vector<GameRule>& known_games() {
    // Exact process names as proc_name reports them (the executable's file name).
    // GeForceNOWContainer isn't one: it can keep running for days after the app quits.
    static const std::vector<GameRule> rules = {
        {"GeForce NOW", "streaming", {"GeForceNOW", "GeForceNOWStreamer"}},
        {"League of Legends", "game", {"LeagueClient", "LeagueClientUx", "LeagueofLegends", "League of Legends"}},
        {"Teamfight Tactics", "game", {"TFTClient-Mac-Shipping"}},
        {"Roblox", "game", {"RobloxPlayer"}},
        {"Steam", "launcher", {"steam_osx"}},
        {"Epic Games", "launcher", {"EpicGamesLauncher"}},
        {"Battle.net", "launcher", {"Battle.net"}},
        {"Moonlight", "streaming", {"Moonlight"}},
        {"Parsec", "streaming", {"parsecd"}},
        {"Shadow", "streaming", {"Shadow", "ShadowPC"}},
        {"PS Remote Play", "streaming", {"RemotePlay"}},
    };
    // Tests only: a helper started with AWDLGUARD_TEST_GAME=<process name> also counts that
    // process, as "Test Game". The installed helper never sets it, so test runs don't show up there.
    static const std::vector<GameRule> with_test_game = [] {
        auto all = rules;
        if (const char* p = std::getenv("AWDLGUARD_TEST_GAME"); p && *p) all.push_back({"Test Game", "game", {p}});
        return all;
    }();
    return with_test_game;
}

std::optional<std::string> game_for_process(const std::string& process_name) {
    for (const auto& g : known_games())
        if (std::find(g.processes.begin(), g.processes.end(), process_name) != g.processes.end()) return g.name;
    return std::nullopt;
}

std::optional<std::string> game_kind(const std::string& game_name) {
    for (const auto& g : known_games())
        if (g.name == game_name) return g.kind;
    return std::nullopt;
}

std::vector<std::string> games_running(const std::vector<std::string>& process_names) {
    std::vector<std::string> out;
    for (const auto& p : process_names)
        if (auto g = game_for_process(p)) out.push_back(*g);
    std::sort(out.begin(), out.end());
    out.erase(std::unique(out.begin(), out.end()), out.end());
    return out;
}

SessionTracker::Changes SessionTracker::update(const std::vector<std::string>& running_games, std::time_t now) {
    Changes changes;
    // End sessions whose game is gone.
    for (auto it = active_.begin(); it != active_.end();) {
        if (std::find(running_games.begin(), running_games.end(), it->name) == running_games.end()) {
            changes.ended.push_back(it->name);
            it->end = now;
            it->summary = summarize(it->samples);
            it->samples.clear();
            it->samples.shrink_to_fit();
            finished_.push_back(std::move(*it));
            while (finished_.size() > max_) finished_.pop_front();
            it = active_.erase(it);
        } else {
            ++it;
        }
    }
    // Start sessions for new games.
    for (const auto& name : running_games) {
        const bool known = std::any_of(active_.begin(), active_.end(), [&](const GameSession& s) { return s.name == name; });
        if (!known) {
            GameSession s;
            s.name = name;
            s.start = now;
            active_.push_back(std::move(s));
            changes.started.push_back(name);
        }
    }
    return changes;
}

void SessionTracker::add_sample(double rtt_ms) {
    for (auto& s : active_) s.samples.push_back(rtt_ms);
}

void SessionTracker::add_block() {
    for (auto& s : active_) ++s.blocks;
}

void SessionTracker::restore_finished(std::deque<GameSession> sessions) {
    finished_ = std::move(sessions);
    while (finished_.size() > max_) finished_.pop_front();
}

std::string serialize_session(const GameSession& s) {
    const auto& m = s.summary;
    char buf[512];
    std::snprintf(buf, sizeof buf, "gs1 %lld %lld %llu %zu %zu %.17g %.17g %.17g %.17g %.17g %.17g %zu ",
                  static_cast<long long>(s.start), static_cast<long long>(s.end),
                  static_cast<unsigned long long>(s.blocks), m.n, m.lost, m.avg, m.p50, m.p95, m.max, m.jitter,
                  m.loss, m.spikes);
    return buf + s.name;  // name last: it may contain spaces
}

namespace {

// Whether a session read from disk can be one, and can be shown: the app rejects a
// whole list over one name that isn't text or one number out of range.
bool plausible(const GameSession& s) {
    constexpr long long kLatest = 100'000'000'000;  // the year 5138
    constexpr std::uint64_t kMost = 1'000'000'000;   // pings: 30 years of them
    const auto& m = s.summary;
    const bool text = !s.name.empty() && std::all_of(s.name.begin(), s.name.end(), [](char c) { return c >= ' ' && c <= '~'; });
    const bool times = s.start >= 0 && s.start <= kLatest && s.end >= 0 && s.end <= kLatest;
    return text && times && s.blocks <= kMost && m.n <= kMost && m.lost <= m.n && m.spikes <= m.n;
}

}  // namespace

std::optional<GameSession> parse_session(const std::string& line) {
    std::istringstream in(line);
    std::string tag;
    GameSession s;
    auto& m = s.summary;
    if (!(in >> tag) || tag != "gs1") return std::nullopt;
    if (!(in >> s.start >> s.end >> s.blocks >> m.n >> m.lost >> m.avg >> m.p50 >> m.p95 >> m.max >> m.jitter >>
          m.loss >> m.spikes))
        return std::nullopt;
    in.get();  // the single space before the name
    std::getline(in, s.name);
    if (!plausible(s)) return std::nullopt;
    return s;
}

std::deque<GameSession> load_sessions(const std::string& path) {
    std::deque<GameSession> sessions;
    std::ifstream in(path);
    for (std::string line; std::getline(in, line);)
        if (auto s = parse_session(line)) sessions.push_back(std::move(*s));
    return sessions;
}

bool save_sessions(const std::string& path, const std::deque<GameSession>& sessions) {
    std::string text;
    for (const auto& s : sessions) text += serialize_session(s) + "\n";
    return replace_file(path, text);
}

}  // namespace awdl
