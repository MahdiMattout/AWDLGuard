#include "replies.hpp"

#include "json.hpp"

#include <algorithm>
#include <iterator>
#include <vector>

namespace awdl {

namespace {

constexpr std::size_t kGraphPings = 120;     // the app's live graph: 2 minutes
constexpr std::size_t kStatsPings = 60;      // "stats" covers the last minute
constexpr std::size_t kReportedEvents = 200;
constexpr std::time_t kHour = 3600, kDay = 86400;

template <typename T>
std::vector<T> newest(const std::deque<T>& items, std::size_t n) {
    return {items.end() - static_cast<std::ptrdiff_t>(std::min(n, items.size())), items.end()};
}

std::string stats_json(const LatencyStats& s) {
    return JsonObject()
        .add("last", s.last).add("avg", s.avg).add("min", s.min).add("max", s.max)
        .add("jitter", s.jitter).add("loss", s.loss)
        .str();
}

std::string session_json(const GameSession& s, const LatencySummary& summary) {
    return JsonObject()
        .add("name", s.name).add("kind", game_kind(s.name).value_or("game"))
        .add("start", s.start).add("end", s.end).add("blocks", s.blocks)
        .raw("summary", to_json(summary))
        .str();
}

const char* interface_state(int up) { return up == 1 ? "up" : up == 0 ? "down" : "missing"; }

}  // namespace

std::string status_reply(const Status& status, const Recorder& recorder, std::time_t now) {
    const EventLog& events = recorder.events();
    const auto graph = newest(recorder.recent_pings(), kGraphPings);
    return JsonObject()
        .add("ok", true)
        .add("version", status.version)
        .add("guard", status.config.guard)
        .add("awdl", interface_state(status.interface_up))
        .add("blocks", events.total())
        .add("last_block", events.last())
        .add("uptime", now - status.started)
        .add("target", status.config.target)
        .add("error", status.error)
        .add("command_error", status.command_error)
        .add("blocks_today", events.count_since(local_midnight(now)))
        .raw("games", json_array(recorder.sessions().active(), [](const GameSession& s) { return "\"" + json_escape(s.name) + "\""; }))
        .raw("stats", stats_json(compute_stats(recorder.recent_pings(), kStatsPings)))
        .raw("samples", json_array(graph, [](double ms) { return json_number(ms); }))
        .raw("summary", to_json(summarize(graph)))
        .str();
}

std::string history_reply(const MinuteHistory& history, std::time_t now) {
    const auto minute_json = [](const MinuteHistory::Bucket& b) {
        return "{\"t\":" + std::to_string(b.start) + "," + to_json(b.summary).substr(1);  // t among the summary's fields
    };
    return JsonObject()
        .add("ok", true)
        .raw("minutes", json_array(history.buckets(), minute_json))
        .raw("last_hour", to_json(history.summary_since(now - kHour + 60)))  // + 60: the current minute is one of them
        .raw("last_day", to_json(history.summary_since(now - kDay + 60)))
        .str();
}

std::string events_reply(const EventLog& events, std::time_t now) {
    const auto event_json = [](const BlockEvent& e) { return JsonObject().add("t", e.t).add("reason", e.reason).str(); };
    return JsonObject()
        .add("ok", true)
        .add("total", events.total())
        .add("today", events.count_since(local_midnight(now)))
        .raw("events", json_array(newest(events.events(), kReportedEvents), event_json))
        .str();
}

std::string games_reply(const SessionTracker& sessions) {
    return JsonObject()
        .add("ok", true)
        .raw("active", json_array(sessions.active(), [](const GameSession& s) { return session_json(s, summarize(s.samples)); }))
        .raw("sessions", json_array(sessions.finished(), [](const GameSession& s) { return session_json(s, s.summary); }))
        .str();
}

}  // namespace awdl
