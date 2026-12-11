// Extra widget styles, each its own entry in the widget gallery so the user picks one:
//   "AI Usage · Speedometer"  one gauge per limit window, needle at the share left
//   "AI Usage · Rings"        concentric rings, one per window, with a legend
// They share the data and timeline of LimitsWidget.swift.

import SwiftUI
import WidgetKit

// One limit window together with its provider, for layouts that flatten all providers.
struct Dial: Identifiable {
    let id: String
    let provider: String
    let icon: NSImage?
    let window: WWindow
    let stale: Bool
    let now: Date

    var reset: Date? { WData.date(window.resetsAt) }
    var expired: Bool { reset.map { $0 <= now } ?? false }
    var dim: Bool { stale || expired }
    var fraction: Double { max(0, min(1, window.remainingPercent / 100)) }
    var color: Color { dim ? .secondary : WData.color(window.remainingPercent) }
    var percentText: String { "\(dim ? "~" : "")\(Int(window.remainingPercent.rounded()))%" }

    static func all(_ entry: LimitsEntry) -> [Dial] {
        entry.rows.flatMap { row in
            row.windows.enumerated().map { i, w in
                Dial(id: "\(row.id)-\(i)", provider: row.name, icon: row.icon, window: w, stale: row.stale, now: entry.date)
            }
        }
    }
}

