// Extra widget styles, each its own entry in the widget gallery so the user picks one:
//   "AI Limits · Speedometer"  one gauge per limit window, needle at the share left
//   "AI Limits · Rings"        concentric rings, one per window, with a legend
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
struct Speedometer: View {
    let dial: Dial
    var lineWidth: CGFloat = 7

    static let sweep = 240.0
    static let start = 150.0   // degrees clockwise from 3 o'clock: lower left
    static let scale = AngularGradient(colors: [.red, .orange, .yellow, .green], center: .center,
                                       startAngle: .degrees(0), endAngle: .degrees(sweep))

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            let r = side / 2 - lineWidth / 2
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let needleAngle = Angle.degrees(Self.start + Self.sweep * dial.fraction)
            ZStack {
                // Faint full scale, then the filled part up to the needle.
                Circle().trim(from: 0, to: Self.sweep / 360)
                    .stroke(dial.dim ? AnyShapeStyle(Color.secondary.opacity(0.25)) : AnyShapeStyle(Self.scale.opacity(0.25)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(Self.start))
                    .frame(width: r * 2, height: r * 2)
                Circle().trim(from: 0, to: Self.sweep / 360 * dial.fraction)
                    .stroke(dial.dim ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Self.scale),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(Self.start))
                    .frame(width: r * 2, height: r * 2)
                // Ticks at 0, 25, 50, 75, 100 %.
                ForEach(0..<5) { i in
                    let a = Angle.degrees(Self.start + Self.sweep * Double(i) / 4).radians
                    Path { p in
                        p.move(to: CGPoint(x: c.x + cos(a) * (r - lineWidth), y: c.y + sin(a) * (r - lineWidth)))
                        p.addLine(to: CGPoint(x: c.x + cos(a) * (r - lineWidth - 3), y: c.y + sin(a) * (r - lineWidth - 3)))
                    }
                    .stroke(Color.secondary.opacity(0.6), lineWidth: 1)
                }
                // Needle and hub.
                Path { p in
                    let a = needleAngle.radians
                    p.move(to: c)
                    p.addLine(to: CGPoint(x: c.x + cos(a) * (r - lineWidth - 4), y: c.y + sin(a) * (r - lineWidth - 4)))
                }
                .stroke(Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                Circle().fill(Color.primary).frame(width: 6, height: 6).position(c)
                // Value in the open bottom of the dial.
                VStack(spacing: 0) {
                    Text(dial.percentText)
                        .font(.system(size: max(10, side * 0.2), weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(dial.color)
                        .minimumScaleFactor(0.6)
                    Text(dial.window.label)
                        .font(.system(size: max(8, side * 0.11), weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .position(x: c.x, y: c.y + r * 0.62)
            }
        }
        .aspectRatio(1, contentMode: .fit)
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
                    let shown = Array(dials.prefix(4))
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, d in
                            DialCell(dial: d, providerLabel: i == 0 || shown[i - 1].provider != d.provider)
                        }
                    }
                    Spacer(minLength: 0)
                    SessionsLine(active: entry.active, waiting: entry.waiting)
                }
            } else {
                // Large: two dials per row, each with its provider's name.
                let shown = Array(dials.prefix(6))
                VStack(spacing: 10) {
                    ForEach(0..<((shown.count + 1) / 2), id: \.self) { r in
                        HStack(alignment: .top, spacing: 16) {
                            DialCell(dial: shown[r * 2])
                            if r * 2 + 1 < shown.count { DialCell(dial: shown[r * 2 + 1]) } else { Color.clear }
                        }
                    }
                    Spacer(minLength: 0)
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
                                   Color(red: 0.70, green: 0.53, blue: 1.0), Color(red: 0.41, green: 0.94, blue: 0.68)]
    @Environment(\.widgetFamily) var envFamily
    let entry: LimitsEntry
    var forced: WidgetFamily? = nil   // for rendering previews outside WidgetKit
    var family: WidgetFamily { forced ?? envFamily }
    var body: some View {
        let dials = Array(Dial.all(entry).prefix(4))
        let hue = { (i: Int) -> Color in dials[i].dim ? .secondary : RingsView.palette[i % RingsView.palette.count] }
        let rings = ZStack {
            ForEach(Array(dials.enumerated()), id: \.offset) { i, d in
                let inset = CGFloat(i) * 11
                Circle().stroke(hue(i).opacity(0.22), lineWidth: 8).padding(inset + 4)
                Circle().trim(from: 0, to: d.fraction)
                    .stroke(hue(i), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(inset + 4)
            }
        }
        .aspectRatio(1, contentMode: .fit)

        let legend = VStack(alignment: .leading, spacing: family == .systemSmall ? 2 : 5) {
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
        StaticConfiguration(kind: "AILimitsSpeedometer", provider: Provider()) { widgetBackground(SpeedometerView(entry: $0)) }
            .configurationDisplayName("AI Limits · Speedometer")
            .description("A gauge per limit window: how much is left and when it resets.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AILimitsRings", provider: Provider()) { widgetBackground(RingsView(entry: $0)) }
            .configurationDisplayName("AI Limits · Rings")
            .description("Concentric rings, one per limit window, with reset countdowns.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
