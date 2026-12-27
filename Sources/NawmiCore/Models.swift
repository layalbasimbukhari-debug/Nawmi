import Foundation

public struct HeartSample: Codable, Hashable {
    public var time: Date
    public var bpm: Int
    public init(time: Date, bpm: Int) { self.time = time; self.bpm = bpm }
}

/// Steps counted by the ring in one period, normally half an hour. Periods without steps are not stored.
public struct StepBucket: Codable, Hashable {
    public var start: Date
    public var end: Date
    public var steps: Int
    public var meters: Int
    public var kcal: Int
    public init(start: Date, end: Date, steps: Int, meters: Int = 0, kcal: Int = 0) {
        self.start = start; self.end = end; self.steps = steps; self.meters = meters; self.kcal = kcal
    }
}

/// Zero means "the ring did not send this value".
public struct VitalSample: Codable, Hashable {
    public var time: Date
    public var spo2: Int
    public var systolic: Int
    public var diastolic: Int
    public var hrv: Int
    public var stress: Int
    public init(time: Date, spo2: Int = 0, systolic: Int = 0, diastolic: Int = 0, hrv: Int = 0, stress: Int = 0) {
        self.time = time; self.spo2 = spo2; self.systolic = systolic; self.diastolic = diastolic
        self.hrv = hrv; self.stress = stress
    }
    /// Two kinds of record can carry the same moment: keep every value that either of them has.
    func filled(with o: VitalSample) -> VitalSample {
        VitalSample(time: time, spo2: o.spo2 > 0 ? o.spo2 : spo2, systolic: o.systolic > 0 ? o.systolic : systolic,
                    diastolic: o.diastolic > 0 ? o.diastolic : diastolic, hrv: o.hrv > 0 ? o.hrv : hrv,
                    stress: o.stress > 0 ? o.stress : stress)
    }
}

public enum SleepStage: Int, Codable, CaseIterable {
    case deep = 1, light = 2, rem = 3, awake = 4, nap = 5
}

public struct StageSpan: Codable, Hashable {
    public var stage: SleepStage
    public var start: Date
    public var seconds: Int
    public var end: Date { start.addingTimeInterval(TimeInterval(seconds)) }
    public init(stage: SleepStage, start: Date, seconds: Int) { self.stage = stage; self.start = start; self.seconds = seconds }
}

public enum SleepSource: String, Codable { case ring, estimated, manual }

public struct SleepSession: Codable, Hashable, Identifiable {
    public var start: Date
    public var end: Date
    public var source: SleepSource
    public var stages: [StageSpan]
    /// How far off the start or end may be, in minutes. Zero for ring and manual sessions.
    public var uncertaintyMinutes: Int
    /// True while there is too little history to compare the heart rate with the wearer's normal range.
    public var isPreliminary: Bool

    public var id: String { "\(source.rawValue)-\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))" }
    public init(start: Date, end: Date, source: SleepSource, stages: [StageSpan] = [],
                uncertaintyMinutes: Int = 0, isPreliminary: Bool = false) {
        self.start = start; self.end = end; self.source = source; self.stages = stages
        self.uncertaintyMinutes = uncertaintyMinutes; self.isPreliminary = isPreliminary
    }

    public func seconds(in stage: SleepStage) -> Int { stages.filter { $0.stage == stage }.reduce(0) { $0 + $1.seconds } }

    /// Time asleep: the stages without the awake ones when the ring sent stages, otherwise start to end.
    public var asleepSeconds: Int {
        let staged = stages.filter { $0.stage != .awake }.reduce(0) { $0 + $1.seconds }
        return staged > 0 ? staged : max(0, Int(end.timeIntervalSince(start)))
    }

    public func overlaps(_ a: Date, _ b: Date) -> Bool { start < b && a < end }
}

/// The ring's own running count for one day.
public struct DayActivity: Codable, Hashable {
    public var day: Date
    public var steps: Int
    public var meters: Int
    public var kcal: Int
    public init(day: Date, steps: Int, meters: Int, kcal: Int) { self.day = day; self.steps = steps; self.meters = meters; self.kcal = kcal }
}

