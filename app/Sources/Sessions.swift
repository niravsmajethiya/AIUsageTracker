// Sessions tile: how many Claude Code + Codex sessions are working and how many wait for you.
// Codex: ~/Library/Caches/touchbar-layers/codex-sessions.json, written every 2 s by
// scripts/codex-sessions.mjs (LaunchAgent com.touchbarlayers.codex-sessions); ignored when stale.
// Claude: ~/.claude/sessions/<pid>.json, which every running Claude Code process
// (Terminal and the Claude desktop app) keeps up to date. These files are internal to
// Claude Code, not a documented interface, so unknown fields or values are ignored.
//   status "busy"    → active (working on a turn)
//   status "waiting" → waiting for you (waitingFor: "permission prompt", "input needed", …)
//   status "idle"    → not counted
// Files of processes that have exited are skipped.

import AppKit

struct ClaudeSessionFile: Decodable {
    let pid: Int32?
    let kind: String?
    let status: String?
}

struct SessionCounts: Equatable {
    var active = 0
    var waiting = 0
}

enum ClaudeSessions {
    static let dir = Paths.home.appendingPathComponent(".claude/sessions", isDirectory: true)

    static func alive(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    static func load() -> SessionCounts {
        var c = SessionCounts()
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f),
                  let s = try? JSONDecoder().decode(ClaudeSessionFile.self, from: d),
                  let pid = s.pid, alive(pid), s.kind != "daemon" else { continue }
            switch s.status {
            case "busy": c.active += 1
            case "waiting": c.waiting += 1
            default: break
            }
        }
        let x = CodexSessions.load()
        c.active += x.active
        c.waiting += x.waiting
        return c
    }
}

struct CodexSessionsFile: Decodable {
    let active: Int?
    let waiting: Int?
    let updatedAt: String?
}

enum CodexSessions {
    static let file = Paths.quotaDir.appendingPathComponent("codex-sessions.json")

    static func load(now: Date = Date()) -> SessionCounts {
        guard let d = try? Data(contentsOf: file),
              let f = try? JSONDecoder().decode(CodexSessionsFile.self, from: d),
              let at = QuotaLogic.date(f.updatedAt), now.timeIntervalSince(at) < 15 else { return SessionCounts() }
        return SessionCounts(active: f.active ?? 0, waiting: f.waiting ?? 0)
    }
}

// «active 2   waiting 1»: grey caption + number, like the quota tile.
final class SessionsView: NSStackView {
    private let activeLabel = NSTextField(labelWithString: "active")
    private let activeCount = NSTextField(labelWithString: "–")
    private let waitLabel = NSTextField(labelWithString: "waiting")
    private let waitCount = NSTextField(labelWithString: "–")
    private var last: SessionCounts?

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 5
        alignment = .centerY
        for l in [activeLabel, waitLabel] {
            l.font = .systemFont(ofSize: 11, weight: .medium)
            l.textColor = NSColor(white: 1, alpha: 0.55)
        }
        for n in [activeCount, waitCount] {
            n.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        }
        [activeLabel, activeCount].forEach { addArrangedSubview($0) }
        setCustomSpacing(14, after: activeCount)
        [waitLabel, waitCount].forEach { addArrangedSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ c: SessionCounts) {
        guard c != last else { return }
        last = c
        let dim = NSColor(white: 1, alpha: 0.35)
        activeCount.stringValue = "\(c.active)"
        activeCount.textColor = c.active > 0 ? .systemGreen : dim
        waitCount.stringValue = "\(c.waiting)"
        // Orange as soon as anything waits for you.
        waitCount.textColor = c.waiting > 0 ? .systemOrange : dim
    }
}
