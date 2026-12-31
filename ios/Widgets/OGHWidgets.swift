import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Data from the OGH server (same summary the app sends after every change)

struct OGHData: Codable {
    var d: String?
    var today: String?
    var steps: Double?
    var liveSteps: Double?
    var stepsGoal: Double?
    var kcal: Double?
    var kcalGoal: Double?
    var p: Double?
    var pGoal: Double?
    var fib: Double?
    var fibGoal: Double?
    var wkWeek: Int?
    var wkToday: Bool?
    var next: String?
    var nextKey: String?
    var nextSub: String?
    var hl: [HabitItem]?
    var hlD: String?
    var hlTom: [HabitItem]?
    var hlTomD: String?
    var hw: HabitWeek?
    var wp: [WeekPlan]?
    var subs: [String: String]?
    var names: [String: String]?
    var wkDone: [String]?

    var isToday: Bool { d != nil && d == localToday() }

    /// This week's habits. If a new week has started since OGH last synced, start it fresh.
    var thisWeek: HabitWeek? {
        guard let hw else { return nil }
        if hw.wk == OGHDay.monday { return hw }
        return HabitWeek(wk: OGHDay.monday, it: hw.it.map { var x = $0; x.dn = Array(repeating: false, count: 7); x.sc = Array(repeating: true, count: 7); return x })
    }

    /// Today's planned workout key ("push"), "rest" on a planned day off, or nil if no plan this week.
    var plannedToday: String? {
        guard let p = wp?.first(where: { $0.wk == OGHDay.monday }) else { return nil }
        return p.d[String(OGHDay.weekday0)] ?? "rest"
    }

    /// Today's habits: today's list, or tomorrow's list once midnight has passed.
    var todaysHabits: (day: String, items: [HabitItem])? {
        let t = localToday()
        if hlD == t, let hl { return (t, hl) }
        if hlTomD == t, let hlTom { return (t, hlTom) }
        return nil
    }
}

struct WeekHabit: Codable, Hashable {
    var id: String
    var n: String
    var e: String?
    var c: String?
    var f: String?
    var dn: [Bool]
    var sc: [Bool]
}

struct HabitWeek: Codable {
    var wk: String
    var it: [WeekHabit]
}

struct WeekPlan: Codable {
    var wk: String
    var d: [String: String]
}

enum OGHDay {
    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London") ?? .current
        return c
    }
    /// 0 = Sunday … 6 = Saturday
    static var weekday0: Int { cal.component(.weekday, from: .now) - 1 }
    /// 0 = Monday … 6 = Sunday
    static var index: Int { (weekday0 + 6) % 7 }
    static var monday: String { key(cal.date(byAdding: .day, value: -index, to: .now) ?? .now) }
    static func key(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    static var weekLabel: String {
        let start = cal.date(byAdding: .day, value: -index, to: .now) ?? .now
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? .now
        let d = DateFormatter(); d.locale = Locale(identifier: "en_GB"); d.timeZone = cal.timeZone
        d.dateFormat = "d"; let a = d.string(from: start)
        d.dateFormat = "d MMM"; let b = d.string(from: end)
        let sameMonth = cal.component(.month, from: start) == cal.component(.month, from: end)
        if !sameMonth { d.dateFormat = "d MMM"; return "\(d.string(from: start)) – \(b)" }
        return "\(a) – \(b)"
    }
}

extension Color {
    init(hex: String?, fallback: Color = .oghLime) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { self = fallback; return }
        self = Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

struct HabitItem: Codable, Hashable {
    var id: String
    var n: String
    var s: String?
    var v: Bool
}

func localToday() -> String { OGHDay.key(.now) }

struct OGHEntry: TimelineEntry {
    let date: Date
    let data: OGHData?
}

enum OGHServer {
    static var widgetID: String { Bundle.main.object(forInfoDictionaryKey: "OGHWidgetID") as? String ?? "" }
    static var base: String { Bundle.main.object(forInfoDictionaryKey: "OGHServer") as? String ?? "" }
    static let cacheKey = "ogh.widget.cache"
    static let skipKey = "ogh.widget.skipUntil"
    static let pendingKey = "ogh.widget.pendingTicks"

