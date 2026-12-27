import Foundation
import Combine

/// Holds the saved data and connects the ring to the screens.
final class AppModel: ObservableObject {
    @Published private(set) var database = Database()
    @Published private(set) var sessions: [SleepSession] = []
    @Published var problem: String?
    @Published var stepGoal = 10_000 { didSet { UserDefaults.standard.set(stepGoal, forKey: "stepGoal") } }
    @Published var sleepGoal = 8 { didSet { UserDefaults.standard.set(sleepGoal, forKey: "sleepGoal") } }
    let ring = RingManager()
    private var watcher: AnyCancellable?
    private let file: URL
    private var canSave = true

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("nawmi.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { database = try JSONDecoder().decode(Database.self, from: Data(contentsOf: file)) }
            catch {
                // Never overwrite a file that could not be read.
                canSave = false
                problem = "ما قدرت أقرأ البيانات المحفوظة، فما راح أحفظ فوقها. اقفل التطبيق وافتحه من جديد."
            }
        }
        ring.ringName = UserDefaults.standard.string(forKey: "ringName") ?? "R99 98DE"
        // Screens watch this object, so pass the ring's changes on.
        watcher = ring.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        ring.onRecords = { [weak self] request, bytes in self?.add(request, bytes) }
        ring.onEvent = { [weak self] event in self?.add(event) }
        ring.onWorkout = { [weak self] workout in
            guard workout.end.timeIntervalSince(workout.start) >= 30 else { return }
            self?.change { $0.workouts.append(workout) }
        }
        stepGoal = UserDefaults.standard.object(forKey: "stepGoal") as? Int ?? 10_000
        sleepGoal = UserDefaults.standard.object(forKey: "sleepGoal") as? Int ?? 8
        refresh()
    }

    private func add(_ request: RingRequest, _ bytes: [UInt8]) {
        let zone = TimeZone.current
        change { db in
            switch request {
            case .heart: db.merge(heart: RecordDecoder.heart(bytes, timeZone: zone))
            case .steps: db.merge(steps: RecordDecoder.steps(bytes, timeZone: zone))
            case .vitals: db.merge(vitals: RecordDecoder.vitals(bytes, timeZone: zone))
            case .body: db.merge(vitals: RecordDecoder.body(bytes, timeZone: zone))
            case .sleep: db.merge(ringSleep: RecordDecoder.sleep(bytes, timeZone: zone))
            }
            db.lastSync = Date()
        }
    }

    private func add(_ event: LiveEvent) {
        let now = Date()
        change { db in
            switch event {
            case .heart(let v): db.merge(heart: [HeartSample(time: now, bpm: v)])
            case .oxygen(let v): db.merge(vitals: [VitalSample(time: now, spo2: v)])
            case .pressure(let s, let d): db.merge(vitals: [VitalSample(time: now, systolic: s, diastolic: d)])
            case .hrv(let v): db.merge(vitals: [VitalSample(time: now, hrv: v)])
            case .stress(let v): db.merge(vitals: [VitalSample(time: now, stress: v)])
            case .battery(let v): db.battery = v
            case .today(let steps, let meters, let kcal):
                db.merge(activity: DayActivity(day: Calendar.gregorian.startOfDay(for: now), steps: steps, meters: meters, kcal: kcal))
            default: break
            }
        }
    }

    func remove(_ workout: Workout) { change { $0.workouts.removeAll { $0.id == workout.id } } }

    private func change(_ edit: (inout Database) -> Void) {
        edit(&database)
        save()
        refresh()
    }

    private func save() {
        guard canSave else { return }
        do { try JSONEncoder().encode(database).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        catch { problem = "ما قدرت أحفظ البيانات: \(error.localizedDescription)" }
    }

    func refresh() { sessions = database.sessions(now: Date()) }

    // MARK: Edits made by hand

    func replace(_ old: SleepSession?, start: Date, end: Date) {
        change { db in
            if let old = old { db.manualSleep.removeAll { $0.id == old.id } }
            db.manualSleep.removeAll { $0.overlaps(start, end) }
            db.hidden.removeAll { $0.start < end && start < $0.end }
            db.manualSleep.append(SleepSession(start: start, end: end, source: .manual))
        }
    }

    func remove(_ session: SleepSession) {
        change { db in
            if session.source == .manual { db.manualSleep.removeAll { $0.id == session.id } }
            else { db.hidden.append(HiddenPeriod(start: session.start, end: session.end)) }
        }
    }

    func setRingName(_ name: String) {
        ring.ringName = name
        UserDefaults.standard.set(name, forKey: "ringName")
    }

    // MARK: Backup

    func backupFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nawmi-backup.json")
        do { try JSONEncoder().encode(database).write(to: url, options: .atomic); return url }
        catch { problem = "ما قدرت أجهّز النسخة الاحتياطية."; return nil }
    }

    /// Adds the backup to what is already here; nothing is dropped.
    func restore(from url: URL) {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let old = try? JSONDecoder().decode(Database.self, from: data) else {
            problem = "هذا الملف مو نسخة احتياطية صحيحة."
            return
        }
        change { db in
            db.merge(heart: old.heart); db.merge(steps: old.steps); db.merge(vitals: old.vitals); db.merge(ringSleep: old.ringSleep)
            old.activity.forEach { db.merge(activity: $0) }
            for w in old.workouts where !db.workouts.contains(where: { $0.id == w.id }) { db.workouts.append(w) }
            for s in old.manualSleep where !db.manualSleep.contains(where: { $0.overlaps(s.start, s.end) }) { db.manualSleep.append(s) }
            for h in old.hidden where !db.hidden.contains(h) { db.hidden.append(h) }
        }
    }

    // MARK: Values for the screens

    /// The larger of the ring's running count and the half-hour records, because either can be incomplete.
    func activity(on day: Date) -> DayActivity {
        let cal = Calendar.gregorian
        let start = cal.startOfDay(for: day)
        let parts = database.steps.filter { cal.isDate($0.start, inSameDayAs: start) }
        let sum = DayActivity(day: start, steps: parts.reduce(0) { $0 + $1.steps },
                              meters: parts.reduce(0) { $0 + $1.meters }, kcal: parts.reduce(0) { $0 + $1.kcal })
        if let count = database.activity.first(where: { cal.isDate($0.day, inSameDayAs: start) }), count.steps >= sum.steps { return count }
        return sum
    }

    struct Point: Identifiable {
        let time: Date
        let value: Double
        /// The lower number of a blood pressure reading.
        var second: Double?
        var id: Date { time }
    }

    func points(_ metric: Metric, from: Date, to: Date) -> [Point] {
        func vital(_ value: (VitalSample) -> Int) -> [Point] {
            database.vitals.filter { $0.time >= from && $0.time < to && value($0) > 0 }.map { Point(time: $0.time, value: Double(value($0))) }
        }
        switch metric {
        case .heart: return database.heart.filter { $0.time >= from && $0.time < to }.map { Point(time: $0.time, value: Double($0.bpm)) }
        case .oxygen: return vital { $0.spo2 }
        case .hrv: return vital { $0.hrv }
        case .stress: return vital { $0.stress }
        case .pressure:
            return database.vitals.filter { $0.time >= from && $0.time < to && $0.systolic > 0 && $0.diastolic > 0 }
                .map { Point(time: $0.time, value: Double($0.systolic), second: Double($0.diastolic)) }
        case .steps:
            return database.steps.filter { $0.start >= from && $0.start < to }.map { Point(time: $0.start, value: Double($0.steps)) }
        }
    }

    func latest(_ metric: Metric) -> Point? { points(metric, from: .distantPast, to: .distantFuture).last }


    /// Sleep belongs to the day it ended on.
    func sessions(endingOn day: Date) -> [SleepSession] {
        sessions.filter { Calendar.gregorian.isDate($0.end, inSameDayAs: day) }
    }

    func asleepHours(on day: Date, source: SleepSource? = nil) -> Double {
        Double(sessions(endingOn: day).filter { source == nil || $0.source == source }.reduce(0) { $0 + $1.asleepSeconds }) / 3600
    }
}

extension Calendar {
    static var gregorian: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = .app
        c.firstWeekday = 1
        return c
    }
}

extension Locale {
    /// Arabic text with the Gregorian calendar and the digits the ring's own app uses.
    static let app = Locale(identifier: "ar_SA@calendar=gregorian;numbers=latn")
}

enum Text24 {
    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = .app
        f.calendar = .gregorian
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    static func time(_ d: Date) -> String { formatter("jmm").string(from: d) }
    static func day(_ d: Date) -> String { formatter("EEEEdMMMM").string(from: d) }
    static func both(_ d: Date) -> String { formatter("dMMMjmm").string(from: d) }
    static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60
        if h == 0 { return "\(m) د" }
        return m == 0 ? "\(h) س" : "\(h) س \(m) د"
    }
}
