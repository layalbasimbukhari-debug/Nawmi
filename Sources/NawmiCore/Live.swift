import Foundation

/// A reading that the wearer starts by hand.
public enum LiveKind: UInt8, CaseIterable, Codable {
    case heart = 0x00, pressure = 0x01, oxygen = 0x02, hrv = 0x0A, stress = 0x0C
    public var start: [UInt8] { RingFrame.build(group: 0x03, command: 0x2F, payload: [1, rawValue]) }
    public var stop: [UInt8] { RingFrame.build(group: 0x03, command: 0x2F, payload: [0, rawValue]) }
}

public enum WorkoutKind: UInt8, CaseIterable, Codable {
    case run = 0x01, ride = 0x03, walk = 0x08, yoga = 0x1A
    public var start: [UInt8] { RingFrame.build(group: 0x03, command: 0x0C, payload: [1, rawValue]) }
    public var stop: [UInt8] { RingFrame.build(group: 0x03, command: 0x0C, payload: [0, rawValue]) }
}

public enum LiveMessage {
    public static let battery = RingFrame.build(group: 0x02, command: 0x00, payload: [0x47, 0x43])
    public static let todaySteps = RingFrame.build(group: 0x02, command: 0x0C)
    /// The ring repeats its own notices until each one is answered.
    public static func acknowledge(_ frame: RingFrame) -> [UInt8]? {
        guard frame.group == 0x04, !isRefusal(frame) else { return nil }
        return RingFrame.build(group: 0x04, command: frame.command, payload: [0])
    }
    public static func isRefusal(_ frame: RingFrame) -> Bool { frame.payload.count == 1 && frame.payload[0] >= 0xFB }
}

public enum LiveEvent: Equatable {
    case heart(Int)
    case oxygen(Int)
    case pressure(systolic: Int, diastolic: Int)
    case hrv(Int)
    case stress(Int)
    case workoutHeart(Int)
    case battery(Int)
    case today(steps: Int, meters: Int, kcal: Int)
    /// The ring declined to start.
    case refused
    case finished(ok: Bool)
    case workoutEnded

    /// One message can hold several values.
    public static func decode(_ frame: RingFrame) -> [LiveEvent] {
        let p = frame.payload
        if LiveMessage.isRefusal(frame) { return frame.group == 0x03 ? [.refused] : [] }
        switch (frame.group, frame.command) {
        case (0x02, 0x00): return p.count >= 6 && p[5] <= 100 ? [.battery(Int(p[5]))] : []
        case (0x02, 0x0C): return p.count >= 8 ? [.today(steps: p.u24(0), meters: p.u24(5), kcal: p.u16(3))] : []
        case (0x03, 0x2F), (0x03, 0x0C): return p.first == 0 ? [] : [.refused]
        case (0x04, 0x0E): return p.count >= 2 ? [.finished(ok: p[1] == 1)] : []
        case (0x04, 0x0C): return [.workoutEnded]
        case (0x04, 0x13):
            guard p.count >= 4, p[0] == LiveKind.stress.rawValue else { return [] }
            let v = RecordDecoder.score(p[2], p[3])
            return v > 0 ? [.stress(v)] : []
        case (0x06, 0x01): return p.first.map { $0 > 0 ? [.heart(Int($0))] : [] } ?? []
        case (0x06, 0x02): return p.first.map { (50...100).contains($0) ? [.oxygen(Int($0))] : [] } ?? []
        case (0x06, 0x03):
            var out: [LiveEvent] = []
            if p.count >= 2, p[0] > 0, p[1] > 0 { out.append(.pressure(systolic: Int(p[0]), diastolic: Int(p[1]))) }
            if p.count >= 4, p[3] > 0 { out.append(.hrv(Int(p[3]))) }
            return out
        case (0x06, 0x0D): return p.first.map { $0 > 0 ? [.workoutHeart(Int($0))] : [] } ?? []
        default: return []
        }
    }
}
