import SwiftUI
import Charts

extension Metric {
    var color: Color {
        switch self {
        case .heart: return .pink
        case .oxygen: return .cyan
        case .pressure: return .purple
        case .hrv: return .indigo
        case .stress: return .orange
        case .steps: return .green
        }
    }
}

extension AppModel.Point {
    var text: String {
        if let second = second { return "\(Int(value.rounded()))/\(Int(second.rounded()))" }
        return "\(Int(value.rounded()))"
    }
}

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    SyncRow().padding().background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    NavigationLink { MetricView(metric: .steps) } label: { StepsCard(activity: model.activity(on: Date()), goal: model.stepGoal) }
                    SleepCard(hours: model.asleepHours(on: Date()), goal: model.sleepGoal)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Metric.allCases.filter { $0 != .steps }) { metric in
                            NavigationLink { MetricView(metric: metric) } label: { MetricCard(metric: metric, point: model.latest(metric)) }
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("نومي")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let battery = model.database.battery {
                        Label("\(battery)%", systemImage: battery > 20 ? "battery.75" : "battery.25")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote)
                            .foregroundStyle(battery > 20 ? Color.secondary : Color.red)
                            .accessibilityLabel("بطارية الخاتم \(battery) بالمئة")
                    }
                }
            }
        }
    }
}

