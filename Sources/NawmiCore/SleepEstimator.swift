import Foundation

/// Guesses when the wearer slept from heart rate and steps, at any hour of the day.
///
/// A reading counts as "asleep" when the ring counted almost no steps around it AND the heart rate
/// is in the lower part of the wearer's own range. This finds when someone slept, never which stage
/// they were in, and it can mistake lying still while awake for sleep.
public enum SleepEstimator {
    static let quietSteps = 20.0
    static let historyDays = 14.0

    public static func estimate(heart: [HeartSample], steps: [StepBucket], ringSleep: [SleepSession], now: Date) -> [SleepSession] {
        let oldest = now.addingTimeInterval(-90 * 86_400)
        let hr = heart.filter { $0.time <= now && $0.time >= oldest }.sorted { $0.time < $1.time }
        guard hr.count >= 3 else { return [] }
        let walks = steps.sorted { $0.start < $1.start }
        var limits: [Int: Double?] = [:]   // one limit per calendar day is enough, and much faster

        // Heart rate smoothed over three neighbours, so one odd reading does not split a night.
        let smooth: [Double] = hr.indices.map { i in
            let near = [i - 1, i, i + 1].filter { hr.indices.contains($0) && abs(hr[$0].time.timeIntervalSince(hr[i].time)) <= 5400 }
            return median(near.map { Double(hr[$0].bpm) })
        }

        var runs: [(first: Int, last: Int)] = []
        var preliminary = Set<Int>()
        for i in hr.indices {
            let day = Int(hr[i].time.timeIntervalSince1970 / 86_400)
            let limit: Double?
            if let known = limits[day] { limit = known } else {
                limit = heartLimit(at: hr[i].time, in: hr)
                limits.updateValue(limit, forKey: day)
            }
            if limit == nil { preliminary.insert(i) }
            let half = interval(around: i, in: hr) / 2
            let isQuiet = stepCount(walks, hr[i].time.addingTimeInterval(-half), hr[i].time.addingTimeInterval(half)) < quietSteps
            guard isQuiet, smooth[i] <= (limit ?? 85) else { continue }
            if let last = runs.last {
                let gap = hr[i].time.timeIntervalSince(hr[last.last].time)
                let step = interval(around: i, in: hr)
                let skipped = i - last.last - 1
                // Neighbours join; one short interruption is allowed as long as nobody walked about.
                let walked = stepCount(walks, hr[last.last].time, hr[i].time) >= 100
                if gap <= 7500, !walked, skipped == 0 || (skipped == 1 && step <= 2100) || gap <= 2700 {
                    runs[runs.count - 1].last = i
                    continue
                }
            }
            runs.append((i, i))
        }

        var out: [SleepSession] = []
        for run in runs where run.last > run.first {
            let step = median((run.first..<run.last).map { hr[$0 + 1].time.timeIntervalSince(hr[$0].time) })
            var start = hr[run.first].time
            var end = hr[run.last].time
            if run.first > 0, start.timeIntervalSince(hr[run.first - 1].time) <= 7500 {
                let before = hr[run.first - 1].time
                start = before.addingTimeInterval(start.timeIntervalSince(before) / 2)
                if let walk = walks.last(where: { $0.steps >= 20 && $0.end > start && $0.end <= hr[run.first].time }) { start = walk.end }
            }
            if run.last + 1 < hr.count, hr[run.last + 1].time.timeIntervalSince(end) <= 7500 {
                let after = hr[run.last + 1].time
                end = end.addingTimeInterval(after.timeIntervalSince(end) / 2)
                if let walk = walks.first(where: { $0.steps >= 20 && $0.start >= hr[run.last].time && $0.start < end }) { end = walk.start }
            }
            let early = preliminary.contains(run.first)
            let minimum = early ? 3 * 3600.0 : max(3600, step * 1.5)
            guard end.timeIntervalSince(start) >= minimum else { continue }
            let session = SleepSession(start: start, end: end, source: .estimated,
                                       uncertaintyMinutes: max(10, Int(step / 120)), isPreliminary: early)
            out += subtract(ringSleep, from: session)
        }
        return out
    }

    /// Highest heart rate that still looks like sleep for this wearer, or nil without enough history.
    static func heartLimit(at time: Date, in hr: [HeartSample]) -> Double? {
        let window = hr.filter { abs($0.time.timeIntervalSince(time)) <= historyDays * 86_400 }
        guard window.count >= 18, let a = window.first, let b = window.last,
              b.time.timeIntervalSince(a.time) >= 18 * 3600 else { return nil }
        let sorted = window.map { Double($0.bpm) }.sorted()
        let low = percentile(sorted, 0.10), high = percentile(sorted, 0.80)
        guard high - low >= 8 else { return nil }
        return low + 0.55 * (high - low)
    }

    static func interval(around i: Int, in hr: [HeartSample]) -> TimeInterval {
        var gaps: [Double] = []
        if i > 0 { gaps.append(hr[i].time.timeIntervalSince(hr[i - 1].time)) }
        if i + 1 < hr.count { gaps.append(hr[i + 1].time.timeIntervalSince(hr[i].time)) }
        return min(3600, max(600, gaps.min() ?? 3600))
    }

    static func stepCount(_ steps: [StepBucket], _ a: Date, _ b: Date) -> Double {
        // `steps` is sorted by start: jump to the first period that could matter.
        var low = 0, high = steps.count
        let from = a.addingTimeInterval(-7200)
        while low < high { let mid = (low + high) / 2; if steps[mid].start < from { low = mid + 1 } else { high = mid } }
        var sum = 0.0
        while low < steps.count, steps[low].start < b {
            let s = steps[low]; low += 1
            let shared = min(b, s.end).timeIntervalSince(max(a, s.start))
            if shared > 0 { sum += Double(s.steps) * shared / s.end.timeIntervalSince(s.start) }
        }
        return sum
    }

    /// Keeps only what the ring did not already record itself.
    static func subtract(_ ring: [SleepSession], from session: SleepSession) -> [SleepSession] {
        var parts = [(session.start, session.end)]
        for r in ring {
            parts = parts.flatMap { a, b -> [(Date, Date)] in
                guard r.start < b, a < r.end else { return [(a, b)] }
                return [(a, r.start), (r.end, b)].filter { $0.1 > $0.0 }
            }
        }
        return parts.filter { $0.1.timeIntervalSince($0.0) >= 2400 }.map {
            var s = session; s.start = $0.0; s.end = $0.1; return s
        }
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        sorted[Int((Double(sorted.count - 1) * p).rounded())]
    }
}
