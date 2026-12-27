import SwiftUI

@main
struct NawmiApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environment(\.locale, .app)
                .environment(\.calendar, .gregorian)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        TabView {
            HomeView().tabItem { Label("الرئيسية", systemImage: "house.fill") }
            SleepView().tabItem { Label("النوم", systemImage: "moon.zzz.fill") }
            WorkoutView().tabItem { Label("التمارين", systemImage: "figure.run") }
            MoreView().tabItem { Label("المزيد", systemImage: "ellipsis.circle.fill") }
        }
        .alert("تنبيه", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}

extension SleepStage {
    var title: String {
        switch self {
        case .deep: return "عميق"
        case .light: return "خفيف"
        case .rem: return "حالم (REM)"
        case .awake: return "صحيان"
        case .nap: return "غفوة"
        }
    }
    var color: Color {
        switch self {
        case .deep: return .indigo
        case .light: return .cyan
        case .rem: return .orange
        case .awake: return .gray
        case .nap: return .mint
        }
    }
}

extension SleepSource {
    var title: String {
        switch self {
        case .ring: return "من الخاتم"
        case .estimated: return "تقديري"
        case .manual: return "يدوي"
        }
    }
    var color: Color {
        switch self {
        case .ring: return .indigo
        case .estimated: return .orange
        case .manual: return .green
        }
    }
}

struct SourceBadge: View {
    let source: SleepSource
    var body: some View {
        Text(source.title)
            .font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(source.color.opacity(0.18), in: Capsule())
            .foregroundStyle(source.color)
    }
}

/// Moves one day at a time and never past today.
struct DayPicker: View {
    @Binding var day: Date
    private func move(_ n: Int) { day = Calendar.gregorian.date(byAdding: .day, value: n, to: day) ?? day }
    private var isToday: Bool { Calendar.gregorian.isDateInToday(day) }
    var body: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                .accessibilityLabel("اليوم السابق")
            Spacer()
            Text(isToday ? "اليوم" : Text24.day(day)).font(.headline)
            Spacer()
            Button { move(1) } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }
                .disabled(isToday)
                .accessibilityLabel("اليوم التالي")
        }
        .buttonStyle(.borderless)
    }
}
