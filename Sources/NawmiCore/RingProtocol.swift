import Foundation

/// The stored records this app can ask for. There is deliberately no delete, reset,
/// clock or firmware message anywhere in the project.
public enum RingRequest: UInt8, CaseIterable {
    case steps = 0x02, sleep = 0x04, heart = 0x06, vitals = 0x09, body = 0x33

    public var message: [UInt8] { RingFrame.build(group: 0x05, command: rawValue) }
    /// The ring answers each request with records that carry this other number.
    var dataCommand: UInt8 {
        switch self {
        case .steps: return 0x11
        case .sleep: return 0x13
        case .heart: return 0x15
        case .vitals: return 0x18
        case .body: return 0x34
        }
    }

    /// Tells the ring that a block arrived, so that it will answer the next request. It erases nothing.
    static func received(ok: Bool) -> [UInt8] { RingFrame.build(group: 0x05, command: 0x80, payload: [ok ? 0 : 4]) }

    /// How often the ring measures by itself. Sent only when the user confirms it in Settings.
    public static let intervals = [10, 15, 30, 60]
    public static func setInterval(minutes: Int) -> [UInt8]? {
        guard intervals.contains(minutes) else { return nil }
        return RingFrame.build(group: 0x01, command: 0x0C, payload: [1, UInt8(minutes)])
    }
}

public struct RingFrame: Equatable {
    public let group: UInt8
    public let command: UInt8
    public let payload: [UInt8]

    /// group | command | total length (2 bytes, low first) | payload | checksum (2 bytes, low first)
    public static func build(group: UInt8, command: UInt8, payload: [UInt8] = []) -> [UInt8] {
        let length = payload.count + 6
        let head = [group, command, UInt8(length & 0xFF), UInt8(length >> 8)] + payload
        let crc = checksum(head)
        return head + [UInt8(crc & 0xFF), UInt8(crc >> 8)]
    }

    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 6, bytes.u16(2) == bytes.count,
              Int(Self.checksum(Array(bytes.dropLast(2)))) == bytes.u16(bytes.count - 2) else { return nil }
        group = bytes[0]; command = bytes[1]; payload = Array(bytes[4..<(bytes.count - 2)])
    }

    /// CRC-16/CCITT-FALSE
    public static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }
}

extension Array where Element == UInt8 {
    func u16(_ i: Int) -> Int { Int(self[i]) | Int(self[i + 1]) << 8 }
    func u24(_ i: Int) -> Int { u16(i) | Int(self[i + 2]) << 16 }
    func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
}

/// Joins Bluetooth packets back into whole messages. One is needed for each characteristic.
public struct FrameAssembler {
    private var buffer: [UInt8] = []
    public init() {}
    public mutating func add(_ bytes: [UInt8]) -> [RingFrame] {
        buffer += bytes
        var out: [RingFrame] = []
        while buffer.count >= 6 {
            let length = buffer.u16(2)
            guard length >= 6, length <= 4096 else { buffer = []; break }
            guard buffer.count >= length else { break }
            if let frame = RingFrame(Array(buffer[0..<length])) { out.append(frame) }
            buffer.removeFirst(length)
        }
        return out
    }
}

/// Asks for each kind of record in turn. It knows nothing about Bluetooth, so it can be tested alone.
public final class HistoryReader {
    public enum Output: Equatable {
        case send([UInt8])
        case records(RingRequest, [UInt8])
        case finished(failed: [RingRequest])
    }
    private var queue: [RingRequest]
    private var current: RingRequest?
    private var buffer: [UInt8] = []
    private var retried = false
    private var failed: [RingRequest] = []

    public init(_ requests: [RingRequest] = [.sleep, .heart, .steps, .vitals, .body]) { queue = requests }

    public func next() -> [Output] {
        buffer = []; retried = false
        guard !queue.isEmpty else { current = nil; return [.finished(failed: failed)] }
        let request = queue.removeFirst()
        current = request
        return [.send(request.message)]
    }

    /// The ring went quiet: go on to the next kind.
    public func timeout() -> [Output] {
        guard let request = current else { return [] }
        failed.append(request)
        return next()
    }

