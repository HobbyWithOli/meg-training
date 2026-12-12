import WidgetKit
import SwiftUI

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

    var isToday: Bool { d != nil && d == today }
}

struct OGHEntry: TimelineEntry {
    let date: Date
    let data: OGHData?
}

enum OGHServer {
    static var widgetID: String { Bundle.main.object(forInfoDictionaryKey: "OGHWidgetID") as? String ?? "" }
    static var base: String { Bundle.main.object(forInfoDictionaryKey: "OGHServer") as? String ?? "" }
    static let cacheKey = "ogh.widget.cache"

    static func fetch() async -> OGHData? {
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
            let entry = OGHEntry(date: .now, data: await OGHServer.fetch())
            // Ask for the next refresh in 10 minutes; iPhone decides the exact time.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(10 * 60))))
        }
    }
}

extension OGHData {
    static let sample = OGHData(d: "x", today: "x", steps: 12487, liveSteps: 12487, stepsGoal: 15000, kcal: 1322, kcalGoal: 1750, p: 96, pGoal: 130, fib: 18, fibGoal: 30, wkWeek: 1, wkToday: false, next: "Pull", nextKey: "pull", nextSub: "Back and biceps")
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
                if family != .systemSmall { Text("OGH").font(.system(size: 11, weight: .bold)).opacity(0.55) }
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

    var body: some View {
        let d = entry.data ?? OGHData()
        let today = d.isToday
        switch metric {
        case .steps:
            let v = d.liveSteps ?? (today ? (d.steps ?? 0) : 0), g = d.stepsGoal ?? 15000
            MetricView(label: "Steps", value: fmt(v), unit: "", sub: "of \(fmt(g))", progress: v / max(g, 1))
        case .calories:
            let v = today ? (d.kcal ?? 0) : 0, g = d.kcalGoal ?? 1750
            MetricView(label: "Calories", value: fmt(v), unit: " kcal", sub: v > g ? "\(fmt(v - g)) over \(fmt(g))" : "\(fmt(g - v)) left of \(fmt(g))", progress: v / max(g, 1), fill: .oghSky)
        case .protein:
            let v = today ? (d.p ?? 0) : 0, g = d.pGoal ?? 130
            MetricView(label: "Protein", value: fmt(v), unit: " g", sub: v >= g ? "Target hit ✓" : "\(fmt(g - v)) g to go of \(fmt(g))", progress: v / max(g, 1))
        case .fibre:
            let v = today ? (d.fib ?? 0) : 0, g = d.fibGoal ?? 30
            MetricView(label: "Fibre", value: fmt(v), unit: " g", sub: v >= g ? "Target hit ✓" : "\(fmt(g - v)) g to go of \(fmt(g))", progress: v / max(g, 1))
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
struct CaloriesWidget: Widget {
    var body: some WidgetConfiguration { MetricConfig(kind: "OGHCalories", metric: .calories, name: "Calories", summary: "Calories eaten today.").body }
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

@main
struct OGHWidgetBundle: WidgetBundle {
    var body: some Widget {
        StepsWidget()
        CaloriesWidget()
        ProteinWidget()
        FibreWidget()
        WorkoutWidget()
    }
}