    /// After a tap in a widget, show the saved copy for a moment instead of re-downloading.
    static func holdCache(seconds: Double = 20) {
        UserDefaults.standard.set(Date.now.addingTimeInterval(seconds).timeIntervalSince1970, forKey: skipKey)
    }
    static var holding: Bool { UserDefaults.standard.double(forKey: skipKey) > Date.now.timeIntervalSince1970 }

    /// Tick a habit in the saved copy straight away, so the widget updates instantly.
    static func markLocal(habit: String, day: String, done: Bool) {
        guard var d = cached() else { return }
        if d.hlD != day, d.hlTomD == day { d.hl = d.hlTom; d.hlD = day }
        if d.hlD == day, let i = d.hl?.firstIndex(where: { $0.id == habit }) { d.hl?[i].v = done }
        if day == localToday(), var w = d.thisWeek, let i = w.it.firstIndex(where: { $0.id == habit }) {
            w.it[i].dn[OGHDay.index] = done
            d.hw = w
        }
        if let raw = try? JSONEncoder().encode(d) { UserDefaults.standard.set(raw, forKey: cacheKey) }
    }

    /// Send a tick to the server. If the phone is offline, keep it and try again later.
    static func tick(habit: String, day: String, done: Bool) async {
        var pending = (UserDefaults.standard.array(forKey: pendingKey) as? [[String: Any]]) ?? []
        pending.removeAll { ($0["h"] as? String) == habit && ($0["d"] as? String) == day }
        pending.append(["h": habit, "d": day, "v": done])
        UserDefaults.standard.set(pending, forKey: pendingKey)
        await flush()
    }

    static func flush() async {
        let pending = (UserDefaults.standard.array(forKey: pendingKey) as? [[String: Any]]) ?? []
        guard !pending.isEmpty, let url = URL(string: "\(base)/tick") else { return }
        var left: [[String: Any]] = []
        for t in pending {
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.setValue("OGH-Widget/1.0", forHTTPHeaderField: "User-Agent")
            var body = t; body["id"] = widgetID
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let ok = ((try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse)?.statusCode == 200
            if !ok { left.append(t) }
        }
        UserDefaults.standard.set(left, forKey: pendingKey)
    }

    static func fetch() async -> OGHData? {
        await flush()
        guard let url = URL(string: "\(base)/widget?id=\(widgetID)") else { return cached() }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("OGH-Widget/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (raw, _) = try await URLSession.shared.data(for: req)
            let decoded = try JSONDecoder().decode(OGHData.self, from: raw)
            UserDefaults.standard.set(raw, forKey: cacheKey)
            return decoded
        } catch {
            return cached()
        }
    }

    static func cached() -> OGHData? {
        guard let raw = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(OGHData.self, from: raw)
    }
}

struct OGHProvider: TimelineProvider {
    func placeholder(in context: Context) -> OGHEntry { OGHEntry(date: .now, data: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (OGHEntry) -> Void) {
        if context.isPreview { completion(OGHEntry(date: .now, data: .sample)); return }
        Task { completion(OGHEntry(date: .now, data: await OGHServer.fetch() ?? OGHServer.cached())) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<OGHEntry>) -> Void) {
        Task {
            let data = OGHServer.holding ? OGHServer.cached() : await OGHServer.fetch()
            let entry = OGHEntry(date: .now, data: data)
            // Ask for the next refresh in 10 minutes; iPhone decides the exact time.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(10 * 60))))
        }
    }
}

extension OGHData {
    static let sample = OGHData(d: "x", today: "x", steps: 12487, liveSteps: 12487, stepsGoal: 15000, kcal: 1322, kcalGoal: 1750, p: 96, pGoal: 130, fib: 18, fibGoal: 30, wkWeek: 1, wkToday: false, next: "Pull", nextKey: "pull", nextSub: "Back and biceps",
        hl: [HabitItem(id: "a", n: "Make bed", v: true), HabitItem(id: "b", n: "Stretch", v: true), HabitItem(id: "c", n: "Read 10 pages", v: false), HabitItem(id: "d", n: "Skincare", v: false), HabitItem(id: "e", n: "Vitamins", v: false), HabitItem(id: "f", n: "No phone in bed", v: false)],
        hlD: localToday(),
        hw: HabitWeek(wk: OGHDay.monday, it: [
            WeekHabit(id: "a", n: "Drink water", e: "💧", c: "#62b6ec", f: "Every day", dn: [true, true, false, true, false, false, false], sc: Array(repeating: true, count: 7)),
            WeekHabit(id: "b", n: "Meditate", e: "🧘", c: "#b9a7f5", f: "Every day", dn: [true, true, true, false, false, false, false], sc: Array(repeating: true, count: 7)),
            WeekHabit(id: "c", n: "Read 10 pages", e: "📖", c: "#ffa45c", f: "Every day", dn: [true, true, true, true, false, false, false], sc: Array(repeating: true, count: 7)),
            WeekHabit(id: "d", n: "Make the bed", e: "🛏️", c: "#f6a5cf", f: "Weekdays", dn: [true, false, true, false, false, false, false], sc: [true, true, true, true, true, false, false])]))
}

// MARK: - Look (matches the app)

extension Color {
    static let oghLime = Color(red: 200/255, green: 244/255, blue: 60/255)
    static let oghMint = Color(red: 189/255, green: 239/255, blue: 216/255)
    static let oghSky = Color(red: 98/255, green: 182/255, blue: 236/255)
    static let oghPink = Color(red: 249/255, green: 203/255, blue: 228/255)
    static let oghInk = Color(red: 18/255, green: 19/255, blue: 16/255)
    static let oghStepsBlue = Color(red: 150/255, green: 179/255, blue: 210/255) // #96b3d2
}

func fmt(_ v: Double?) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.maximumFractionDigits = 0
    f.locale = Locale(identifier: "en_GB")
    return f.string(from: NSNumber(value: (v ?? 0).rounded())) ?? "0"
}

struct ProgressPill: View {
    let value: Double
    var fill: Color = .oghInk
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.oghInk.opacity(0.14))
                Capsule().fill(fill).frame(width: max(8, min(1, max(0, value)) * g.size.width))
            }
        }
        .frame(height: 8)
    }
}

