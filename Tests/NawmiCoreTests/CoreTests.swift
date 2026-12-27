import XCTest
@testable import NawmiCore

final class CoreTests: XCTestCase {
    let riyadh = TimeZone(identifier: "Asia/Riyadh")!
    func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = riyadh
        return c.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }
    func bytes(_ hex: String) -> [UInt8] {
        let h = Array(hex.filter { !$0.isWhitespace })
        return stride(from: 0, to: h.count, by: 2).map { UInt8(String(h[$0...($0 + 1)]), radix: 16)! }
    }
    func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 0xFF) } }
    func ringSeconds(_ d: Date) -> Int { Int(d.timeIntervalSince1970) - 946_684_800 + 3 * 3600 }

    // Made-up readings in the ring's real message format, so that no health data is published with the code.
    let rates: [UInt8] = [61, 74, 77, 57, 70, 71, 65, 73]
    var heartBlock: [UInt8] {
        rates.enumerated().flatMap { i, bpm in le(ringSeconds(at(26, 7 + i)), 4) + [0, bpm] as [UInt8] }
    }
    var heartHeader: [UInt8] { RingFrame.build(group: 5, command: 0x06, payload: [8, 0, 1, 0, 0, 0, 48, 0, 0, 0]) }
    var heartData: [UInt8] { RingFrame.build(group: 5, command: 0x15, payload: heartBlock) }
    var heartEnd: [UInt8] {
        RingFrame.build(group: 5, command: 0x80, payload: [1, 0, 48, 0] + le(Int(RingFrame.checksum(heartBlock)), 2))
    }

    func testRequestsMatchTheOnesTheRingAnswered() {
        XCTAssertEqual(RingRequest.sleep.message, bytes("05040600E34E"))
        XCTAssertEqual(RingRequest.heart.message, bytes("050606008320"))
        XCTAssertEqual(RingFrame(bytes("0504 0800 0000 D441"))?.payload, [0, 0])
        XCTAssertNil(RingFrame(bytes("0504 0800 0000 D442")))
        XCTAssertNil(RingRequest.setInterval(minutes: 1))
        XCTAssertEqual(RingRequest.setInterval(minutes: 10)?.prefix(6), [0x01, 0x0C, 8, 0, 1, 10])
    }

    func testNoRequestCanDeleteAnything() {
        for r in RingRequest.allCases {
            XCTAssertEqual(r.message[0], 0x05)
            XCTAssertFalse((0x40...0x7F).contains(r.message[1]))
        }
    }

    func testHeartTransfer() {
        for size in [7, 20, 182] {
            let reader = HistoryReader([.sleep, .heart])
            XCTAssertEqual(reader.next(), [.send(RingRequest.sleep.message)])
            XCTAssertEqual(reader.receive(RingFrame(bytes("0504 0800 0000 D441"))!), [.send(RingRequest.heart.message)])
            var join = FrameAssembler(), out: [HistoryReader.Output] = []
            for message in [heartHeader, heartData, heartEnd] {
                for i in stride(from: 0, to: message.count, by: size) {
                    for f in join.add(Array(message[i..<min(i + size, message.count)])) { out += reader.receive(f) }
                }
            }
            guard out.count == 3, case .records(.heart, let data) = out[1] else { return XCTFail("\(out)") }
            XCTAssertEqual(out[0], .send(bytes("0580 0700 00F3 6A")))
            XCTAssertEqual(out[2], .finished(failed: []))
            let hr = RecordDecoder.heart(data, timeZone: riyadh)
            XCTAssertEqual(hr.map(\.bpm), rates.map(Int.init))
            XCTAssertEqual(hr[0].time, at(26, 7))
        }
    }

    func testBadBlockIsRetriedOnceThenSkipped() {
        let reader = HistoryReader([.heart]); _ = reader.next()
        let end = RingFrame(heartEnd)!
        XCTAssertEqual(reader.receive(end).last, .send(RingRequest.heart.message))
        XCTAssertEqual(reader.receive(end).last, .finished(failed: [.heart]))
        let quiet = HistoryReader([.steps]); _ = quiet.next()
        XCTAssertEqual(quiet.timeout(), [.finished(failed: [.steps])])
    }

    func sleepRecord(_ start: Date, _ stages: [(UInt8, Int)]) -> [UInt8] {
        var t = ringSeconds(start), body: [UInt8] = []
        for (k, s) in stages { body.append(k); body += le(t, 4); body += le(s, 3); t += s }
        var out: [UInt8] = [0xAF, 0xFA]
        out += le(20 + body.count, 2); out += le(ringSeconds(start), 4); out += le(t, 4)
        out += [0xFF, 0xFF, 0, 0, 0, 0, 0, 0] as [UInt8]
        return out + body
    }

    func testSleepRecordsAtAnyHour() {
        let data = sleepRecord(at(26, 5), [(0xF2, 3600), (0xF1, 1800), (0xF3, 1200), (0xF4, 300)]) + sleepRecord(at(26, 13), [(0xF5, 2700)])
        let s = RecordDecoder.sleep(data, timeZone: riyadh)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].start, at(26, 5)); XCTAssertEqual(s[0].asleepSeconds, 6600)
        XCTAssertEqual(s[1].start, at(26, 13)); XCTAssertEqual(s[1].stages.first?.stage, .nap)
        XCTAssertEqual(RecordDecoder.sleep(Array(data.dropLast(3)), timeZone: riyadh).count, 1)
    }

    /// Made-up hourly values for a day with sleep from 04:54 to 14:00.
    var chart: [HeartSample] {
        [(4, 96), (5, 74), (6, 75), (7, 72), (8, 64), (9, 66), (10, 63), (11, 71), (12, 69), (13, 74), (14, 68), (15, 85),
         (16, 83), (17, 79), (19, 80), (20, 87), (21, 85), (22, 93), (23, 83)].map { HeartSample(time: at(25, $0.0), bpm: $0.1) }
    }

    func testSleepPastTheRingsNightWindow() {
        let steps = [StepBucket(start: at(25, 14, 30), end: at(25, 15), steps: 200), StepBucket(start: at(25, 4), end: at(25, 4, 30), steps: 90)]
        let alone = SleepEstimator.estimate(heart: chart, steps: steps, ringSleep: [], now: at(25, 23, 30))
        XCTAssertEqual(alone.count, 1)
        XCTAssertLessThanOrEqual(abs(alone[0].start.timeIntervalSince(at(25, 4, 54))), 3600)
        XCTAssertLessThanOrEqual(abs(alone[0].end.timeIntervalSince(at(25, 14))), 3600)
        // The ring recorded 04:54 to 08:38, so only the missing part is estimated.
        let ring = SleepSession(start: at(25, 4, 54), end: at(25, 8, 38), source: .ring)
        let rest = SleepEstimator.estimate(heart: chart, steps: steps, ringSleep: [ring], now: at(25, 23, 30))
        XCTAssertEqual(rest.count, 1)
        XCTAssertEqual(rest[0].start, at(25, 8, 38))
    }

    func testFirstDayIsMarkedPreliminary() {
        let day = zip(7...14, rates.map(Int.init)).map { HeartSample(time: at(26, $0), bpm: $1) }
        let s = SleepEstimator.estimate(heart: day, steps: [], ringSleep: [], now: at(26, 14, 6))
        XCTAssertEqual(s.count, 1); XCTAssertTrue(s[0].isPreliminary)
        XCTAssertEqual(s[0].start, at(26, 7))
    }

    /// Three days at each interval: night work, one long day sleep and one nap.
    func testNapsAndDaySleepAtEveryInterval() {
        for minutes in [10, 15, 30] {
            var hr: [HeartSample] = [], steps: [StepBucket] = []
            for slot in 0..<(3 * 1440 / minutes) {
                let t = at(20, 0).addingTimeInterval(Double(slot * minutes * 60))
                let h = Double((slot * minutes) % 1440) / 60
                let asleep = (h >= 7 && h < 14) || (h >= 19 && h < 21)
                hr.append(HeartSample(time: t, bpm: (asleep ? 60 : 85) + slot * 7 % 9))
                if !asleep, slot * minutes % 30 == 0 { steps.append(StepBucket(start: t, end: t.addingTimeInterval(1800), steps: 150)) }
            }
            let s = SleepEstimator.estimate(heart: hr, steps: steps, ringSleep: [], now: at(23, 0))
            XCTAssertEqual(s.count, 6, "every \(minutes) min")
            for (i, x) in s.enumerated() {
                let begin = at(20 + i / 2, i % 2 == 0 ? 7 : 19), finish = at(20 + i / 2, i % 2 == 0 ? 14 : 21)
                XCTAssertLessThanOrEqual(abs(x.start.timeIntervalSince(begin)), Double(minutes * 60))
                XCTAssertLessThanOrEqual(abs(x.end.timeIntervalSince(finish)), Double(minutes * 60))
            }
        }
    }

    func testAwakeDayAndTakenOffRingGiveNoSleep() {
        var hr = (0..<48).map { HeartSample(time: at(20, 0).addingTimeInterval(Double($0) * 1800), bpm: 80 + $0 * 5 % 13) }
        let steps = (0..<48).map { StepBucket(start: at(20, 0).addingTimeInterval(Double($0) * 1800), end: at(20, 0).addingTimeInterval(Double($0 + 1) * 1800), steps: 120) }
        XCTAssertTrue(SleepEstimator.estimate(heart: hr, steps: steps, ringSleep: [], now: at(21, 0)).isEmpty)
        hr.removeAll { $0.time > at(20, 8) && $0.time < at(20, 16) }
        XCTAssertTrue(SleepEstimator.estimate(heart: hr, steps: steps, ringSleep: [], now: at(21, 0)).isEmpty)
    }

    func testThreeMonthsIsFastEnough() {
        let hr = (0..<13_000).map { HeartSample(time: at(20, 0).addingTimeInterval(Double($0) * -600), bpm: 60 + $0 / 60 % 2 * 25) }
        let steps = (0..<4_000).map { StepBucket(start: at(20, 0).addingTimeInterval(Double($0) * -1800), end: at(20, 0).addingTimeInterval(Double($0) * -1800 + 1800), steps: 5) }
        let began = Date()
        XCTAssertGreaterThan(SleepEstimator.estimate(heart: hr, steps: steps, ringSleep: [], now: at(20, 0)).count, 50)
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)   // unoptimised build
    }

    func testMergeEditsAndStorage() throws {
        var db = Database()
        db.merge(heart: chart); db.merge(heart: chart)
        XCTAssertEqual(db.heart.count, chart.count)
        let short = SleepSession(start: at(25, 4, 54), end: at(25, 7), source: .ring)
        let long = SleepSession(start: at(25, 4, 54), end: at(25, 8, 38), source: .ring)
        db.merge(ringSleep: [short]); db.merge(ringSleep: [long]); db.merge(ringSleep: [short])
        XCTAssertEqual(db.ringSleep, [long])
        XCTAssertEqual(db.sessions(now: at(25, 23)).map(\.source), [.ring, .estimated])
        db.manualSleep = [SleepSession(start: at(25, 4, 54), end: at(25, 14), source: .manual)]
        XCTAssertEqual(db.sessions(now: at(25, 23)).map(\.source), [.manual])
        db.manualSleep = []; db.hidden = [HiddenPeriod(start: at(25, 9), end: at(25, 10))]
        XCTAssertEqual(db.sessions(now: at(25, 23)).map(\.source), [.ring])
        XCTAssertEqual(try JSONDecoder().decode(Database.self, from: JSONEncoder().encode(db)).heart, db.heart)
    }

    func testLiveMessages() {
        // Published captures from another R99
        XCTAssertEqual(LiveKind.heart.start, bytes("032F 0800 0100 4F1B"))
        XCTAssertEqual(LiveKind.heart.stop, bytes("032F 0800 0000 7E28"))
        XCTAssertEqual(LiveKind.oxygen.start, bytes("032F 0800 0102 0D3B"))
        XCTAssertEqual(WorkoutKind.run.start, bytes("030C 0800 0101 08ED"))
        XCTAssertEqual(WorkoutKind.run.stop, bytes("030C 0800 0001 39DE"))
        func f(_ g: UInt8, _ c: UInt8, _ p: [UInt8]) -> RingFrame { RingFrame(RingFrame.build(group: g, command: c, payload: p))! }
        XCTAssertEqual(LiveEvent.decode(RingFrame(bytes("040E 0800 0001 FB52"))!), [.finished(ok: true)])
        XCTAssertEqual(LiveEvent.decode(f(4, 0x0E, [0, 2])), [.finished(ok: false)])
        XCTAssertEqual(LiveMessage.acknowledge(f(4, 0x13, [1, 0]))!, bytes("0413 0700 00E1 9D"))
        XCTAssertNil(LiveMessage.acknowledge(f(6, 1, [80])))
        XCTAssertEqual(LiveEvent.decode(f(3, 0x2F, [0])), [])
        XCTAssertEqual(LiveEvent.decode(f(3, 0x2F, [1])), [.refused])
        XCTAssertEqual(LiveEvent.decode(f(3, 0x0C, [0xFC])), [.refused])
        XCTAssertEqual(LiveEvent.decode(f(6, 1, [80])), [.heart(80)])
        XCTAssertEqual(LiveEvent.decode(f(6, 1, [])), [])
        XCTAssertEqual(LiveEvent.decode(f(6, 3, [115, 75, 0, 0])), [.pressure(systolic: 115, diastolic: 75)])
        XCTAssertEqual(LiveEvent.decode(f(6, 3, [0, 0, 70, 45])), [.hrv(45)])
        XCTAssertEqual(LiveEvent.decode(f(2, 0, [1, 0, 0, 0, 0, 98])), [.battery(98)])
        XCTAssertEqual(LiveEvent.decode(f(2, 0x0C, [0x41, 0, 0, 4, 0, 0x2F, 0, 0])), [.today(steps: 65, meters: 47, kcal: 4)])
    }

    func testValuesFromTwoRecordsAreCombined() {
        var record = [UInt8](repeating: 0, count: 28)
        record.replaceSubrange(0..<4, with: le(ringSeconds(at(26, 9)), 4)); record[6] = 45; record[8] = 5; record[9] = 3
        var db = Database()
        db.merge(vitals: [VitalSample(time: at(26, 9), spo2: 97)])
        db.merge(vitals: RecordDecoder.body(record, timeZone: riyadh))
        XCTAssertEqual(db.vitals, [VitalSample(time: at(26, 9), spo2: 97, hrv: 45, stress: 53)])
        db.merge(activity: DayActivity(day: at(26, 0), steps: 500, meters: 300, kcal: 9))
        db.merge(activity: DayActivity(day: at(26, 0), steps: 200, meters: 100, kcal: 3))
        XCTAssertEqual(db.activity.map(\.steps), [500])
    }
}
