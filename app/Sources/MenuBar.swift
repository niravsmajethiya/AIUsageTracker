// Usage limits in the macOS menu bar (next to the clock), from the same quota.json as the Touch Bar.
// Shows the providers of the AI layer (the profile with the "sessions" tile), each with its own icon:
//   [Claude] 89% 63%  [Codex] 99%  ⏳1
// The dropdown lists every window with its reset time, plus active / waiting sessions.
// Turn it off with "menuBar": { "enabled": false } in settings.json.

import AppKit

struct MenuBarProvider {
    let provider: String
    let name: String
    let icon: NSImage?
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
            out.append(MenuBarProvider(provider: p, name: names[p] ?? lastIcon?.label ?? p.capitalized, icon: lastIcon.flatMap(icon)))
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
    static func title(_ providers: [MenuBarProvider], cache: QuotaCache?, sessions: SessionCounts, now: Date = Date()) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let out = NSMutableAttributedString()
        func text(_ s: String, _ c: NSColor = .labelColor) {
            out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c, .baselineOffset: 0]))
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
                text("\(p.name) ", .secondaryLabelColor)
            }
            let prov = cache?.providers?[p.provider]
            let wins = prov?.windows ?? []
            if wins.isEmpty { text("N/A", .secondaryLabelColor); continue }
            let stale = QuotaLogic.isStale(prov, now: now)
            for (j, w) in wins.enumerated() {
                if j > 0 { text(" ") }
                let expired = QuotaLogic.date(w.resetsAt).map { $0 <= now } ?? false
                let dim = stale || expired
                text("\(dim ? "~" : "")\(Int(w.remainingPercent.rounded()))%", dim ? .secondaryLabelColor : menuColor(w.remainingPercent))
            }
        }
        if sessions.waiting > 0 { text("  ⏳\(sessions.waiting)", .systemOrange) }
        if out.length == 0 { text("AI") }
        return out
    }

    // Plenty left reads as normal menu bar text; only getting low is colored (green is hard to read on a light bar).
    static func menuColor(_ remaining: Double) -> NSColor {
        remaining > 60 ? .labelColor : QuotaLogic.color(remaining: remaining)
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
