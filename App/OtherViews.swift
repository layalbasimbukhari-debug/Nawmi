import SwiftUI
import Charts
import UniformTypeIdentifiers

struct ReportsView: View {
    @EnvironmentObject var model: AppModel
    @State private var weeksBack = 0

    private struct Bar: Identifiable {
        let day: Date
        let source: SleepSource
        let hours: Double
        var id: String { "\(day.timeIntervalSince1970)-\(source.rawValue)" }
    }

    private var days: [Date] {
        let cal = Calendar.gregorian
        let last = cal.date(byAdding: .day, value: -7 * weeksBack, to: cal.startOfDay(for: Date())) ?? Date()
        return (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: last) }
    }

    var body: some View {
        let days = self.days
        let bars = days.flatMap { d in
            [SleepSource.ring, .estimated, .manual].map { Bar(day: d, source: $0, hours: model.asleepHours(on: d, source: $0)) }
        }.filter { $0.hours > 0 }
        let recorded = days.map { model.asleepHours(on: $0) }.filter { $0 > 0 }
        Group {
            List {
                Section {
                    HStack {
                        Button { weeksBack += 1 } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                            .accessibilityLabel("الأسبوع السابق")
                        Spacer()
                        Text(weeksBack == 0 ? "آخر 7 أيام" : "\(Text24.day(days[0])) إلى \(Text24.day(days[6]))")
                            .font(.headline).multilineTextAlignment(.center)
                        Spacer()
                        Button { weeksBack -= 1 } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }
                            .disabled(weeksBack == 0)
                            .accessibilityLabel("الأسبوع التالي")
                    }
                    .buttonStyle(.borderless)
                    if bars.isEmpty {
                        Text("ما فيه نوم مسجّل في هذا الأسبوع.").foregroundStyle(.secondary)
                    } else {
                        Chart {
                            ForEach(bars) { b in
                                BarMark(x: .value("اليوم", b.day, unit: .day), y: .value("ساعات", b.hours))
                                    .foregroundStyle(b.source.color)
                            }
                            RuleMark(y: .value("المرجع", 7.0))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                                .foregroundStyle(.secondary)
                        }
                        .chartXScale(domain: days[0]...days[6].addingTimeInterval(86_400))
                        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.day(), centered: true) } }
                        .frame(height: 220)
                        .environment(\.layoutDirection, .leftToRight)
                        HStack(spacing: 8) {
                            SourceBadge(source: .ring); SourceBadge(source: .estimated); SourceBadge(source: .manual)
                        }
                        Text("الخط المنقّط: 7 ساعات، الحد الأدنى الموصى به لعمر 18 إلى 60.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !recorded.isEmpty {
                    Section("ملخص الأسبوع") {
                        LabeledContent("المتوسط", value: Text24.duration(Int(recorded.reduce(0, +) / Double(recorded.count) * 3600)))
                        LabeledContent("أيام فيها نوم", value: "\(recorded.count) من 7")
                    }
                }
                Section("الأيام") {
                    ForEach(days.reversed(), id: \.self) { d in
                        LabeledContent(Text24.day(d), value: model.asleepHours(on: d) > 0 ? Text24.duration(Int(model.asleepHours(on: d) * 3600)) : "ما فيه")
                    }
                }
            }
            .navigationTitle("التقارير")
        }
    }
}