struct MetricView: View {
    let label: String
    var hideBadge = false
    let value: String
    let unit: String
    let sub: String
    let progress: Double
    var fill: Color = .oghInk
    @Environment(\.widgetFamily) var family

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.system(size: 13, weight: .semibold))
                Spacer()
                if family != .systemSmall && !hideBadge { Text("OGH").font(.system(size: 11, weight: .bold)).opacity(0.55) }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: family == .systemSmall ? 30 : 36, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
                if !unit.isEmpty { Text(unit).font(.system(size: 13, weight: .medium)).opacity(0.7) }
            }
            Text(sub).font(.system(size: 12, weight: .medium)).opacity(0.7).lineLimit(1).minimumScaleFactor(0.7)
            ProgressPill(value: progress, fill: fill).padding(.top, 6)
        }
        .foregroundStyle(Color.oghInk)
    }
}

// MARK: - Widgets

enum Metric { case steps, calories, protein, fibre }

struct MetricWidgetView: View {
    let entry: OGHEntry
    let metric: Metric
    var hideBadge = false

    var body: some View {
        let d = entry.data ?? OGHData()
        let today = d.isToday
        switch metric {
        case .steps:
            let v = d.liveSteps ?? (today ? (d.steps ?? 0) : 0), g = d.stepsGoal ?? 15000
            MetricView(label: "Steps", hideBadge: hideBadge, value: fmt(v), unit: "", sub: "of \(fmt(g))", progress: v / max(g, 1))
        case .calories:
            let v = today ? (d.kcal ?? 0) : 0, g = d.kcalGoal ?? 1750
            MetricView(label: "Calories", hideBadge: hideBadge, value: fmt(v), unit: " kcal", sub: v > g ? "\(fmt(v - g)) over \(fmt(g))" : "\(fmt(g - v)) left of \(fmt(g))", progress: v / max(g, 1), fill: .oghSky)
        case .protein:
            let v = today ? (d.p ?? 0) : 0, g = d.pGoal ?? 130
            MetricView(label: "Protein", hideBadge: hideBadge, value: fmt(v), unit: " g", sub: v >= g ? "Target hit ✓" : "\(fmt(g - v)) g to go of \(fmt(g))", progress: v / max(g, 1))
        case .fibre:
            let v = today ? (d.fib ?? 0) : 0, g = d.fibGoal ?? 30
            MetricView(label: "Fibre", hideBadge: hideBadge, value: fmt(v), unit: " g", sub: v >= g ? "Target hit ✓" : "\(fmt(g - v)) g to go of \(fmt(g))", progress: v / max(g, 1))
        }
    }
}

