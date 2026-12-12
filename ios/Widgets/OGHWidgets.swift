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

    var isToday: Bool { d != nil && d == today }

    /// Today's habits: today's list, or tomorrow's list once midnight has passed.
    var todaysHabits: (day: String, items: [HabitItem])? {
        let t = localToday()
        if hlD == t, let hl { return (t, hl) }
        if hlTomD == t, let hlTom { return (t, hlTom) }
        return nil
    }
}

struct HabitItem: Codable, Hashable {
    var id: String
    var n: String
    var s: String?
    var v: Bool
}

func localToday() -> String {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_GB")
    f.timeZone = TimeZone(identifier: "Europe/London")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: .now)
}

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
        hlD: localToday())
}

// MARK: - Look (matches the app)

extension Color {
    static let oghLime = Color(red: 200/255, green: 244/255, blue: 60/255)
    static let oghMint = Color(red: 189/255, green: 239/255, blue: 216/255)
    static let oghSky = Color(red: 98/255, green: 182/255, blue: 236/255)
    static let oghPink = Color(red: 249/255, green: 203/255, blue: 228/255)
    static let oghInk = Color(red: 18/255, green: 19/255, blue: 16/255)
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
    case .steps: return .oghLime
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

struct WorkoutWidgetView: View {
    let entry: OGHEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        let d = entry.data ?? OGHData()
        let done = d.isToday && (d.wkToday ?? false)
        let wk = d.wkWeek ?? 0
        let next = d.next ?? "Push"
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(done ? "Done today ✓" : "Workout now").font(.system(size: 13, weight: .semibold))
                Spacer()
                if family != .systemSmall { Text("\(wk) of 3 this week").font(.system(size: 11, weight: .semibold)).opacity(0.6) }
            }
            Spacer(minLength: 0)
            Text(done ? "Nice work" : next).font(.system(size: family == .systemSmall ? 30 : 36, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
            Text(family == .systemSmall ? "\(wk) of 3 this week" : (done ? "\(wk) of 3 workouts this week" : (d.nextSub ?? "About 45 minutes with warm-up")))
                .font(.system(size: 12, weight: .medium)).opacity(0.7).lineLimit(1)
            Text(done ? "Open OGH" : "Start \(next)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.vertical, 7).padding(.horizontal, 14)
                .background(Capsule().fill(Color.oghInk))
                .padding(.top, 6)
        }
        .foregroundStyle(Color.oghInk)
    }
}

struct WorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OGHWorkout", provider: OGHProvider()) { entry in
            let d = entry.data ?? OGHData()
            let done = d.isToday && (d.wkToday ?? false)
            let key = (d.nextKey ?? "push").lowercased()
            WorkoutWidgetView(entry: entry)
                .containerBackground(Color.oghSky, for: .widget)
                .widgetURL(URL(string: done ? "ogh://home" : "ogh://start-\(key)"))
        }
        .configurationDisplayName("Workout")
        .description("Your next workout, one tap to start.")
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

// MARK: - Habits widget (tick boxes right on the Home Screen)

struct HabitRow: View {
    let item: HabitItem
    let day: String
    var body: some View {
        Button(intent: ToggleHabitIntent(habit: item.id, day: day, done: !item.v)) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(item.v ? Color.oghLime : Color.clear)
                    Circle().strokeBorder(Color.oghInk.opacity(item.v ? 0 : 0.35), lineWidth: 1.6)
                    if item.v { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)) }
                }
                .frame(width: 20, height: 20)
                Text(item.n)
                    .font(.system(size: 13, weight: .semibold))
                    .strikethrough(item.v, color: Color.oghInk.opacity(0.4))
                    .opacity(item.v ? 0.45 : 1)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct HabitsWidgetView: View {
    let entry: OGHEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        let today = entry.data?.todaysHabits
        let items = today?.items ?? []
        let done = items.filter(\.v).count
        let room = family == .systemSmall ? 3 : family == .systemMedium ? 6 : 12
        // Small shows what's left; bigger sizes keep the usual order, with what's left first if it doesn't all fit.
        let shown: [HabitItem] = family == .systemSmall ? Array(items.filter { !$0.v }.prefix(room))
            : items.count > room ? Array((items.filter { !$0.v } + items.filter(\.v)).prefix(room)) : items
        VStack(alignment: .leading, spacing: family == .systemLarge ? 9 : 7) {
            HStack {
                Text("Habits").font(.system(size: 13, weight: .semibold))
                Spacer()
                if !items.isEmpty { Text("\(done)/\(items.count)").font(.system(size: 13, weight: .bold)) }
            }
            if today == nil {
                Spacer(minLength: 0)
                Text("Open OGH to load today's habits").font(.system(size: 13, weight: .medium)).opacity(0.7)
                Spacer(minLength: 0)
            } else if items.isEmpty {
                Spacer(minLength: 0)
                Text("No habits today").font(.system(size: 13, weight: .medium)).opacity(0.7)
                Spacer(minLength: 0)
            } else if shown.isEmpty {
                Spacer(minLength: 0)
                Text("All done ✓").font(.system(size: 24, weight: .bold))
                Text("\(items.count) of \(items.count) today").font(.system(size: 12, weight: .medium)).opacity(0.7)
                Spacer(minLength: 0)
            } else if family == .systemMedium {
                let half = Int((Double(shown.count) / 2).rounded(.up))
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 7) { ForEach(Array(shown.prefix(half)), id: \.self) { HabitRow(item: $0, day: today!.day) } }
                    VStack(spacing: 7) { ForEach(Array(shown.dropFirst(half)), id: \.self) { HabitRow(item: $0, day: today!.day) } }
                }
                Spacer(minLength: 0)
            } else {
                ForEach(shown, id: \.self) { HabitRow(item: $0, day: today!.day) }
                Spacer(minLength: 0)
            }
            if !items.isEmpty { ProgressPill(value: Double(done) / Double(max(items.count, 1)), fill: .oghInk) }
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
        .description("Today's habits. Tap a circle to tick it off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct OGHWidgetBundle: WidgetBundle {
    var body: some Widget {
        HabitsWidget()
        StepsWidget()
        CaloriesWidget()
        ProteinWidget()
        FibreWidget()
        WorkoutWidget()
    }
}
