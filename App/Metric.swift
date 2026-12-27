import Foundation

enum Metric: String, CaseIterable, Identifiable {
    case heart, oxygen, pressure, hrv, stress, steps
    var id: String { rawValue }

    var title: String {
        switch self {
        case .heart: return "النبض"
        case .oxygen: return "أكسجين الدم"
        case .pressure: return "ضغط الدم"
        case .hrv: return "تقلب النبض HRV"
        case .stress: return "التوتر"
        case .steps: return "الخطوات"
        }
    }
    var unit: String {
        switch self {
        case .heart: return "نبضة/د"
        case .oxygen: return "%"
        case .pressure: return "mmHg"
        case .hrv: return "ms"
        case .stress: return "من 100"
        case .steps: return "خطوة"
        }
    }
    var icon: String {
        switch self {
        case .heart: return "heart.fill"
        case .oxygen: return "lungs.fill"
        case .pressure: return "gauge"
        case .hrv: return "waveform.path.ecg"
        case .stress: return "brain.head.profile"
        case .steps: return "figure.walk"
        }
    }
    /// The matching reading that can be started by hand.
    var live: LiveKind? {
        switch self {
        case .heart: return .heart
        case .oxygen: return .oxygen
        case .pressure: return .pressure
        case .hrv: return .hrv
        case .stress: return .stress
        case .steps: return nil
        }
    }
    var note: String {
        switch self {
        case .heart: return "القياس من الخاتم للمتابعة الشخصية، مو للتشخيص."
        case .oxygen: return "حركة اليد وبرودتها تأثر على القياس. لو عندك ضيق نفس، لا تعتمد على الخاتم وراجع دكتور."
        case .pressure: return "الخاتم يخمّن الضغط من الضوء وما يقيسه فعليًا. لا تغيّر دواء ولا تطمّن نفسك بناءً عليه. استخدم جهاز ضغط بسوار."
        case .hrv: return "الرقم زي ما أرسله الخاتم، وما تأكدنا من دقته. بعض خواتم R99 ما تدعمه."
        case .stress: return "رقم يحسبه الخاتم من النبض، وما يقيس نفسيتك. بعض خواتم R99 ما تدعمه."
        case .steps: return "الخطوات والمسافة والسعرات تقديرات من حركة الخاتم."
        }
    }
}