struct StepsCard: View {
    let activity: DayActivity
    let goal: Int
    var body: some View {
        let share = min(1, Double(activity.steps) / Double(max(1, goal)))
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.green.opacity(0.2), lineWidth: 11)
                Circle().trim(from: 0, to: share).stroke(Color.green, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(share * 100))%").font(.headline)
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 5) {
                Text("خطوات اليوم").foregroundStyle(.secondary)
                Text("\(activity.steps)").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("\(String(format: "%.2f", Double(activity.meters) / 1000)) كم · \(activity.kcal) سعرة · الهدف \(goal)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct SleepCard: View {
    let hours: Double
    let goal: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("نوم اليوم", systemImage: "moon.zzz.fill").foregroundStyle(.indigo)
                Spacer()
                Text(hours > 0 ? Text24.duration(Int(hours * 3600)) : "ما فيه").font(.title3.bold())
            }
            ProgressView(value: min(1, hours / Double(max(1, goal)))).tint(.indigo)
            Text("الهدف \(goal) ساعات").font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct MetricCard: View {
    let metric: Metric
    let point: AppModel.Point?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(metric.title, systemImage: metric.icon).font(.subheadline).foregroundStyle(metric.color)
            Text(point?.text ?? "—").font(.system(size: 28, weight: .bold, design: .rounded))
            Text(point.map { "\(metric.unit) · \(Text24.both($0.time))" } ?? "ما فيه قراءة")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct MetricView: View {
    enum Span: String, CaseIterable, Identifiable {
        case day = "يوم", week = "أسبوع", month = "شهر"
        var id: String { rawValue }
        var days: Int { self == .day ? 1 : self == .week ? 7 : 30 }
    }
    @EnvironmentObject var model: AppModel
    let metric: Metric
    @State private var span = Span.day
    @State private var day = Date()

    /// One point per reading for a day; one average (or step total) per day for longer spans.
    private func values(from: Date, to: Date) -> [AppModel.Point] {
        let raw = model.points(metric, from: from, to: to)
        guard span != .day else { return raw }
        let cal = Calendar.gregorian
        return (0..<span.days).compactMap { n -> AppModel.Point? in
            guard let d = cal.date(byAdding: .day, value: n, to: from) else { return nil }
            if metric == .steps {
                let steps = model.activity(on: d).steps
                return steps > 0 ? AppModel.Point(time: d, value: Double(steps)) : nil
            }
            let these = raw.filter { cal.isDate($0.time, inSameDayAs: d) }
            guard !these.isEmpty else { return nil }
            let count = Double(these.count)
            let second = these.compactMap(\.second)
            return AppModel.Point(time: d, value: these.reduce(0) { $0 + $1.value } / count,
                                  second: second.isEmpty ? nil : second.reduce(0, +) / Double(second.count))
        }
    }

    var body: some View {
        let cal = Calendar.gregorian
        let last = cal.startOfDay(for: day)
        let from = cal.date(byAdding: .day, value: 1 - span.days, to: last) ?? last
        let to = cal.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
        let points = values(from: from, to: to)
        List {
            if let kind = metric.live { Section { MeasureRow(kind: kind, unit: metric.unit) } }
            Section {
                Picker("المدة", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                DayPicker(day: $day)
                if points.isEmpty {
                    Text("ما فيه قراءات لهذي المدة.").foregroundStyle(.secondary)
                } else {
                    chart(points, from: from, to: to)
                }
            }
            if !points.isEmpty { summary(points) }
            Section { Text(metric.note).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chart(_ points: [AppModel.Point], from: Date, to: Date) -> some View {
        Chart {
            ForEach(points) { p in
                if metric == .steps {
                    BarMark(x: .value("الوقت", p.time), y: .value(metric.title, p.value)).foregroundStyle(metric.color)
                } else {
                    LineMark(x: .value("الوقت", p.time), y: .value(metric.title, p.value), series: .value("نوع", "أول"))
                        .foregroundStyle(metric.color)
                    PointMark(x: .value("الوقت", p.time), y: .value(metric.title, p.value)).foregroundStyle(metric.color).symbolSize(16)
                    if let second = p.second {
                        LineMark(x: .value("الوقت", p.time), y: .value(metric.title, second), series: .value("نوع", "ثاني"))
                            .foregroundStyle(metric.color.opacity(0.5))
                    }
                }
            }
        }
        .chartXScale(domain: from...to)
        .frame(height: 220)
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder private func summary(_ points: [AppModel.Point]) -> some View {
        let numbers = points.map(\.value)
        let total = numbers.reduce(0, +)
        Section("ملخص") {
            if metric == .steps {
                LabeledContent("المجموع", value: "\(span == .day ? model.activity(on: day).steps : Int(total))")
                if span != .day { LabeledContent("متوسط اليوم", value: "\(Int(total) / points.count)") }
            } else {
                if metric == .pressure { Text("الأرقام للضغط الانقباضي (الرقم الأعلى).").font(.footnote).foregroundStyle(.secondary) }
                LabeledContent("المتوسط", value: "\(Int((total / Double(points.count)).rounded()))")
                LabeledContent("الأقل", value: "\(Int(numbers.min() ?? 0))")
                LabeledContent("الأعلى", value: "\(Int(numbers.max() ?? 0))")
            }
        }
    }
}

struct MeasureRow: View {
    @EnvironmentObject var model: AppModel
    let kind: LiveKind
    let unit: String

    private var live: String? {
        guard let value = model.ring.liveValue else { return nil }
        switch value {
        case .heart(let v), .oxygen(let v), .hrv(let v), .stress(let v): return "\(v)"
        case .pressure(let s, let d): return "\(s)/\(d)"
        default: return nil
        }
    }

    var body: some View {
        let active = model.ring.measuring == kind
        VStack(spacing: 10) {
            if active {
                Text(live ?? "…").font(.system(size: 46, weight: .bold, design: .rounded))
                Text(unit).foregroundStyle(.secondary)
            }
            Button { active ? model.ring.stop() : model.ring.measure(kind) } label: {
                Text(active ? "أوقف" : "قِس الحين").bold().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(active ? Color.red : Color.accentColor)
            .disabled(model.ring.isBusy && !active)
            StatusText(status: model.ring.status)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

struct StatusText: View {
    let status: RingManager.Status
    var body: some View {
        switch status {
        case .idle: EmptyView()
        case .working(let t): Text(t).font(.footnote).foregroundStyle(.secondary)
        case .done(let t): Text(t).font(.footnote).foregroundStyle(.green)
        case .failed(let t): Text(t).font(.footnote).foregroundStyle(.red)
        }
    }
}
