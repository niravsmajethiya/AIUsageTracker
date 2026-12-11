// Usage limits in the macOS menu bar (next to the clock), from the same quota.json as the Touch Bar.
// Shows the providers of the AI layer (the profile with the "sessions" tile), each with its own icon:
//   [Claude] 5h 89% 2h35m  7d 63% 4d1h  [Codex] 30d 99% 29d23h  ⏳1
// The dropdown lists every window with its reset time, plus active / waiting sessions.
// Turn it off with "menuBar": { "enabled": false } in settings.json.

import AppKit
import WidgetKit

struct MenuBarProvider {
    let provider: String
    let name: String
    let icon: NSImage?
    let app: String?     // the provider's app, if its tile has one (the widget shows its icon)
    var symbol: String? = nil   // else the tile's SF Symbol and its color ("r,g,b,a"), for the widget too
    var color: String? = nil
}

enum MenuBarLimits {
    static func enabledInSettings() -> Bool {
        let url = Paths.support.appendingPathComponent("settings.json")
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let mb = o["menuBar"] as? [String: Any] else { return true }
        return mb["enabled"] as? Bool ?? true
    }

    static let names = ["claude": "Claude", "codex": "Codex", "gemini": "Gemini"]

    // Providers in layout order, each with the icon of the appIcon tile in front of it.
    static func providers(in profile: ProfileConfig?) -> [MenuBarProvider] {
        var out: [MenuBarProvider] = []
        var lastIcon: ItemConfig?
        for item in profile?.items ?? [] {
            if item.type == "appIcon" { lastIcon = item; continue }
            guard item.type == "quota", let p = item.provider else { continue }
            out.append(MenuBarProvider(provider: p, name: names[p] ?? lastIcon?.label ?? p.capitalized, icon: lastIcon.flatMap(icon),
                                       app: lastIcon?.app, symbol: lastIcon?.symbol, color: lastIcon?.color))
            lastIcon = nil
        }
        return out
    }

