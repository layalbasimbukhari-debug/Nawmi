import SwiftUI
import Charts

struct SleepView: View {
    @EnvironmentObject var model: AppModel
    @State private var day = Date()
    @State private var editing: SleepSession?
    @State private var adding = false

    var body: some View {
        let sessions = model.sessions(endingOn: day)
        NavigationStack {
            List {
                Section { SyncRow() }
                Section {
                    DayPicker(day: $day)
                    VStack(spacing: 4) {
                        Text(Text24.duration(sessions.reduce(0) { $0 + $1.asleepSeconds }))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                        Text("مجموع النوم").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                if sessions.isEmpty {
                    Section {
                        Text("ما فيه نوم مسجّل لهذا اليوم. اضغط زر القراءة فوق، أو أضف نومك بنفسك من علامة +.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("النبض وقت النوم") { DayChart(sessions: sessions) }
                }
                ForEach(sessions) { session in
                    SessionSection(session: session, edit: { editing = session }, remove: { model.remove(session) })
                }
            }
            .navigationTitle("النوم")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("أضف نوم")
                }
            }
            .sheet(item: $editing) { EditSleepView(session: $0) }
            .sheet(isPresented: $adding) { EditSleepView(session: nil) }
        }
    }
}

struct SyncRow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.ring.sync() } label: {
                HStack {
                    if model.ring.isBusy { ProgressView() } else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text("اقرأ من الخاتم").bold()
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.ring.isBusy)
            switch model.ring.status {
            case .idle: EmptyView()
            case .working(let text): Text(text).font(.footnote).foregroundStyle(.secondary)
            case .done(let text): Text(text).font(.footnote).foregroundStyle(.green)
            case .failed(let text): Text(text).font(.footnote).foregroundStyle(.red)
            }
            if let last = model.database.lastSync {
                Text("آخر بيانات وصلت: \(Text24.both(last))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Heart rate from an hour before the first sleep to an hour after the last, with the sleep shaded.
struct DayChart: View {
    @EnvironmentObject var model: AppModel
    let sessions: [SleepSession]
    var body: some View {
        let from = (sessions.map(\.start).min() ?? Date()).addingTimeInterval(-3600)
        let to = (sessions.map(\.end).max() ?? Date()).addingTimeInterval(3600)
        let heart = model.database.heart.filter { $0.time >= from && $0.time <= to }
        Chart {
            ForEach(sessions) { s in
                RectangleMark(xStart: .value("من", s.start), xEnd: .value("إلى", s.end))
                    .foregroundStyle(s.source.color.opacity(0.18))
            }
            ForEach(heart, id: \.self) { h in
                LineMark(x: .value("الوقت", h.time), y: .value("النبض", h.bpm)).foregroundStyle(.pink)
                PointMark(x: .value("الوقت", h.time), y: .value("النبض", h.bpm)).foregroundStyle(.pink).symbolSize(14)
            }
        }
        .chartXScale(domain: from...to)
        .chartYScale(domain: 40...130)
        .frame(height: 180)
        // Time runs left to right here, as in the ring's own app.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("رسم النبض أثناء النوم")
    }
}

struct SessionSection: View {
    let session: SleepSession
    let edit: () -> Void
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Text24.time(session.start)) إلى \(Text24.time(session.end))").font(.headline)
                    Text(Text24.duration(session.asleepSeconds)).foregroundStyle(.secondary)
                }
                Spacer()
                SourceBadge(source: session.source)
            }
            if session.source == .estimated {
                Text("محسوب من النبض والخطوات. البداية والنهاية ممكن تختلف بحوالي \(session.uncertaintyMinutes) دقيقة، وما نقدر نعرف مراحله.")
                    .font(.footnote).foregroundStyle(.secondary)
                if session.isPreliminary {
                    Text("تقدير أولي: التطبيق لسه ما عنده قراءات كفاية يعرف منها نبضك الطبيعي.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            if !session.stages.isEmpty { StagesView(session: session) }
            HStack {
                Button("عدّل الوقت", action: edit)
                Spacer()
                Button("احذف", role: .destructive) { confirming = true }
            }
            .buttonStyle(.borderless)
        }
        .confirmationDialog("تحذف هذا النوم من التطبيق؟", isPresented: $confirming, titleVisibility: .visible) {
            Button("احذف", role: .destructive, action: remove)
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("ما راح ينحذف شي من الخاتم.")
        }
    }
}

struct StagesView: View {
    let session: SleepSession
    var body: some View {
        let total = max(1, session.asleepSeconds)
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                let span = max(1, session.end.timeIntervalSince(session.start))
                ZStack(alignment: .topLeading) {
                    ForEach(session.stages, id: \.self) { s in
                        Rectangle()
                            .fill(s.stage.color)
                            .frame(width: max(1, geo.size.width * CGFloat(Double(s.seconds) / span)), height: 26)
                            .offset(x: geo.size.width * CGFloat(s.start.timeIntervalSince(session.start) / span))
                    }
                }
            }
            .frame(height: 26)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)

            ForEach(SleepReference.rows) { row in
                let seconds = session.seconds(in: row.stage)
                let percent = Int((Double(seconds) / Double(total) * 100).rounded())
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Circle().fill(row.stage.color).frame(width: 10, height: 10)
                        Text(row.name)
                        Spacer()
                        Text("\(Text24.duration(seconds)) · \(percent)%").bold()
                    }
                    Text("المتوسط العام: حوالي \(row.typicalPercent)%").font(.caption).foregroundStyle(.secondary)
                }
            }
            let awake = session.seconds(in: .awake), nap = session.seconds(in: .nap)
            if awake > 0 { Text("صحيان: \(Text24.duration(awake))").font(.footnote) }
            if nap > 0 { Text("غفوة (بدون تقسيم مراحل): \(Text24.duration(nap))").font(.footnote) }
            Text("المراحل تقدير من الخاتم، مو فحص طبي. الشرح والمصادر في صفحة المرجع.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct EditSleepView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let session: SleepSession?
    @State private var start: Date
    @State private var end: Date

    init(session: SleepSession?) {
        self.session = session
        _start = State(initialValue: session?.start ?? Date().addingTimeInterval(-8 * 3600))
        _end = State(initialValue: session?.end ?? Date())
    }

    private var length: TimeInterval { end.timeIntervalSince(start) }
    private var isValid: Bool { length >= 300 && length <= 86_400 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("نمت", selection: $start, in: ...Date())
                    DatePicker("صحيت", selection: $end, in: ...Date())
                } footer: {
                    Text(isValid ? "المدة: \(Text24.duration(Int(length)))" : "وقت الصحيان لازم يكون بعد وقت النوم، وبحد أقصى 24 ساعة.")
                }
                if session?.stages.isEmpty == false {
                    Section { Text("بعد التعديل ما راح تظهر مراحل الخاتم لهذا النوم. لو حذفت التعديل بترجع.").font(.footnote) }
                }
            }
            .navigationTitle(session == nil ? "أضف نوم" : "عدّل النوم")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") { model.replace(session, start: start, end: end); dismiss() }.disabled(!isValid)
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