// "resets in 2 hr, 35 min" that keeps counting down on its own.
struct ResetText: View {
    let dial: Dial
    var body: some View {
        Group {
            if let r = dial.reset, !dial.expired { Text("resets in \(WData.duration(r.timeIntervalSince(dial.now)))") } else { Text(dial.expired ? "reset due" : "—") }
        }
        .font(.system(size: 9).monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: speedometer

// 240° dial: red (empty) to green (full) scale, needle at the share left, value in the gap at the bottom.
// Split into small pieces: one big body is too slow for some Swift compilers to type-check.
struct Speedometer: View {
    let dial: Dial
    var lineWidth: CGFloat = 7

    static let sweep = 240.0
    static let start = 150.0   // degrees clockwise from 3 o'clock: lower left
    static let scale = AngularGradient(colors: [.red, .orange, .yellow, .green], center: .center,
                                       startAngle: .degrees(0), endAngle: .degrees(sweep))

    var body: some View {
        GeometryReader { g in
            DialFace(dial: dial, lineWidth: lineWidth, size: g.size)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct DialFace: View {
    let dial: Dial
    let lineWidth: CGFloat
    let size: CGSize

    var side: CGFloat { min(size.width, size.height) }
    var r: CGFloat { side / 2 - lineWidth / 2 }
    var c: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    func point(_ degrees: Double, _ radius: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: c.x + CGFloat(cos(a)) * radius, y: c.y + CGFloat(sin(a)) * radius)
    }

    func arc(to fraction: Double, style: AnyShapeStyle) -> some View {
        let shape: some Shape = Circle().trim(from: 0, to: Speedometer.sweep / 360 * fraction)
        return shape
            .stroke(style, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(Speedometer.start))
            .frame(width: r * 2, height: r * 2)
            .position(c)
    }

    var track: some View {
        let style: AnyShapeStyle = dial.dim ? AnyShapeStyle(Color.secondary.opacity(0.25)) : AnyShapeStyle(Speedometer.scale.opacity(0.25))
        return arc(to: 1, style: style)
    }

    var fill: some View {
        let style: AnyShapeStyle = dial.dim ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Speedometer.scale)
        return arc(to: dial.fraction, style: style)
    }

    var ticks: some View {
        Path { p in
            for i in 0..<5 {
                let deg = Speedometer.start + Speedometer.sweep * Double(i) / 4
                p.move(to: point(deg, r - lineWidth))
                p.addLine(to: point(deg, r - lineWidth - 3))
            }
        }
        .stroke(Color.secondary.opacity(0.6), lineWidth: 1)
    }

    var needle: some View {
        let deg = Speedometer.start + Speedometer.sweep * dial.fraction
        let tip = point(deg, r - lineWidth - 4)
        let center = c
        return Path { p in
            p.move(to: center)
            p.addLine(to: tip)
        }
        .stroke(Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    var value: some View {
        let big: CGFloat = max(10, side * 0.2)
        let small: CGFloat = max(8, side * 0.11)
        return VStack(spacing: 0) {
            Text(dial.percentText)
                .font(.system(size: big, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(dial.color)
                .minimumScaleFactor(0.6)
            Text(dial.window.label)
                .font(.system(size: small, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .position(x: c.x, y: c.y + r * 0.62)
    }

    var body: some View {
        ZStack {
            track
            fill
            ticks
            needle
            Circle().fill(Color.primary).frame(width: 6, height: 6).position(c)
            value
        }
    }
}

struct DialCell: View {
    let dial: Dial
    var showProvider = true
    var providerLabel = true     // false: keep the row's height but leave the name out (same provider as the dial before)
    var body: some View {
        VStack(spacing: 2) {
            if showProvider {
                HStack(spacing: 3) {
                    if let icon = dial.icon { Image(nsImage: icon).resizable().frame(width: 11, height: 11) }
                    Text(dial.provider).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                }
                .opacity(providerLabel ? 1 : 0)
            }
            Speedometer(dial: dial)
            ResetText(dial: dial)
        }
    }
}

struct SpeedometerView: View {
    @Environment(\.widgetFamily) var envFamily
    let entry: LimitsEntry
    var forced: WidgetFamily? = nil   // for rendering previews outside WidgetKit
    var family: WidgetFamily { forced ?? envFamily }
    var body: some View {
        let dials = Dial.all(entry)
        Group {
            if dials.isEmpty {
                Text("No limits yet").font(.caption).foregroundStyle(.secondary)
            } else if family == .systemSmall {
                // The first provider's windows side by side (up to two).
                let first = Array(dials.filter { $0.provider == dials[0].provider }.prefix(2))
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        if let icon = first[0].icon { Image(nsImage: icon).resizable().frame(width: 12, height: 12) }
                        Text(first[0].provider).font(.caption.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) { ForEach(first) { DialCell(dial: $0, showProvider: false) } }
                    Spacer(minLength: 0)
                    SessionsLine(active: entry.active, waiting: entry.waiting)
                }
            } else if family == .systemMedium {
                VStack(spacing: 4) {
                    // Every window in one row (up to six: three providers with two windows each); dials shrink to fit.
                    let shown = Array(dials.prefix(6))
                    HStack(alignment: .top, spacing: shown.count > 4 ? 4 : 8) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, d in
                            DialCell(dial: d, providerLabel: i == 0 || shown[i - 1].provider != d.provider)
                        }
                    }
                    Spacer(minLength: 0)
                    SessionsLine(active: entry.active, waiting: entry.waiting)
                }
            } else {
                // Large: one row per provider (name, then its dials), up to three providers.
                let groups = Array(Dictionary(grouping: dials, by: \.provider).values
                    .sorted { a, b in dials.firstIndex { $0.id == a[0].id }! < dials.firstIndex { $0.id == b[0].id }! }
                    .prefix(3))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(groups, id: \.first!.id) { g in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                if let icon = g[0].icon { Image(nsImage: icon).resizable().frame(width: 12, height: 12) }
                                Text(g[0].provider).font(.caption.weight(.semibold))
                            }
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(g.prefix(3)) { DialCell(dial: $0, showProvider: false).frame(maxWidth: 96) }
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(maxHeight: .infinity)
                    }
                    SessionsLine(active: entry.active, waiting: entry.waiting)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: rings

struct RingsView: View {
    static let palette: [Color] = [Color(red: 0.98, green: 0.47, blue: 0.33), Color(red: 0.31, green: 0.76, blue: 0.97),
                                   Color(red: 0.70, green: 0.53, blue: 1.0), Color(red: 0.41, green: 0.94, blue: 0.68),
                                   Color(red: 1.0, green: 0.80, blue: 0.30), Color(red: 1.0, green: 0.45, blue: 0.70)]
    @Environment(\.widgetFamily) var envFamily
    let entry: LimitsEntry
    var forced: WidgetFamily? = nil   // for rendering previews outside WidgetKit
    var family: WidgetFamily { forced ?? envFamily }
    var body: some View {
        // Up to six rings (three providers with two windows each); thinner and closer once there are more than four.
        let dials = Array(Dial.all(entry).prefix(6))
        let hue = { (i: Int) -> Color in dials[i].dim ? .secondary : RingsView.palette[i % RingsView.palette.count] }
        let (step, width): (CGFloat, CGFloat) = dials.count > 4 ? (family == .systemSmall ? 7 : 9.5, family == .systemSmall ? 5 : 7) : (11, 8)
        let rings = ZStack {
            ForEach(Array(dials.enumerated()), id: \.offset) { i, d in
                let inset = CGFloat(i) * step
                Circle().stroke(hue(i).opacity(0.22), lineWidth: width).padding(inset + 4)
                Circle().trim(from: 0, to: d.fraction)
                    .stroke(hue(i), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(inset + 4)
            }
        }
        .aspectRatio(1, contentMode: .fit)

        let legend = VStack(alignment: .leading, spacing: family == .systemSmall ? 2 : dials.count > 4 ? 3 : 5) {
            ForEach(Array(dials.enumerated()), id: \.offset) { i, d in
                HStack(spacing: 4) {
                    Circle().fill(hue(i)).frame(width: 7, height: 7)
                    if family != .systemSmall, let icon = d.icon { Image(nsImage: icon).resizable().frame(width: 11, height: 11) }
                    Text(family == .systemSmall ? d.window.label : "\(d.provider) \(d.window.label)")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    Text(d.percentText).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(d.color)
                    if family != .systemSmall { Spacer(minLength: 2); ResetText(dial: d) }
                }
            }
        }

        Group {
            if dials.isEmpty {
                Text("No limits yet").font(.caption).foregroundStyle(.secondary)
            } else if family == .systemSmall {
                VStack(spacing: 6) {
                    HStack(spacing: 8) { rings; legend }
                    Spacer(minLength: 0)
                    SessionsLine(active: entry.active, waiting: entry.waiting)
                }
            } else {
                HStack(spacing: 14) {
                    rings
                    VStack(alignment: .leading, spacing: 6) {
                        legend
                        Spacer(minLength: 0)
                        SessionsLine(active: entry.active, waiting: entry.waiting)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: widgets

func widgetBackground<V: View>(_ v: V) -> some View {
    Group {
        if #available(macOS 14.0, *) { v.containerBackground(.fill.tertiary, for: .widget) } else { v.padding() }
    }
}

struct SpeedometerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AIUsageTrackerSpeedometer", provider: Provider()) { widgetBackground(SpeedometerView(entry: $0)) }
            .configurationDisplayName("AI Usage · Speedometer")
            .description("A gauge per limit window: how much is left and when it resets.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AIUsageTrackerRings", provider: Provider()) { widgetBackground(RingsView(entry: $0)) }
            .configurationDisplayName("AI Usage · Rings")
            .description("Concentric rings, one per limit window, with reset countdowns.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