func bgColor(_ metric: Metric) -> Color {
    switch metric {
    case .steps: return .oghStepsBlue
    case .calories: return .white
    case .protein: return .oghPink
    case .fibre: return .oghMint
    }
}

struct MetricConfig {
    let kind: String
    let metric: Metric
    let name: String
    let summary: String

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: OGHProvider()) { entry in
            MetricWidgetView(entry: entry, metric: metric)
                .containerBackground(bgColor(metric), for: .widget)
                .widgetURL(URL(string: metric == .steps ? "ogh://home" : "ogh://food"))
        }
        .configurationDisplayName(name)
        .description(summary)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct StepsWidget: Widget {
    var body: some WidgetConfiguration { MetricConfig(kind: "OGHSteps", metric: .steps, name: "Steps", summary: "Today's steps from Oura.").body }
}
struct ProteinWidget: Widget {
    var body: some WidgetConfiguration { MetricConfig(kind: "OGHProtein", metric: .protein, name: "Protein", summary: "Protein eaten today.").body }
}
struct FibreWidget: Widget {
    var body: some WidgetConfiguration { MetricConfig(kind: "OGHFibre", metric: .fibre, name: "Fibre", summary: "Fibre eaten today.").body }
}

let restLines = [
    "Recovery is where the strength gets built. Get your steps in.",
    "Easy one today: steps, water, a good stretch.",
    "Muscles grow on rest days. You earned this one.",
    "Showing up tomorrow starts with resting well today.",
    "Keep moving, keep it gentle.",
    "Consistency beats intensity. Today is part of the plan.",
    "Hydrate, stretch, sleep well. Back at it next session."
]

struct WorkoutInfo {
    enum Mode { case train, rest, done }
    let mode: Mode
    let key: String
    let name: String
    let sub: String
    let planned: Bool

    init(_ d: OGHData) {
        let plan = d.plannedToday
        let doneToday = d.isToday && (d.wkToday ?? false)
        planned = plan != nil
        if let plan, plan != "rest" {
            key = plan
        } else {
            key = (d.nextKey ?? "push").lowercased()
        }
        name = d.names?[key] ?? (plan != nil && plan != "rest" ? key.capitalized : (d.next ?? "Push"))
        let fallback = ["push": "Chest, shoulders, triceps", "pull": "Back and biceps", "legs": "Glutes, hamstrings, quads"]
        let fromNext: String? = key == (d.nextKey ?? "").lowercased() ? d.nextSub : nil
        let s1: String? = d.subs?[key] ?? fromNext
        sub = s1 ?? fallback[key] ?? "About 45 minutes with warm-up"
        mode = doneToday ? .done : (plan == "rest" ? .rest : .train)
    }
}

struct WorkoutWidgetView: View {
    let entry: OGHEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        let d = entry.data ?? OGHData()
        let w = WorkoutInfo(d)
        let wk = d.wkWeek ?? 0
        let small = family == .systemSmall
        let line = restLines[(Calendar.current.ordinality(of: .day, in: .year, for: .now) ?? 0) % restLines.count]
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(w.mode == .done ? "Done today ✓" : w.mode == .rest ? "No workout today" : (w.planned ? "Today" : "Workout now"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !small { Text("\(wk) of 3 this week").font(.system(size: 11, weight: .semibold)).opacity(0.6) }
            }
            Spacer(minLength: 0)
            Text(w.mode == .done ? "Nice work" : w.mode == .rest ? "Rest day" : w.name)
                .font(.system(size: small ? 30 : 36, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
            Group {
                switch w.mode {
                case .rest: Text(line).lineLimit(small ? 3 : 2)
                case .done: Text("\(wk) of 3 workouts this week").lineLimit(1)
                case .train: Text(small ? "\(wk) of 3 this week" : w.sub).lineLimit(1)
                }
            }
            .font(.system(size: 12, weight: .medium)).opacity(0.75).minimumScaleFactor(0.8)
            if w.mode == .train {
                Text("Start \(w.name)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.vertical, 7).padding(.horizontal, 14)
                    .background(Capsule().fill(Color.oghInk))
                    .padding(.top, 6)
            }
        }
        .foregroundStyle(Color.oghInk)
    }
}

struct WorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OGHWorkout", provider: OGHProvider()) { entry in
            let w = WorkoutInfo(entry.data ?? OGHData())
            WorkoutWidgetView(entry: entry)
                .containerBackground(w.mode == .rest ? Color.oghMint : Color.oghSky, for: .widget)
                .widgetURL(URL(string: w.mode == .train ? "ogh://start-\(w.key)" : "ogh://home"))
        }
        .configurationDisplayName("Workout")
        .description("Today's workout from your weekly plan, one tap to start.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Taps inside widgets

struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Tick habit"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Habit") var habit: String
    @Parameter(title: "Day") var day: String
    @Parameter(title: "Done") var done: Bool

