// Notification Centre / desktop widget: AI usage limits and sessions.
// A sandboxed WidgetKit extension inside AIUsageTracker.app (Contents/PlugIns/LimitsWidget.appex).
// It only reads files written by the collector and the app (read-only sandbox exceptions in
// app/Widget/LimitsWidget.entitlements):
//   ~/Library/Caches/aiusagetracker/quota.json      limits
//   ~/Library/Caches/aiusagetracker/widget.json     providers to show + session counts (written by the app)
// The app asks WidgetKit to reload when either changes; the timeline also refreshes every 15 minutes.

import SwiftUI
import WidgetKit
import AppKit

// MARK: data

struct WWindow: Decodable {
    let label: String
    let remainingPercent: Double
    let resetsAt: String?
}

struct WProvider: Decodable {
    let windows: [WWindow]?
    let fetchedAt: String?
}

struct WQuota: Decodable {
    let providers: [String: WProvider]?
}

struct WState: Decodable {
    struct P: Decodable {
        let provider: String; let name: String; let app: String?
        var symbol: String? = nil; var color: String? = nil   // fallback icon when the app isn't installed
    }
    let providers: [P]
    let active: Int
    let waiting: Int
}

enum WData {
    // The real home folder (inside the sandbox NSHomeDirectory() points into the container).
    static let home: String = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }()
    static let cache = URL(fileURLWithPath: home).appendingPathComponent("Library/Caches/aiusagetracker")

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } }

    static func load<T: Decodable>(_ name: String, _ t: T.Type) -> T? {
        guard let d = try? Data(contentsOf: cache.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func color(_ r: Double) -> Color {
        if r > 60 { return .green }
        if r >= 30 { return .yellow }
        if r >= 10 { return .orange }
        return .red
    }

    // "2h 35m", "4d 1h", "12m".
    static func duration(_ t: TimeInterval) -> String {
        let total = max(0, Int((t / 60).rounded(.up)))
        let d = total / 1440, h = (total % 1440) / 60, m = total % 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }

    // The provider's app icon; without the app, its tile's SF Symbol drawn in the tile's color ("r,g,b,a").
    static func icon(_ app: String?, symbol: String? = nil, color: String? = nil) -> NSImage? {
        if let app, FileManager.default.fileExists(atPath: app) { return NSWorkspace.shared.icon(forFile: app) }
        guard let symbol, let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 28, weight: .semibold)) else { return nil }
        let c = (color ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let tint = c.count >= 3 ? NSColor(srgbRed: c[0] / 255, green: c[1] / 255, blue: c[2] / 255, alpha: 1) : .white
        let side = max(sym.size.width, sym.size.height)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let rect = NSRect(x: (side - sym.size.width) / 2, y: (side - sym.size.height) / 2, width: sym.size.width, height: sym.size.height)
            sym.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

struct Row: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let windows: [WWindow]
    let stale: Bool
}

struct LimitsEntry: TimelineEntry {
    let date: Date
    let rows: [Row]
    let active: Int
    let waiting: Int
}

// MARK: timeline

struct Provider: TimelineProvider {
    func entry(at now: Date = Date()) -> LimitsEntry {
        let quota = WData.load("quota.json", WQuota.self)
        let state = WData.load("widget.json", WState.self)
        let list = state?.providers ?? [WState.P(provider: "claude", name: "Claude", app: "/Applications/Claude.app")]
        let rows = list.map { p -> Row in
            let prov = quota?.providers?[p.provider]
            let fetched = WData.date(prov?.fetchedAt)
            return Row(id: p.provider, name: p.name, icon: WData.icon(p.app, symbol: p.symbol, color: p.color), windows: prov?.windows ?? [],
                       stale: fetched.map { now.timeIntervalSince($0) > 30 * 60 } ?? true)
        }
        return LimitsEntry(date: now, rows: rows, active: state?.active ?? 0, waiting: state?.waiting ?? 0)
    }

    func placeholder(in context: Context) -> LimitsEntry {
        LimitsEntry(date: Date(), rows: [Row(id: "claude", name: "Claude", icon: nil,
            windows: [WWindow(label: "5h", remainingPercent: 88, resetsAt: nil), WWindow(label: "7d", remainingPercent: 63, resetsAt: nil)],
            stale: false)], active: 1, waiting: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (LimitsEntry) -> Void) { completion(entry()) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LimitsEntry>) -> Void) {
        // One entry per minute for the next 15 minutes, so "resets in 2h 35m" counts down; then reload the data.
        let now = Date()
        let start = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        let entries = (0..<15).map { entry(at: $0 == 0 ? now : start.addingTimeInterval(Double($0) * 60)) }
        completion(Timeline(entries: entries, policy: .after(start.addingTimeInterval(15 * 60))))
    }
}

// MARK: views

struct Bar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color).frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: 5)
    }
}