    // 16 pt icon: the app's icon if it is installed, else the tile's SF Symbol in its color.
    static func icon(_ cfg: ItemConfig) -> NSImage? {
        let side: CGFloat = 16
        if let app = cfg.app, FileManager.default.fileExists(atPath: app) {
            let img = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: app).resolvingSymlinksInPath().path)
            return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in img.draw(in: r); return true }
        }
        guard let name = cfg.symbol,
              let sym = NSImage(systemSymbolName: name, accessibilityDescription: cfg.label)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) else { return nil }
        let tint = color(cfg.color)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let s = sym.size
            let rect = NSRect(x: (r.width - s.width) / 2, y: (r.height - s.height) / 2, width: s.width, height: s.height)
            sym.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    // The text in the menu bar.
    // dark: the menu bar is drawn dark (dark mode or a dark wallpaper behind a translucent bar).
    // Solid white/black text: the system's semi-transparent "secondary" colors vanish over colorful wallpapers.
    static func title(_ providers: [MenuBarProvider], cache: QuotaCache?, sessions: SessionCounts, dark: Bool, now: Date = Date()) -> NSAttributedString {
        let primary: NSColor = dark ? .white : .black
        let secondary = primary.withAlphaComponent(0.8)
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let out = NSMutableAttributedString()
        func text(_ s: String, _ c: NSColor? = nil) {
            let c = c ?? primary
            out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c, .baselineOffset: 0]))
        }
        let smallFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        func small(_ s: String) {
            out.append(NSAttributedString(string: s, attributes: [.font: smallFont, .foregroundColor: secondary, .baselineOffset: 0.5]))
        }
        for (i, p) in providers.enumerated() {
            if i > 0 { text("  ") }
            if let img = p.icon {
                let a = NSTextAttachment()
                a.image = img
                a.bounds = NSRect(x: 0, y: -3, width: 16, height: 16)
                out.append(NSAttributedString(attachment: a))
                text(" ")
            } else {
                text("\(p.name) ", secondary)
            }
            let prov = cache?.providers?[p.provider]
            let wins = prov?.windows ?? []
            if wins.isEmpty { text("N/A", secondary); continue }
            let stale = QuotaLogic.isStale(prov, now: now)
            for (j, w) in wins.enumerated() {
                if j > 0 { text("  ") }
                let reset = QuotaLogic.date(w.resetsAt)
                let expired = reset.map { $0 <= now } ?? false
                let dim = stale || expired
                // "5h 88% 2h35m": window, % left, time until it resets.
                small("\(w.label) ")
                text("\(dim ? "~" : "")\(Int(w.remainingPercent.rounded()))%", dim ? secondary : menuColor(w.remainingPercent, primary: primary, dark: dark))
                if let reset, !expired { small(" " + QuotaLogic.duration(reset.timeIntervalSince(now)).replacingOccurrences(of: " ", with: "")) }
            }
        }
        if sessions.waiting > 0 { text("  ⏳\(sessions.waiting)", dark ? .systemOrange : (NSColor.systemOrange.blended(withFraction: 0.35, of: .black) ?? .systemOrange)) }
        if out.length == 0 { text("AI") }
        return out
    }

    // Plenty left reads as normal menu bar text; only getting low is colored (green is hard to read on a light bar).
    // On a light bar the warning colors are darkened so they stay readable.
    static func menuColor(_ remaining: Double, primary: NSColor, dark: Bool) -> NSColor {
        if remaining > 60 { return primary }
        let c = QuotaLogic.color(remaining: remaining)
        return dark ? c : (c.blended(withFraction: 0.35, of: .black) ?? c)
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    // Dropdown rows (disabled items: information only).
    static func menuItems(_ providers: [MenuBarProvider], cache: QuotaCache?, sessions: SessionCounts, now: Date = Date()) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        func info(_ s: String, image: NSImage? = nil, bold: Bool = false) {
            let it = NSMenuItem(title: s, action: nil, keyEquivalent: "")
            if bold { it.attributedTitle = NSAttributedString(string: s, attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)]) }
            it.image = image
            it.isEnabled = false
            items.append(it)
        }
        for p in providers {
            info(p.name, image: p.icon, bold: true)
            let prov = cache?.providers?[p.provider]
            let wins = prov?.windows ?? []
            if wins.isEmpty { info("    No data yet\(prov?.error.map { " (\($0))" } ?? "")") ; continue }
            let stale = QuotaLogic.isStale(prov, now: now)
            for w in wins {
                let reset = QuotaLogic.date(w.resetsAt)
                let when = reset.map { $0 <= now ? "reset time passed" : "resets in \(QuotaLogic.duration($0.timeIntervalSince(now))) (\(clock.string(from: $0)))" } ?? ""
                info("    \(w.label)   \(Int(w.remainingPercent.rounded()))% left   \(when)")
            }
            if stale, let f = QuotaLogic.date(prov?.fetchedAt) {
                info("    Last updated \(QuotaLogic.duration(now.timeIntervalSince(f))) ago")
            }
        }
        if !providers.isEmpty { items.append(.separator()) }
        info("Active sessions: \(sessions.active)")
        info("Waiting for you: \(sessions.waiting)")
        return items
    }
}

// State for the Notification Centre widget (app/Widget): which providers to show and the session counts.
// Written to ~/Library/Caches/aiusagetracker/widget.json, the one folder the sandboxed widget may read.
enum WidgetState {
    private static var last = ""
    static func write(_ providers: [MenuBarProvider], sessions: SessionCounts) {
        let list = providers.map { p -> [String: Any] in
            var d: [String: Any] = ["provider": p.provider, "name": p.name]
            if let a = p.app { d["app"] = a }
            if let s = p.symbol { d["symbol"] = s }
            if let c = p.color { d["color"] = c }
            return d
        }
        let obj: [String: Any] = ["providers": list, "active": sessions.active, "waiting": sessions.waiting]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8), s != last else { return }
        last = s
        let url = Paths.quota.deletingLastPathComponent().appendingPathComponent("widget.json")
        try? data.write(to: url, options: .atomic)
        reload()
    }

    static func reload() {
        if #available(macOS 13.0, *) { WidgetCenter.shared.reloadAllTimelines() }
    }
}