public struct Workout: Codable, Hashable, Identifiable {
    public var id: UUID
    public var kind: WorkoutKind
    public var start: Date
    public var end: Date
    public var heart: [HeartSample]
    public init(kind: WorkoutKind, start: Date, end: Date, heart: [HeartSample]) {
        id = UUID(); self.kind = kind; self.start = start; self.end = end; self.heart = heart
    }
    public var average: Int { heart.isEmpty ? 0 : heart.reduce(0) { $0 + $1.bpm } / heart.count }
    public var highest: Int { heart.map(\.bpm).max() ?? 0 }
}

public struct HiddenPeriod: Codable, Hashable {
    public var start: Date
    public var end: Date
    public init(start: Date, end: Date) { self.start = start; self.end = end }
}

/// Everything the app keeps. It is saved as one JSON file on the phone and nowhere else.
public struct Database: Codable {
    public var heart: [HeartSample] = []
    public var steps: [StepBucket] = []
    public var vitals: [VitalSample] = []
    public var ringSleep: [SleepSession] = []
    public var manualSleep: [SleepSession] = []
    public var hidden: [HiddenPeriod] = []
    public var activity: [DayActivity] = []
    public var workouts: [Workout] = []
    public var battery: Int?
    public var lastSync: Date?
    public init() {}

    public mutating func merge(heart new: [HeartSample]) {
        var byTime = Dictionary(heart.map { ($0.time, $0) }, uniquingKeysWith: { _, b in b })
        for s in new where (30...230).contains(s.bpm) { byTime[s.time] = s }
        heart = byTime.values.sorted { $0.time < $1.time }
    }

    public mutating func merge(steps new: [StepBucket]) {
        var byStart = Dictionary(steps.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
        for s in new where s.end > s.start {
            if let old = byStart[s.start], old.steps > s.steps { continue }
            byStart[s.start] = s
        }
        steps = byStart.values.sorted { $0.start < $1.start }
    }

    public mutating func merge(vitals new: [VitalSample]) {
        var byTime = Dictionary(vitals.map { ($0.time, $0) }, uniquingKeysWith: { _, b in b })
        for v in new { byTime[v.time] = byTime[v.time]?.filled(with: v) ?? v }
        vitals = byTime.values.sorted { $0.time < $1.time }
    }

    /// The count only grows during a day, so the largest one is the latest.
    public mutating func merge(activity new: DayActivity) {
        if let i = activity.firstIndex(where: { $0.day == new.day }) {
            if new.steps >= activity[i].steps { activity[i] = new }
        } else { activity.append(new); activity.sort { $0.day < $1.day } }
    }

    /// The ring may send the same night again, or a longer version of it: keep the longest.
    public mutating func merge(ringSleep new: [SleepSession]) {
        for s in new where s.end > s.start {
            let clashes = ringSleep.filter { $0.overlaps(s.start, s.end) }
            let longest = clashes.map { $0.end.timeIntervalSince($0.start) }.max() ?? 0
            guard s.end.timeIntervalSince(s.start) >= longest else { continue }
            ringSleep.removeAll { $0.overlaps(s.start, s.end) }
            ringSleep.append(s)
        }
        ringSleep.sort { $0.start < $1.start }
    }

    /// Manual entries win, then the ring's own sessions, then estimates for what is left.
    public func sessions(now: Date) -> [SleepSession] {
        func allowed(_ s: SleepSession) -> Bool {
            !manualSleep.contains { $0.overlaps(s.start, s.end) } && !hidden.contains { s.overlaps($0.start, $0.end) }
        }
        let estimates = SleepEstimator.estimate(heart: heart, steps: steps, ringSleep: ringSleep, now: now)
        return (manualSleep + ringSleep.filter(allowed) + estimates.filter(allowed)).sorted { $0.start < $1.start }
    }
}
