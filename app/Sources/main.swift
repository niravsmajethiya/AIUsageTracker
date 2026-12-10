// aiusagetracker: menu bar limits, widget data and (on Macs that have one) the Touch Bar.
// Draws the selected profile over the system Touch Bar. The Native profile removes
// our bar, and the Touch Bar goes back to the system and the active app.
// On a Mac without a Touch Bar (see TouchBarHardware) nothing of the Touch Bar is touched.
//
// The profile is changed externally: aiusage-switch.sh writes state.json and posts the Darwin notification
// com.aiusagetracker.profile-changed. Fn is handled by macOS itself (Quick Actions).

import AppKit
import notify

// Item wrapper: tap and long press from the configuration.
final class TapView: NSView {
    let onTap: ActionConfig?
    let onLong: ActionConfig?

    init(content: NSView, onTap: ActionConfig?, onLong: ActionConfig?) {
        self.onTap = onTap
        self.onLong = onLong
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 30),
        ])
        if onTap != nil {
            let g = NSClickGestureRecognizer(target: self, action: #selector(tap))
            g.allowedTouchTypes = .direct
            addGestureRecognizer(g)
        }
        if onLong != nil {
            let g = NSPressGestureRecognizer(target: self, action: #selector(long(_:)))
            g.allowedTouchTypes = .direct
            g.minimumPressDuration = 0.6
            addGestureRecognizer(g)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func tap() { Actions.run(onTap) }
    @objc func long(_ g: NSPressGestureRecognizer) { if g.state == .began { Actions.run(onLong) } }
}

final class App: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    static let trayId = "com.aiusagetracker.tray"
    let notifyName = "com.aiusagetracker.profile-changed"
    let placement = Int(ProcessInfo.processInfo.environment["AIUSAGE_PLACEMENT"] ?? "") ?? 1

    var config = Config(defaultProfile: "a", profiles: [])
    var active = "a"      // profile on screen right now
    var manual = "a"      // profile chosen with Fn / the menu; shown outside the apps in appProfiles
    var waiting = 0       // AI sessions waiting for the user; while > 0 the AI profile is shown in every app
    var bar: NSTouchBar?
    var trayItem: NSCustomTouchBarItem?
    var statusItem: NSStatusItem?
    var sessions = SessionCounts()     // last counts, for the menu bar
    // No Touch Bar (or no private API to draw on it): the menu bar and the widget are the whole app.
    let touchBar = TouchBarHardware.present && PrivateTB.available
    lazy var menuBarLimits = !touchBar || MenuBarLimits.enabledInSettings()
    var notifyToken: Int32 = 0
    var quotaViews: [QuotaView] = []
    var valueViews: [ValueView] = []
    var clockViews: [ClockView] = []
    var vpnViews: [VPNView] = []
    var batteryViews: [BatteryView] = []
    var diskViews: [DiskView] = []
    var weatherIcons: [WeatherIconView] = []
    var sessionViews: [SessionsView] = []
    var sessionsTick: Timer?
    var fastTick: Timer?
    var location: LocationTracker?
    var quotaWatch: DispatchSourceFileSystemObject?
    var tick: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        if !touchBar {
            log(TouchBarHardware.present ? "private Touch Bar API not available: menu bar and widget only"
                                         : "no Touch Bar on this Mac: menu bar and widget only")
        }
        loadConfig()
        manual = readState() ?? config.defaultProfile
        active = resolved()
        setupStatusItem()
        if touchBar { setupTray() }

        notify_register_dispatch(notifyName, &notifyToken, DispatchQueue.main) { [weak self] _ in self?.reloadState() }
        NotificationCenter.default.addObserver(forName: .aiusageSwitchProfile, object: nil, queue: .main) { [weak self] n in
            guard let self, let id = n.object as? String else { return }
            self.select(id)
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.didWakeNotification, object: nil)
        // After sleep, request fresh data right away so the old values do not turn grey.
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Actions.run(ActionConfig(action: "refreshQuota", app: nil, url: nil, profile: nil))
        }
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        watchQuota()
        // Claude Code sessions: once a second (Claude Code rewrites its status files in place, so a folder watch misses changes).
        sessionsTick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshSessions() }
        // Every 30 s recompute "time until reset" and staleness (no redraw if nothing changed).
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refreshQuota(); self?.refreshMonitorData() }
        // Time, VPN, battery: every 5 s.
        fastTick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshLocal() }
        if touchBar {
            ensureFnSelectorInAllModes()
            // The location is only for the Touch Bar weather tile.
            if LocationTracker.enabledInSettings() { location = LocationTracker(); location?.start() }
        }

        apply()
        log("started, profile=\(active)")
    }

    // MARK: config and state

    func loadConfig() {
        do {
            config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: Paths.config))
        } catch {
            log("config load failed: \(error.localizedDescription); using built-in")
            config = Config(defaultProfile: "a", profiles: [
                ProfileConfig(id: "native", name: "Native", native: true, systemMode: nil, items: nil),
            ])
        }
    }

    func profile(_ id: String) -> ProfileConfig? { config.profiles.first { $0.id == id } }

    func readState() -> String? {
        guard let d = try? Data(contentsOf: Paths.state),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let p = o["activeProfile"] as? String, profile(p) != nil else { return nil }
        return p
    }

    func writeState() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let o: [String: Any] = ["activeProfile": active, "restoreLastProfileOnStartup": true]
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]) {
            try? d.write(to: Paths.state, options: .atomic)
        }
    }

    // A profile picked with Fn is shown right away and stays until the next app switch.
    func reloadState() {
        loadConfig()
        manual = readState() ?? manual
        active = manual
        log("switch request -> \(active)")
        apply()
    }

    func select(_ id: String) {
        guard profile(id) != nil else { return }
        manual = id
        active = id
        writeState()
        apply()
    }

    // MARK: profile by active app

    func autoProfile(for bundleId: String?) -> String? {
        guard let bundleId, let id = config.appProfiles?[bundleId], profile(id) != nil else { return nil }
        return id
    }

    // The profile with the sessions counter (the AI layer).
    var sessionsProfile: String? { config.profiles.first { $0.items?.contains { $0.type == "sessions" } == true }?.id }

    // Which profile belongs on screen for the app in front.
    func resolved() -> String {
        // An AI session waits for an answer: show the AI layer whatever app is in front, so the user notices.
        if waiting > 0, let id = sessionsProfile { return id }
        if let id = autoProfile(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) { return id }
        // The Fn choice is itself an app-only profile (e.g. AI): outside that app show the stock Touch Bar.
        if config.appProfiles?.values.contains(manual) == true, profile("native") != nil { return "native" }
        return manual
    }

    @objc func frontAppChanged() {
        let id = resolved()
        guard id != active else { return }
        log("front app \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") -> \(id)")
        active = id
        apply()
    }

    @objc func reapply() {
        log("reapply (\(active))")
        apply()
    }

    // MARK: rendering

    func apply() {
        if let old = bar { PrivateTB.dismiss(old); bar = nil }
        quotaViews = []; valueViews = []; clockViews = []; vpnViews = []; batteryViews = []; diskViews = []; weatherIcons = []; sessionViews = []
        updateStatusMenu()
        guard touchBar else { return }
        let p = profile(active)
        setSystemMode(p?.native == true ? (p?.systemMode ?? "app") : "app")
        guard let p, p.native != true else {
            PrivateTB.setControlStripPresence(App.trayId, false)
            return
        }
        let b = NSTouchBar()
        b.delegate = self
        // The flexibleSpace type is the system flexible spacer: it spreads groups to the edges and center.
        // Skip icons of apps not installed on this Mac (the default layout is shared by everyone).
        b.defaultItemIdentifiers = (p.items ?? []).enumerated().compactMap { i, it in
            // Missing app: skip the icon, unless a label is set to show in its place (e.g. "Codex" before Codex is installed).
            if it.type == "appIcon", let app = it.app, !FileManager.default.fileExists(atPath: app), it.label == nil { return nil }
            return it.type == "flexibleSpace" ? .flexibleSpace : NSTouchBarItem.Identifier("aiusage.\(p.id).\(i)")
        }
        bar = b
        PrivateTB.setControlStripPresence(App.trayId, true)
        PrivateTB.present(b, placement: placement, trayId: App.trayId)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard let p = profile(active), let idx = id.rawValue.split(separator: ".").last.flatMap({ Int($0) }),
              let items = p.items, idx < items.count else { return nil }
        let cfg = items[idx]
        let content: NSView
        var width = cfg.width
        switch cfg.type ?? "text" {
        case "appIcon" where cfg.symbol != nil && (cfg.app.map({ !FileManager.default.fileExists(atPath: $0) }) ?? true):
            // No app bundle (e.g. a CLI-only tool): an SF Symbol in the given color, centered like an app icon.
            let iv = NSImageView()
            // The Touch Bar ignores contentTintColor, so the color is drawn into the image.
            if let sym = NSImage(systemSymbolName: cfg.symbol!, accessibilityDescription: cfg.label)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .semibold)) {
                let tint = color(cfg.color)
                iv.image = NSImage(size: sym.size, flipped: false) { rect in
                    sym.draw(in: rect)
                    tint.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
            }
            iv.translatesAutoresizingMaskIntoConstraints = false
            let box = NSView()
            box.addSubview(iv)
            iv.centerXAnchor.constraint(equalTo: box.centerXAnchor).isActive = true
            iv.centerYAnchor.constraint(equalTo: box.centerYAnchor).isActive = true
            box.heightAnchor.constraint(equalToConstant: 30).isActive = true
            if cfg.width == nil { box.widthAnchor.constraint(equalToConstant: 30).isActive = true }
            content = box
        case "appIcon" where cfg.app.map({ !FileManager.default.fileExists(atPath: $0) }) ?? false:
            let label = NSTextField(labelWithString: cfg.label ?? "")
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            label.textColor = NSColor(white: 1, alpha: 0.75)
            content = label
            width = nil  // the width is meant for the icon; let the text size itself
        case "appIcon":
            // With a set width: the icon is full Touch Bar height (30 pt), centered in its cell; wider cells space icons further apart.
            let side: CGFloat = cfg.width != nil ? 30 : 26
            let iv = NSImageView()
            if let path = cfg.app { iv.image = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path) } // without the alias badge
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.widthAnchor.constraint(equalToConstant: side).isActive = true
            iv.heightAnchor.constraint(equalToConstant: side).isActive = true
            if cfg.width != nil {
                let box = NSView()
                box.addSubview(iv)
                iv.centerXAnchor.constraint(equalTo: box.centerXAnchor).isActive = true
                iv.centerYAnchor.constraint(equalTo: box.centerYAnchor).isActive = true
                box.heightAnchor.constraint(equalToConstant: 30).isActive = true
                content = box
            } else {
                content = iv
            }
        case "quota":
            let qv = QuotaView(provider: cfg.provider ?? "", compact: cfg.compact ?? false)
            qv.update(QuotaLogic.load())
            quotaViews.append(qv)
            content = qv
        case "value":
            let v = ValueView(label: cfg.label ?? "", source: cfg.source ?? "", format: cfg.format ?? "rate")
            v.update(MonitorData.load())
            valueViews.append(v)
            content = v
        case "weatherIcon":
            let w = WeatherIconView(); w.update(MonitorData.load()); weatherIcons.append(w); content = w
        case "clock":
            let c = ClockView(); c.update(); clockViews.append(c); content = c
        case "vpn":
            let v = VPNView(); v.update(on: VPNState.isOn()); vpnViews.append(v); content = v
        case "disk":
            let dv = DiskView(); dv.update(); diskViews.append(dv); content = dv
        case "battery":
            let b = BatteryView(); b.update(); batteryViews.append(b); content = b
        case "sessions":
            let sv = SessionsView(); sv.update(ClaudeSessions.load()); sessionViews.append(sv); content = sv
        default:
            let label = NSTextField(labelWithString: cfg.text ?? "")
            label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
            label.textColor = color(cfg.color)
            content = label
        }
        if let w = width { content.widthAnchor.constraint(equalToConstant: w).isActive = true }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = TapView(content: content, onTap: cfg.onTap, onLong: cfg.onLongPress)
        return item
    }

    // MARK: limit data

    private var quotaStamp: Date?
    func refreshQuota() {
        let cache = QuotaLogic.load()
        quotaViews.forEach { $0.update(cache) }
        updateStatusTitle(cache)
        // New limits on disk: let the widget redraw.
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Paths.quota.path))?[.modificationDate] as? Date
        if stamp != quotaStamp { quotaStamp = stamp; WidgetState.reload() }
    }

    func refreshMonitorData() {
        guard !valueViews.isEmpty || !weatherIcons.isEmpty else { return }
        let d = MonitorData.load()
        valueViews.forEach { $0.update(d) }
        weatherIcons.forEach { $0.update(d) }
    }

    func refreshLocal() {
        clockViews.forEach { $0.update() }
        batteryViews.forEach { $0.update() }
        diskViews.forEach { $0.update() }
        if !vpnViews.isEmpty {
            let on = VPNState.isOn()
            vpnViews.forEach { $0.update(on: on) }
        }
    }

    func refreshSessions() {
        let c = ClaudeSessions.load()
        sessionViews.forEach { $0.update(c) }
        if c != sessions { sessions = c; updateStatusTitle(); WidgetState.write(menuBarProviders, sessions: c) }
        guard c.waiting != waiting else { return }
        waiting = c.waiting
        let id = resolved()
        guard id != active else { return }
        log("waiting \(waiting) -> \(id)")
        active = id
        apply()
    }

    // MARK: standard Touch Bar modes (System profile = expanded Control Strip)

    static let tbDomain = "com.apple.touchbar.agent" as CFString

    func setSystemMode(_ mode: String) {
        guard touchBar else { return }
        let cur = CFPreferencesCopyAppValue("PresentationModeGlobal" as CFString, App.tbDomain) as? String
        guard cur != mode else { return }
        CFPreferencesSetAppValue("PresentationModeGlobal" as CFString, mode as CFString, App.tbDomain)
        CFPreferencesAppSynchronize(App.tbDomain)
        restartControlStrip()
        log("system Touch Bar mode \(cur ?? "nil") -> \(mode)")
    }

    // The Fn profile menu must open in System mode too.
    func ensureFnSelectorInAllModes() {
        var fn = (CFPreferencesCopyAppValue("PresentationModeFnModes" as CFString, App.tbDomain) as? [String: String]) ?? [:]
        var changed = false
        for m in ["app", "fullControlStrip"] where fn[m] != "workflows" { fn[m] = "workflows"; changed = true }
        guard changed else { return }
        CFPreferencesSetAppValue("PresentationModeFnModes" as CFString, fn as CFDictionary, App.tbDomain)
        CFPreferencesAppSynchronize(App.tbDomain)
        restartControlStrip()
        log("Fn modes set to workflows for app and fullControlStrip")
    }

    func restartControlStrip() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["ControlStrip"]
        try? p.run()
        p.waitUntilExit()
    }

    // The collector writes the cache atomically (rename), so watch the folder, not the file.
    func watchQuota() {
        try? FileManager.default.createDirectory(at: Paths.quotaDir, withIntermediateDirectories: true)
        let fd = open(Paths.quotaDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in self?.refreshQuota(); self?.refreshMonitorData() }
        src.setCancelHandler { close(fd) }
        src.resume()
        quotaWatch = src
    }

    // MARK: Control Strip icon and menu bar menu

    func setupTray() {
        let item = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(App.trayId))
        item.view = NSButton(title: "AI", target: self, action: #selector(reapply))
        trayItem = item
        PrivateTB.addTrayItem(item)
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusMenu()
    }

    // The menu bar item: usage limits of the AI layer's providers (or just the layer name if turned off).
    // Its menu is rebuilt each time it opens (menuNeedsUpdate), so it is always current.
    func updateStatusMenu() {
        guard let si = statusItem else { return }
        if si.menu == nil { let m = NSMenu(); m.delegate = self; si.menu = m }
        updateStatusTitle()
        WidgetState.write(menuBarProviders, sessions: sessions)
    }

    var menuBarProviders: [MenuBarProvider] { sessionsProfile.map { MenuBarLimits.providers(in: profile($0)) } ?? [] }

    private var lastTitle: NSAttributedString?
    func updateStatusTitle(_ cache: QuotaCache? = nil) {
        guard let button = statusItem?.button else { return }
        let t = menuBarLimits
            ? MenuBarLimits.title(menuBarProviders, cache: cache ?? QuotaLogic.load(), sessions: sessions,
                                  dark: button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            : NSAttributedString(string: "TB·\(profile(active)?.name ?? active)")
        guard t != lastTitle else { return }
        lastTitle = t
        button.attributedTitle = t
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        if menuBarLimits {
            MenuBarLimits.menuItems(menuBarProviders, cache: QuotaLogic.load(), sessions: sessions).forEach { m.addItem($0) }
            let r = NSMenuItem(title: "Refresh limits now", action: #selector(refreshNow), keyEquivalent: "r")
            r.target = self
            m.addItem(r)
            m.addItem(.separator())
        }
        if touchBar {
            let layers = NSMenuItem(title: "Touch Bar layer", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for p in config.profiles {
                let it = NSMenuItem(title: p.name, action: #selector(pick(_:)), keyEquivalent: "")
                it.representedObject = p.id
                it.target = self
                it.state = p.id == active ? .on : .off
                sub.addItem(it)
            }
            layers.submenu = sub
            m.addItem(layers)
            m.addItem(.separator())
        }
        let q = NSMenuItem(title: touchBar ? "Quit (restore the standard Touch Bar)" : "Quit", action: #selector(quit), keyEquivalent: "q")
        q.target = self
        m.addItem(q)
    }

    @objc func refreshNow() {
        Actions.run(ActionConfig(action: "refreshQuota", app: nil, url: nil, profile: nil))
    }

    @objc func pick(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { select(id) }
    }

    @objc func quit() {
        if touchBar {
            setSystemMode("app")
            if let b = bar { PrivateTB.dismiss(b) }
            if let t = trayItem { PrivateTB.removeTrayItem(t) }
            PrivateTB.setControlStripPresence(App.trayId, false)
        }
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        guard touchBar else { return }
        if let b = bar { PrivateTB.dismiss(b) }
        PrivateTB.setControlStripPresence(App.trayId, false)
    }
}

// For the installer: exit 0 if this Mac has a Touch Bar (honours the settings / env override), 1 if not.
if CommandLine.arguments.dropFirst().first == "--has-touch-bar" {
    print(TouchBarHardware.present ? "yes" : "no")
    exit(TouchBarHardware.present ? 0 : 1)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
