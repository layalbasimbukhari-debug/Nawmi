import Foundation

/// General averages for healthy adults. They are for comparison only and are not targets or a diagnosis.
enum SleepReference {
    struct Row: Identifiable {
        let stage: SleepStage
        let name: String
        let typicalPercent: Int
        let about: String
        var id: Int { stage.rawValue }
    }
    /// N1 (5%) and N2 (45%) are shown together because the ring reports both as "light".
    static let rows = [
        Row(stage: .light, name: "خفيف", typicalPercent: 50,
            about: "مرحلتين مع بعض: N1 (حوالي 5%) وN2 (حوالي 45%). النبض وحرارة الجسم ينزلون، وتصحى منه بسهولة نسبيًا."),
        Row(stage: .deep, name: "عميق", typicalPercent: 25,
            about: "مرحلة N3. أصعب مرحلة تصحى منها، وفيها الجسم يصلّح أنسجته. تقل طبيعيًا مع العمر."),
        Row(stage: .rem, name: "حالم (REM)", typicalPercent: 25,
            about: "أغلب الأحلام فيها. نشاط الدماغ يشبه الصحيان، وعضلات الجسم مرتخية."),
    ]
    struct Source: Identifiable {
        let title: String
        let url: URL
        var id: String { title }
    }
    static let sources = [
        Source(title: "StatPearls (NCBI): Physiology, Sleep Stages، نسب المراحل وطول الدورة",
               url: URL(string: "https://www.ncbi.nlm.nih.gov/books/NBK526132/")!),
        Source(title: "ورقة لجمعية أبحاث النوم (PMC7368340)، توصية 7 ساعات أو أكثر لعمر 18 إلى 60",
               url: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC7368340")!),
        Source(title: "Chinoy وآخرون، مجلة Sleep (PMC8120339)، مقارنة 7 أجهزة بفحص النوم المخبري",
               url: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC8120339")!),
    ]
}
