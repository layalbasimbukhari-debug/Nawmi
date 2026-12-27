import SwiftUI

extension WorkoutKind {
    var title: String {
        switch self {
        case .run: return "جري"
        case .ride: return "دراجة"
        case .walk: return "مشي"
        case .yoga: return "يوغا"
        }
    }
    var icon: String {
        switch self {
        case .run: return "figure.run"
        case .ride: return "figure.outdoor.cycle"
        case .walk: return "figure.walk"
        case .yoga: return "figure.yoga"
        }
    }
}

struct WorkoutView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if let kind = model.ring.workoutKind {
                    Section { ActiveWorkout(kind: kind) }
                } else {
                    Section {
                        ForEach(WorkoutKind.allCases, id: \.self) { kind in
                            Button { model.ring.startWorkout(kind) } label: { Label("ابدأ \(kind.title)", systemImage: kind.icon) }
                                .disabled(model.ring.isBusy)
                        }
                        StatusText(status: model.ring.status)
                    } header: { Text("تمرين جديد") } footer: {
                        Text("خلّ الجوال قريب منك طول التمرين. يتسجّل الوقت والنبض، بدون خريطة.")
                    }
                }
                if !model.database.workouts.isEmpty {
                    Section("تمارينك") {
                        ForEach(model.database.workouts.sorted { $0.start > $1.start }) { w in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Label(w.kind.title, systemImage: w.kind.icon).font(.headline)
                                    Spacer()
                                    Text(length(w)).bold()
                                }
                                Text(Text24.both(w.start)).font(.footnote).foregroundStyle(.secondary)
                                if w.average > 0 {
                                    Text("متوسط النبض \(w.average) · الأعلى \(w.highest)").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions { Button("احذف", role: .destructive) { model.remove(w) } }
                        }
                    }
                }
            }
            .navigationTitle("التمارين")
        }
    }

    private func length(_ w: Workout) -> String { Text24.duration(max(60, Int(w.end.timeIntervalSince(w.start)))) }
}

struct ActiveWorkout: View {
    @EnvironmentObject var model: AppModel
    let kind: WorkoutKind
    private var bpm: String {
        if case .heart(let v)? = model.ring.liveValue { return "\(v)" }
        return "—"
    }
    var body: some View {
        VStack(spacing: 14) {
            Label(kind.title, systemImage: kind.icon).font(.title3.bold())
            if let start = model.ring.workoutStart {
                Text(start, style: .timer).font(.system(size: 50, weight: .bold, design: .rounded)).monospacedDigit()
            } else {
                ProgressView()
            }
            Label("\(bpm) نبضة/د", systemImage: "heart.fill").foregroundStyle(.pink).font(.title3)
            StatusText(status: model.ring.status)
            Button { model.ring.stop() } label: { Text("أنهِ التمرين").bold().frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