struct WindowView: View {
    let w: WWindow
    let stale: Bool
    let now: Date
    var body: some View {
        let reset = WData.date(w.resetsAt)
        let expired = reset.map { $0 <= now } ?? false
        let dim = stale || expired
        let c = dim ? Color.secondary : WData.color(w.remainingPercent)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(w.label).font(.caption2).foregroundStyle(.secondary)
                Text("\(dim ? "~" : "")\(Int(w.remainingPercent.rounded()))%")
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(c)
            }
            Bar(fraction: w.remainingPercent / 100, color: c)
            Group {
                if let reset, !expired {
                    Text("resets in \(WData.duration(reset.timeIntervalSince(now)))")
                } else {
                    Text(expired ? "reset time passed" : " ")
                }
            }
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct ProviderView: View {
    let row: Row
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                }
                Text(row.name).font(.caption.weight(.semibold))
            }
            if row.windows.isEmpty {
                Text("N/A").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(row.windows.enumerated()), id: \.offset) { _, w in
                        WindowView(w: w, stale: row.stale, now: now)
                    }
                }
            }
        }
    }
}

// Medium widget with three or more providers: one line each (icon, name, then every window with a thin bar),
// so all of them fit. `columns` keeps the windows of every line aligned.
struct CompactProviderRow: View {
    let row: Row
    let now: Date
    let columns: Int
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 4) {
                if let icon = row.icon { Image(nsImage: icon).resizable().frame(width: 13, height: 13) }
                Text(row.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 66, alignment: .leading)
            if row.windows.isEmpty {
                Text("N/A").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(0..<columns, id: \.self) { i in
                    if i < row.windows.count { CompactWindow(w: row.windows[i], stale: row.stale, now: now) }
                    else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }
}

struct CompactWindow: View {
    let w: WWindow
    let stale: Bool
    let now: Date
    var body: some View {
        let reset = WData.date(w.resetsAt)
        let expired = reset.map { $0 <= now } ?? false
        let dim = stale || expired
        let c = dim ? Color.secondary : WData.color(w.remainingPercent)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(w.label).font(.caption2).foregroundStyle(.secondary)
                Text("\(dim ? "~" : "")\(Int(w.remainingPercent.rounded()))%")
                    .font(.system(.callout, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(c)
                Spacer(minLength: 2)
                if let reset, !expired {
                    Text(WData.duration(reset.timeIntervalSince(now))).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Bar(fraction: w.remainingPercent / 100, color: c)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SessionsLine: View {
    let active: Int
    let waiting: Int
    var body: some View {
        HStack(spacing: 10) {
            Label { Text("\(active) active") } icon: { Circle().fill(active > 0 ? Color.green : Color.secondary).frame(width: 6, height: 6) }
            Label { Text("\(waiting) waiting") } icon: { Circle().fill(waiting > 0 ? Color.orange : Color.secondary).frame(width: 6, height: 6) }
                .foregroundStyle(waiting > 0 ? Color.orange : Color.primary)
        }
        .font(.caption2.weight(.medium).monospacedDigit())
    }
}

struct LimitsView: View {
    @Environment(\.widgetFamily) var envFamily
    let entry: LimitsEntry
    var forced: WidgetFamily? = nil   // for rendering previews outside WidgetKit
    var family: WidgetFamily { forced ?? envFamily }
    var body: some View {
        let rows = family == .systemSmall ? Array(entry.rows.prefix(2)) : entry.rows
        let compact = family == .systemMedium && rows.count > 2
        let columns = rows.map(\.windows.count).max() ?? 1
        VStack(alignment: .leading, spacing: compact ? 9 : family == .systemSmall ? 6 : 8) {
            if compact {
                ForEach(rows) { CompactProviderRow(row: $0, now: entry.date, columns: columns) }
            } else {
                ForEach(rows) { ProviderView(row: $0, now: entry.date) }
            }
            Spacer(minLength: 0)
            SessionsLine(active: entry.active, waiting: entry.waiting)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LimitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AIUsageTracker", provider: Provider()) { entry in
            if #available(macOS 14.0, *) {
                LimitsView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
            } else {
                LimitsView(entry: entry).padding()
            }
        }
        .configurationDisplayName("AI Usage · Bars")
        .description("Claude, Codex and Gemini usage left, reset times, and active / waiting sessions.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// Every style is a separate gallery entry; the user picks one (or several).
#if !WIDGET_PREVIEW
@main
#endif
struct LimitsWidgetBundle: WidgetBundle {
    var body: some Widget {
        LimitsWidget()
        SpeedometerWidget()
        RingsWidget()
    }
}