struct ReferenceView: View {
    var body: some View {
        Group {
            List {
                Section {
                    ForEach(SleepReference.rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Circle().fill(row.stage.color).frame(width: 12, height: 12)
                                Text(row.name).font(.headline)
                                Spacer()
                                Text("حوالي \(row.typicalPercent)%").font(.headline)
                            }
                            ProgressView(value: Double(row.typicalPercent), total: 100).tint(row.stage.color)
                            Text(row.about).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } header: { Text("متوسط المراحل عند البالغين") } footer: {
                    Text("هذي متوسطات عامة وتختلف من شخص لشخص ومن ليلة لليلة. اختلافك عنها ما يعني إن فيه مشكلة.")
                }
                Section("معلومات سريعة") {
                    LabeledContent("مدة النوم (18 إلى 60 سنة)", value: "7 ساعات أو أكثر")
                    LabeledContent("طول الدورة الوحدة", value: "حوالي 90 دقيقة")
                    LabeledContent("عدد الدورات في الليلة", value: "4 إلى 6")
                }
                Section("قد ايش الأجهزة دقيقة؟") {
                    Text("في مقارنة 7 أجهزة استهلاكية بفحص النوم في المختبر، كانت زينة في معرفة إنك نايم، بس نتائجها في تحديد المراحل كانت متفاوتة. خاتمك ما كان من ضمنها.")
                    Text("النوم اللي عليه \"تقديري\" ما له مراحل أبدًا، لأن النبض كل فترة ما يكفي لتحديدها.")
                }
                Section("المصادر") {
                    ForEach(SleepReference.sources) { s in Link(s.title, destination: s.url) }
                }
                Section {
                    Text("التطبيق للمتابعة الشخصية وما يشخّص أي مرض. لو نومك يتعبك أو تحس بنعاس شديد في النهار، راجع دكتور.")
                        .font(.footnote)
                }
            }
            .navigationTitle("المرجع")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    @State private var chosen: Int?
    @State private var importing = false
    @State private var backup: URL?

    var body: some View {
        Group {
            List {
                Section {
                    ForEach(RingRequest.intervals, id: \.self) { minutes in
                        Button("كل \(minutes) دقيقة") { chosen = minutes }.disabled(model.ring.isBusy)
                    }
                    switch model.ring.status {
                    case .idle: EmptyView()
                    case .working(let t): Text(t).foregroundStyle(.secondary)
                    case .done(let t): Text(t).foregroundStyle(.green)
                    case .failed(let t): Text(t).foregroundStyle(.red)
                    }
                } header: { Text("مدة قياس النبض") } footer: {
                    Text("كل ما قلّت المدة صار تقدير النوم أدق، بس بطارية الخاتم تخلص أسرع. SmartHealth ممكن يرجّع المدة لإعداده لما تفتحه.")
                }
                Section("أهدافك") {
                    Stepper("الخطوات: \(model.stepGoal)", value: $model.stepGoal, in: 1000...40_000, step: 500)
                    Stepper("النوم: \(model.sleepGoal) ساعات", value: $model.sleepGoal, in: 4...12)
                }
                Section {
                    TextField("اسم الخاتم", text: $name)
                        .environment(\.layoutDirection, .leftToRight)
                        .autocorrectionDisabled()
                    Button("احفظ الاسم") { model.setRingName(name.trimmingCharacters(in: .whitespaces)) }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("خاتمك") } footer: { Text("التطبيق يتصل بس بالخاتم اللي له نفس هذا الاسم.") }
                Section {
                    if let backup = backup {
                        ShareLink(item: backup) { Label("احفظ أو شارك النسخة", systemImage: "square.and.arrow.up") }
                    } else {
                        Button("جهّز نسخة احتياطية") { backup = model.backupFile() }
                    }
                    Button("استرجع من نسخة") { importing = true }
                } header: { Text("النسخ الاحتياطي") } footer: {
                    Text("بياناتك محفوظة في جوالك بس. لو حذفت التطبيق بتنحذف، فخذ نسخة قبلها.")
                }
                Section("طريقة الاستخدام") {
                    Text("افتح \"نومي\" واقرأ من الخاتم قبل ما تفتح SmartHealth، لأن SmartHealth ممكن يمسح السجلات من الخاتم بعد ما يزامن.")
                    Text("\"نومي\" ما يمسح أي سجل من الخاتم.")
                }
            }
            .navigationTitle("الإعدادات")
            .onAppear { name = model.ring.ringName }
            .onDisappear { backup = nil }
            .confirmationDialog("تغيّر مدة القياس؟", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                                titleVisibility: .visible, presenting: chosen) { minutes in
                Button("خلّها كل \(minutes) دقيقة") { model.ring.setInterval(minutes) }
                Button("إلغاء", role: .cancel) {}
            } message: { _ in Text("هذا الإعداد الوحيد اللي يغيّره التطبيق في الخاتم، وتقدر ترجّعه بأي وقت.") }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { model.restore(from: url) }
            }
        }
    }
}

struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { ReportsView() } label: { Label("تقارير النوم", systemImage: "chart.bar.fill") }
                NavigationLink { ReferenceView() } label: { Label("مرجع مراحل النوم", systemImage: "book.fill") }
                NavigationLink { SettingsView() } label: { Label("الإعدادات", systemImage: "gearshape.fill") }
            }
            .navigationTitle("المزيد")
        }
    }
}