    init() {}
    init(habit: String, day: String, done: Bool) {
        self.habit = habit; self.day = day; self.done = done
    }

    func perform() async throws -> some IntentResult {
        OGHServer.markLocal(habit: habit, day: day, done: done)
        OGHServer.holdCache()
        await OGHServer.tick(habit: habit, day: day, done: done)
        return .result()
    }
}

enum FoodPage {
    static let key = "ogh.widget.foodPage"
    static var current: Int { UserDefaults.standard.integer(forKey: key) % 3 }
    static let metrics: [Metric] = [.calories, .protein, .fibre]
}

struct NextFoodPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Next page"
    static var isDiscoverable: Bool = false
    init() {}
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set((FoodPage.current + 1) % 3, forKey: FoodPage.key)
        OGHServer.holdCache(seconds: 8)
        return .result()
    }
}

// MARK: - Calories widget (tap the dots for protein and fibre)

struct PageDots: View {
    let page: Int
    var body: some View {
        Button(intent: NextFoodPageIntent()) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Color.oghInk.opacity(i == page ? 0.9 : 0.25)).frame(width: 7, height: 7)
                }
            }
            .padding(.vertical, 7).padding(.horizontal, 9)
            .background(Capsule().fill(Color.oghInk.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FoodWidgetView: View {
    let entry: OGHEntry
    var body: some View {
        let page = FoodPage.current
        ZStack(alignment: .topTrailing) {
            MetricWidgetView(entry: entry, metric: FoodPage.metrics[page], hideBadge: true)
            PageDots(page: page).offset(x: 6, y: -6)
        }
    }
}

struct CaloriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OGHCalories", provider: OGHProvider()) { entry in
            FoodWidgetView(entry: entry)
                .containerBackground(bgColor(FoodPage.metrics[FoodPage.current]), for: .widget)
                .widgetURL(URL(string: "ogh://food"))
        }
        .configurationDisplayName("Calories")
        .description("Calories today. Tap the dots to flip to protein and fibre.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Habits widget (week view, tap a row to tick today)

struct WeekDots: View {
    let h: WeekHabit
    let size: CGFloat
    let gap: CGFloat
    var body: some View {
        let col = Color(hex: h.c)
        let t = OGHDay.index
        HStack(spacing: gap) {
            ForEach(0..<7, id: \.self) { i in
                let done = h.dn.indices.contains(i) && h.dn[i]
                let prev = i > 0 && h.dn[i - 1]
                let next = i < 6 && h.dn[i + 1]
                let sched = h.sc.indices.contains(i) ? h.sc[i] : true
                ZStack {
                    if done {
                        HStack(spacing: 0) {
                            Rectangle().fill(prev ? col : .clear)
                            Rectangle().fill(next ? col : .clear)
                        }
                        .frame(width: size + gap, height: size)
                        Circle().fill(col)
                        Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(Color.oghInk)
                    } else if i == t {
                        Circle().fill(col.opacity(0.18))
                        Circle().strokeBorder(col, lineWidth: 2)
                    } else {
                        Circle().fill(Color.oghInk.opacity(i > t ? 0.06 : (sched ? 0.12 : 0.05)))
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }
}

struct WeekLetters: View {
    let size: CGFloat
    let gap: CGFloat
    var body: some View {
        HStack(spacing: gap) {
            ForEach(0..<7, id: \.self) { i in
                Text(["M", "T", "W", "T", "F", "S", "S"][i])
                    .font(.system(size: 11, weight: i == OGHDay.index ? .heavy : .semibold))
                    .opacity(i == OGHDay.index ? 1 : 0.45)
                    .frame(width: size)
            }
        }
    }
}

struct WeekHabitRow: View {
    let h: WeekHabit
    let size: CGFloat
    let gap: CGFloat
    var body: some View {
        let doneToday = h.dn[OGHDay.index]
        Button(intent: ToggleHabitIntent(habit: h.id, day: localToday(), done: !doneToday)) {
            HStack(spacing: 6) {
                Text(h.e ?? "✨").font(.system(size: size * 0.95))
                Text(h.n).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                WeekDots(h: h, size: size, gap: gap)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TodayHabitRow: View {
    let h: WeekHabit
    var body: some View {
        let done = h.dn[OGHDay.index]
        let col = Color(hex: h.c)
        Button(intent: ToggleHabitIntent(habit: h.id, day: localToday(), done: !done)) {
            HStack(spacing: 6) {
                Text(h.e ?? "✨").font(.system(size: 15))
                Text(h.n).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .opacity(done ? 0.45 : 1)
                Spacer(minLength: 2)
                ZStack {
                    Circle().fill(done ? col : col.opacity(0.18))
                    if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)) } else { Circle().strokeBorder(col, lineWidth: 2) }
                }
                .frame(width: 20, height: 20)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct HabitsWidgetView: View {
    let entry: OGHEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        let week = entry.data?.thisWeek
        let t = OGHDay.index
        let all = week?.it ?? []
        let today = all.filter { $0.sc.indices.contains(t) ? ($0.sc[t] || $0.dn[t]) : true }
        let done = today.filter { $0.dn[t] }.count
        let size: CGFloat = family == .systemLarge ? 20 : 16
        let gap: CGFloat = family == .systemLarge ? 6 : 4
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 7) {
            if family == .systemSmall {
                HStack {
                    Text("Habits").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if !today.isEmpty { Text("\(done)/\(today.count)").font(.system(size: 13, weight: .bold)) }
                }
            } else {
                HStack(spacing: 6) {
                    Text(OGHDay.weekLabel).font(.system(size: 12, weight: .semibold)).opacity(0.6)
                    Spacer()
                    WeekLetters(size: size, gap: gap)
                }
            }
            if week == nil {
                Spacer(minLength: 0)
                Text("Open OGH to load your habits").font(.system(size: 13, weight: .medium)).opacity(0.7)
                Spacer(minLength: 0)
            } else if today.isEmpty && family == .systemSmall {
                Spacer(minLength: 0)
                Text("Nothing today").font(.system(size: 13, weight: .medium)).opacity(0.7)
                Spacer(minLength: 0)
            } else if family == .systemSmall {
                let left = today.filter { !$0.dn[t] }
                if left.isEmpty {
                    Spacer(minLength: 0)
                    Text("All done ✓").font(.system(size: 22, weight: .bold))
                    Spacer(minLength: 0)
                } else {
                    ForEach(Array(left.prefix(4)), id: \.self) { TodayHabitRow(h: $0) }
                    Spacer(minLength: 0)
                }
            } else {
                // Today's habits first, then the rest of the week's.
                let rows = today + all.filter { x in !today.contains(where: { $0.id == x.id }) }
                ForEach(Array(rows.prefix(family == .systemLarge ? 10 : 4)), id: \.self) { WeekHabitRow(h: $0, size: size, gap: gap) }
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(Color.oghInk)
    }
}

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OGHHabits", provider: OGHProvider()) { entry in
            HabitsWidgetView(entry: entry)
                .containerBackground(Color.white, for: .widget)
                .widgetURL(URL(string: "ogh://habits"))
        }
        .configurationDisplayName("Habits")
        .description("Your habits this week. Tap one to tick it off for today.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct OGHWidgetBundle: WidgetBundle {
    var body: some Widget {
        StepsWidget()
        WorkoutWidget()
    }
}
