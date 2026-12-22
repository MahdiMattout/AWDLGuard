import Foundation

// The charts' data: scales, time labels, gaps, lost pings, and what pointing at them says.
func registerChartTests(_ t: Tests) {
    t.add("chart_scale_uses_round_steps_above_the_peak") {
        let scale = { (peak: Double, steps: Int) in ChartScale(peak: peak, maxSteps: steps).lines }
        t.expect(scale(0, 4), [0, 10, 20, 30, 40])
        t.expect(scale(14, 4), [0, 10, 20, 30, 40])
        t.expect(scale(47, 4), [0, 20, 40, 60])
        t.expect(scale(58, 4), [0, 20, 40, 60, 80])
        t.expect(scale(58, 3), [0, 25, 50, 75])
        t.expect(scale(200, 4), [0, 100, 200, 300])
        t.expect(scale(999, 4), [0, 500, 1000, 1500])
        for peak in stride(from: 1.0, through: 1000, by: 7) {
            let s = ChartScale(peak: peak, maxSteps: 4)
            t.check(s.top > peak && s.lines.count <= 5 && s.lines.last == s.top, "scale for \(peak): \(s.lines)")
        }
        t.expect(scale(.nan, 4), [0, 10, 20, 30, 40])
    }

    t.add("chart_times_fall_on_round_clock_times") {
        let utc = TimeZone(secondsFromGMT: 0)!, india = TimeZone(secondsFromGMT: 19800)!
        // 10:07 to 11:07, every quarter of an hour.
        t.expect(ChartTime.ticks(from: 36420, to: 40020, every: 900, zone: utc), [36900, 37800, 38700, 39600])
        // Midnight and every 4 hours, in local time (UTC+5:30).
        t.expect(ChartTime.ticks(from: 0, to: 43200, every: 14400, zone: india), [9000, 23400, 37800])
        // Both ends count when they are round.
        t.expect(ChartTime.ticks(from: 0, to: 1800, every: 900, zone: utc), [0, 900, 1800])
    }

    t.add("live_chart_breaks_at_lost_pings") {
        let c = LiveChart(samples: [10, 12, -1, 20, -1, -1, 30, 40])
        t.expect(c.points.map(\.x), [-7, -6, -4, -1, 0])  // seconds ago, newest at 0
        t.expect(c.points.map(\.ms), [10, 12, 20, 30, 40])
        t.expect(c.points.map(\.run), [0, 0, 1, 3, 3])
        t.expect(c.points.filter(\.alone).map(\.ms), [20])  // between two lost pings: a line can't show it
        t.expect(c.lost, [-5, -3, -2])
        t.expect(c.average, 22.4)
    }

    t.add("live_chart_with_nothing_but_lost_pings") {
        let c = LiveChart(samples: [-1, -1, -1])
        t.expect(c.points.count, 0)
        t.expect(c.lost, [-2, -1, 0])
        t.check(c.average == nil, "no average without an answer")
        t.expect(c.scale.top, 40)
        t.check(!c.isWaiting, "lost pings are data")
        t.check(LiveChart(samples: []).isWaiting && LiveChart(samples: [5]).isWaiting, "one ping is no line yet")
    }

    t.add("live_chart_says_what_is_under_the_pointer") {
        let c = LiveChart(samples: [10, -1, 47.4])
        t.expect(c.readout(at: 0.2), "Now: 47 ms")
        t.expect(c.readout(at: -1.4), "1s ago: lost")
        t.expect(c.readout(at: -2), "2s ago: 10 ms")
        t.check(c.readout(at: -40) == nil, "nothing before the first ping")
    }

    func minute(_ t: Double, avg: Double = 12, p95: Double = 15, max: Double = 20, lost: Int = 0, spikes: Int = 0) -> MinuteBucket {
        let json: [String: Any] = ["t": t, "n": 60, "lost": lost, "avg": avg, "p50": avg, "p95": p95, "max": max,
                                   "jitter": 1, "loss": Double(lost) / 0.6, "spikes": spikes]
        return Reply.decode(MinuteBucket.self, from: try! JSONSerialization.data(withJSONObject: json))!
    }

    t.add("history_chart_breaks_where_minutes_are_missing") {
        // Asleep from minute 3 to 9; minute 11 lost every ping.
        let times = [0.0, 1, 2, 9, 10, 11, 12].map { $0 * 60 }
        let c = HistoryChart(minutes: times.map { $0 == 660 ? minute($0, avg: -1, p95: -1, max: -1, lost: 60) : minute($0) },
                             span: 3600, end: 1000)
        t.expect(c.points.map(\.x), [30, 90, 150, 570, 630, 750])  // drawn mid-minute
        t.expect(Set(c.points.prefix(3).map(\.run)).count, 1)
        t.expect(Set(c.points.map(\.run)).count, 3)
        t.expect(c.points.filter(\.alone).map(\.x), [750])
        t.expect(c.lossy, [690])
        t.check(!c.isEmpty, "has data")
    }

    t.add("history_chart_only_shows_its_range") {
        let c = HistoryChart(minutes: [minute(0), minute(3000), minute(6540), minute(6600), minute(6660)], span: 3600, end: 6600)
        t.expect(c.points.map(\.x), [3030, 6570, 6630])
        t.check(HistoryChart(minutes: [minute(0)], span: 3600, end: 7200).isEmpty, "nothing in range")
        t.check(HistoryChart(minutes: [], span: 3600, end: 7200).isEmpty, "no minutes at all")
        t.check(!HistoryChart(minutes: [minute(60, avg: -1, p95: -1, max: -1, lost: 60)], span: 3600, end: 3600).isEmpty,
                "a minute of lost pings is data")
    }

    t.add("history_chart_puts_spikes_at_their_height") {
        let c = HistoryChart(minutes: [minute(0), minute(60, max: 58, spikes: 2)], span: 3600, end: 3600)
        t.expect(c.spikes.map(\.t), [90])
        t.expect(c.spikes.map(\.ms), [58])
        t.expect(c.scale.top, 80)
        // One huge spike must not flatten everything else: it sits at the top edge.
        let huge = HistoryChart(minutes: [minute(0), minute(60, max: 900, spikes: 1)], span: 3600, end: 3600)
        t.expect(huge.scale.top, 150)
        t.expect(huge.spikes.map(\.ms), [150])
    }

    t.add("history_chart_says_what_is_under_the_pointer") {
        let c = HistoryChart(minutes: [minute(0), minute(60, max: 58, spikes: 2), minute(120, lost: 1),
                                       minute(180, avg: -1, p95: -1, max: -1, lost: 60)], span: 3600, end: 3600)
        let clock = { (s: Double) in Fmt.time(s) }
        t.expect(c.readout(at: 20), "\(clock(0)): 12 ms, slowest 5% over 15 ms")
        t.expect(c.readout(at: 90), "\(clock(60)): 12 ms, slowest 5% over 15 ms, 2 spikes up to 58 ms")
        t.expect(c.readout(at: 121), "\(clock(120)): 12 ms, slowest 5% over 15 ms, 1 lost ping")
        t.expect(c.readout(at: 239), "\(clock(180)): all pings lost")
        t.check(c.readout(at: 900) == nil, "no data there")
    }
}