    public func receive(_ frame: RingFrame) -> [Output] {
        guard let request = current, frame.group == 0x05 else { return [] }
        switch frame.command {
        case request.rawValue:
            // A reply of under 10 bytes is "nothing stored" or "not supported": nothing else will follow.
            if frame.payload.count < 10 { return next() }
            buffer = []
            return []
        case request.dataCommand:
            buffer += frame.payload
            return []
        case 0x80:
            guard frame.payload.count >= 6 else { return [] }
            let ok = frame.payload.u16(2) == buffer.count
                && frame.payload.u16(4) == Int(RingFrame.checksum(buffer))
            if ok {
                return [.send(RingRequest.received(ok: true)), .records(request, buffer)] + next()
            }
            if retried {
                failed.append(request)
                return [.send(RingRequest.received(ok: false))] + next()
            }
            retried = true; buffer = []
            return [.send(RingRequest.received(ok: false)), .send(request.message)]
        default:
            return []
        }
    }
}

public enum RecordDecoder {
    /// The ring counts seconds from 2000-01-01 on its own clock, which shows local time.
    /// Confirmed on this ring: hourly readings were stamped 07:00 to 14:00 in Riyadh time.
    public static func date(_ seconds: Int, timeZone: TimeZone) -> Date {
        let wall = Date(timeIntervalSince1970: TimeInterval(seconds) + 946_684_800)
        return wall.addingTimeInterval(-TimeInterval(timeZone.secondsFromGMT(for: wall)))
    }

    private static func rows(_ bytes: [UInt8], _ size: Int) -> [[UInt8]] {
        stride(from: 0, to: bytes.count - bytes.count % size, by: size).map { Array(bytes[$0..<($0 + size)]) }
    }

    public static func heart(_ bytes: [UInt8], timeZone: TimeZone) -> [HeartSample] {
        rows(bytes, 6).filter { $0[5] > 0 }.map { HeartSample(time: date($0.u32(0), timeZone: timeZone), bpm: Int($0[5])) }
    }

    public static func steps(_ bytes: [UInt8], timeZone: TimeZone) -> [StepBucket] {
        rows(bytes, 14).map {
            StepBucket(start: date($0.u32(0), timeZone: timeZone), end: date($0.u32(4), timeZone: timeZone), steps: $0.u16(8),
                       meters: $0.u16(10), kcal: $0.u16(12))
        }
    }

    public static func vitals(_ bytes: [UInt8], timeZone: TimeZone) -> [VitalSample] {
        rows(bytes, 20).map {
            VitalSample(time: date($0.u32(0), timeZone: timeZone), spo2: Int($0[9]),
                        systolic: Int($0[7]), diastolic: Int($0[8]), hrv: Int($0[11]))
        }.filter { $0.spo2 + $0.systolic + $0.hrv > 0 }
    }

    /// Stress is sent as two digits: 5 and 3 mean 53 out of 100.
    public static func body(_ bytes: [UInt8], timeZone: TimeZone) -> [VitalSample] {
        rows(bytes, 28).map {
            VitalSample(time: date($0.u32(0), timeZone: timeZone), hrv: Int($0[6]), stress: score($0[8], $0[9]))
        }.filter { $0.hrv + $0.stress > 0 }
    }
    static func score(_ a: UInt8, _ b: UInt8) -> Int {
        let v = Int("\(a)\(b)") ?? 0
        return (1...100).contains(v) ? v : 0
    }

    public static func sleep(_ bytes: [UInt8], timeZone: TimeZone) -> [SleepSession] {
        var out: [SleepSession] = []
        var i = 0
        while i + 20 <= bytes.count {
            let size = bytes.u16(i + 2)
            guard size >= 20, i + size <= bytes.count else { break }
            let start = bytes.u32(i + 4), end = bytes.u32(i + 8)
            var seen = Set<Int>()
            var stages: [StageSpan] = []
            var j = i + 20
            while j + 8 <= i + size {
                let at = bytes.u32(j + 1), seconds = bytes.u24(j + 5)
                if let stage = SleepStage(rawValue: Int(bytes[j] & 0x0F)), seconds <= 86_400, seen.insert(at).inserted {
                    stages.append(StageSpan(stage: stage, start: date(at, timeZone: timeZone), seconds: seconds))
                }
                j += 8
            }
            if end > start, end - start <= 86_400 {
                out.append(SleepSession(start: date(start, timeZone: timeZone), end: date(end, timeZone: timeZone),
                                        source: .ring, stages: stages))
            }
            i += size
        }
        return out
    }
}
