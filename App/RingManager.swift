import Foundation
import CoreBluetooth
import Combine

/// Finds the ring, does one job (read history, one reading, a workout or the interval), then disconnects.
final class RingManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Status: Equatable { case idle, working(String), done(String), failed(String) }
    private enum Job { case readHistory, setInterval(Int), measure(LiveKind), workout(WorkoutKind) }

    @Published private(set) var status: Status = .idle
    var isBusy: Bool { if case .working = status { return true } else { return false } }

    /// Called for each complete, checked block of records.
    var onRecords: ((RingRequest, [UInt8]) -> Void)?
    /// Called for single values: a finished reading, the battery or today's step count.
    var onEvent: ((LiveEvent) -> Void)?
    var onWorkout: ((Workout) -> Void)?
    @Published private(set) var measuring: LiveKind?
    @Published private(set) var liveValue: LiveEvent?
    @Published private(set) var workoutKind: WorkoutKind?
    @Published private(set) var workoutStart: Date?
    var ringName = "R99 98DE"

    private let service = CBUUID(string: "BE940000-7333-BE46-B7AE-689E71722BD5")
    private let commandID = CBUUID(string: "BE940001-7333-BE46-B7AE-689E71722BD5")
    private let streamID = CBUUID(string: "BE940003-7333-BE46-B7AE-689E71722BD5")
    private let heartService = CBUUID(string: "180D")

    private var central: CBCentralManager?
    private var ring: CBPeripheral?
    private var command: CBCharacteristic?
    private var stream: CBCharacteristic?
    private var assemblers: [CBUUID: FrameAssembler] = [:]
    private var reader: HistoryReader?
    private var job: Job?
    private var started = false
    private var timer: Timer?
    private var questions: [[UInt8]] = []
    private var readingEnded = false   // the ring can announce the end more than once
    private var workoutHeart: [HeartSample] = []

    func sync() { begin(.readHistory) }
    func setInterval(_ minutes: Int) { begin(.setInterval(minutes)) }
    func measure(_ kind: LiveKind) { begin(.measure(kind)) }
    func startWorkout(_ kind: WorkoutKind) { begin(.workout(kind)) }

    /// Stops the reading or workout in progress; a workout is kept.
    func stop() {
        guard let job = job else { return }
        switch job {
        case .measure(let kind):
            if started { send(kind.stop) }
            finishSoon(.idle)
        case .workout(let kind):
            if started { send(kind.stop) }
            finishSoon(workoutStart == nil ? .idle : .done("تم حفظ التمرين"))
        default: break
        }
    }

    private func finishSoon(_ result: Status) {
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.finish(result) }
    }

    private func begin(_ job: Job) {
        guard !isBusy else { return }
        self.job = job
        started = false
        reader = nil
        assemblers = [:]
        liveValue = nil
        readingEnded = false
        workoutHeart = []
        workoutStart = nil
        if case .measure(let kind) = job { measuring = kind }
        if case .workout(let kind) = job { workoutKind = kind }
        status = .working("أدوّر على الخاتم…")
        arm(20) { [weak self] in
            self?.finish(.failed("ما لقيت الخاتم. قرّبه من الجوال، واقفل SmartHealth وnRF Connect بالسحب، وجرّب مرة ثانية."))
        }
        if let central = central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
    }

    private func arm(_ seconds: TimeInterval, _ action: @escaping () -> Void) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in action() }
    }

    private func finish(_ result: Status) {
        guard job != nil else { return }
        timer?.invalidate()
        if let kind = workoutKind, let start = workoutStart {
            onWorkout?(Workout(kind: kind, start: start, end: Date(), heart: workoutHeart))
        }
        job = nil
        measuring = nil
        workoutKind = nil
        workoutStart = nil
        reader = nil
        central?.stopScan()
        if let ring = ring { central?.cancelPeripheralConnection(ring) }
        ring = nil
        command = nil
        stream = nil
        status = result
    }

    // MARK: Finding the ring

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard job != nil else { return }
        switch central.state {
        case .poweredOn:
            // Another app may be holding the connection, and then the ring does not show up in a scan.
            if let known = central.retrieveConnectedPeripherals(withServices: [service]).first(where: { $0.name == ringName }) {
                connect(known)
            } else {
                central.scanForPeripherals(withServices: [heartService], options: nil)
            }
        case .poweredOff: finish(.failed("البلوتوث مقفل. شغّله وجرّب مرة ثانية."))
        case .unauthorized: finish(.failed("التطبيق ما عنده إذن البلوتوث. فعّله من إعدادات الآيفون."))
        case .unsupported: finish(.failed("هذا الجهاز ما يدعم البلوتوث المطلوب."))
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        guard ring == nil, name == ringName else { return }
        connect(peripheral)
    }

    private func connect(_ peripheral: CBPeripheral) {
        central?.stopScan()
        ring = peripheral
        peripheral.delegate = self
        status = .working("أتصل بالخاتم…")
        central?.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === ring else { return }
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === ring else { return }
        finish(.failed("ما قدرت أتصل بالخاتم. جرّب مرة ثانية."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === ring else { return }
        finish(.failed("انقطع الاتصال بالخاتم. اللي وصل قبل الانقطاع محفوظ."))
    }

    // MARK: Talking to the ring

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            return finish(.failed("هذا الخاتم ما فيه الخدمة المطلوبة."))
        }
        peripheral.discoverCharacteristics([commandID, streamID], for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        command = service.characteristics?.first { $0.uuid == commandID }
        stream = service.characteristics?.first { $0.uuid == streamID }
        guard let command = command, let stream = stream else {
            return finish(.failed("هذا الخاتم ما فيه القنوات المطلوبة."))
        }
        peripheral.setNotifyValue(true, for: command)
        peripheral.setNotifyValue(true, for: stream)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { return finish(.failed("الخاتم رفض يرسل الردود.")) }
        guard !started, command?.isNotifying == true, stream?.isNotifying == true, let job = job else { return }
        started = true
        switch job {
        case .readHistory:
            status = .working("أقرأ سجلات الخاتم…")
            questions = [LiveMessage.battery, LiveMessage.todaySteps]
            askNext()
        case .setInterval(let minutes):
            guard let message = RingRequest.setInterval(minutes: minutes) else { return finish(.failed("مدة غير مسموحة.")) }
            status = .working("أغيّر مدة القياس…")
            arm(8) { [weak self] in self?.finish(.failed("الخاتم ما رد على تغيير المدة.")) }
            send(message)
        case .measure(let kind):
            status = .working("الخاتم يقيس الحين. ثبّت يدك…")
            arm(75) { [weak self] in
                guard let self = self else { return }
                self.send(kind.stop)
                self.endReading(ok: self.liveValue != nil)
            }
            send(kind.start)
        case .workout(let kind):
            status = .working("أبدأ التمرين…")
            arm(8) { [weak self] in self?.finish(.failed("الخاتم ما بدأ التمرين.")) }
            send(kind.start)
        }
    }

    /// Battery and today's steps come first. If the ring stays quiet, carry on without them.
    private func askNext() {
        if questions.isEmpty {
            let reader = HistoryReader()
            self.reader = reader
            perform(reader.next())
        } else {
            arm(4) { [weak self] in self?.askNext() }
            send(questions.removeFirst())
        }
    }

    private func endReading(ok: Bool) {
        guard !readingEnded else { return }
        readingEnded = true
        if ok, let value = liveValue {
            onEvent?(value)
            finishSoon(.done("تم حفظ القياس"))
        } else {
            finishSoon(.failed("ما اكتمل القياس. البس الخاتم زين، وثبّت يدك، وجرّب مرة ثانية."))
        }
    }

    private func handle(_ event: LiveEvent, measuring kind: LiveKind) {
        switch (event, kind) {
        case (.heart, .heart), (.oxygen, .oxygen), (.pressure, .pressure), (.hrv, .hrv), (.stress, .stress): liveValue = event
        case (.refused, _): finish(.failed("خاتمك ما يدعم هذا القياس المباشر."))
        case (.finished(let ok), _): endReading(ok: ok && liveValue != nil)
        default: break
        }
    }

    private func handle(_ event: LiveEvent, workout: WorkoutKind) {
        switch event {
        case .workoutHeart(let bpm):
            liveValue = .heart(bpm)
            if workoutHeart.last.map({ Date().timeIntervalSince($0.time) >= 10 }) ?? true {
                workoutHeart.append(HeartSample(time: Date(), bpm: bpm))
            }
        case .refused: finish(.failed("خاتمك ما يدعم هذا التمرين."))
        case .workoutEnded where workoutStart != nil: finishSoon(.done("انتهى التمرين وانحفظ"))
        default: break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        let frames = assemblers[characteristic.uuid, default: FrameAssembler()].add([UInt8](value))
        for frame in frames {
            guard let job = job else { return }
            if let answer = LiveMessage.acknowledge(frame) { send(answer) }
            switch job {
            case .readHistory where reader == nil:
                guard frame.group == 0x02 else { continue }
                LiveEvent.decode(frame).forEach { onEvent?($0) }
                askNext()
            case .measure(let kind):
                for event in LiveEvent.decode(frame) { handle(event, measuring: kind) }
            case .workout(let kind):
                if frame.group == 0x03, frame.command == 0x0C, frame.payload.first == 0, workoutStart == nil {
                    timer?.invalidate()
                    workoutStart = Date()
                    status = .working("التمرين شغال")
                }
                for event in LiveEvent.decode(frame) { handle(event, workout: kind) }
            case .readHistory:
                guard let reader = reader, frame.group == 0x05 else { continue }
                armReadTimeout()
                perform(reader.receive(frame))
            case .setInterval(let minutes):
                guard frame.group == 0x01, frame.command == 0x0C else { continue }
                finish(frame.payload.first == 0 ? .done("صار الخاتم يقيس كل \(minutes) دقيقة") : .failed("الخاتم رفض هذي المدة."))
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { finish(.failed("ما وصل الطلب للخاتم. جرّب مرة ثانية.")) }
    }

    private func perform(_ outputs: [HistoryReader.Output]) {
        for output in outputs {
            switch output {
            case .send(let message):
                armReadTimeout()
                send(message)
            case .records(let request, let bytes):
                onRecords?(request, bytes)
            case .finished(let failed):
                // Leave a moment for the last "received" message to go out before disconnecting.
                timer?.invalidate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    if failed.contains(.sleep) || failed.contains(.heart) {
                        self?.finish(.failed("بعض السجلات ما وصلت. جرّب مرة ثانية."))
                    } else {
                        self?.finish(.done("تم تحديث البيانات"))
                    }
                }
            }
        }
    }

    private func armReadTimeout() {
        arm(8) { [weak self] in
            guard let self = self, let reader = self.reader else { return }
            self.perform(reader.timeout())
        }
    }

    private func send(_ message: [UInt8]) {
        guard let ring = ring, let command = command else { return }
        ring.writeValue(Data(message), for: command, type: .withResponse)
    }
}
