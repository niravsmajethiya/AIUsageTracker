// touchbar-ai-monitor — адаптер отрисовки Touch Bar.
// Рисует выбранный профиль поверх системного Touch Bar. Профиль Native убирает
// нашу панель, и Touch Bar возвращается системе и активному приложению.
//
// Профиль меняется извне: tbl-switch.sh пишет state.json и шлёт Darwin-уведомление
// com.touchbarlayers.profile-changed. Fn обрабатывает сама macOS (быстрые действия).

import AppKit
import notify

// Обёртка элемента: короткое и долгое нажатие из конфигурации.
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

final class App: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    static let trayId = "com.touchbarlayers.tray"
    let notifyName = "com.touchbarlayers.profile-changed"
    let placement = Int(ProcessInfo.processInfo.environment["TBL_PLACEMENT"] ?? "") ?? 1

    var config = Config(defaultProfile: "a", profiles: [])
    var active = "a"      // profile on screen right now
    var manual = "a"      // profile chosen with Fn / the menu; shown outside the apps in appProfiles
    var bar: NSTouchBar?
    var trayItem: NSCustomTouchBarItem?
    var statusItem: NSStatusItem?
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
        guard PrivateTB.available else { log("private Touch Bar API not available"); NSApp.terminate(nil); return }
        loadConfig()
        manual = readState() ?? config.defaultProfile
        active = resolved()
        setupStatusItem()
        setupTray()

        notify_register_dispatch(notifyName, &notifyToken, DispatchQueue.main) { [weak self] _ in self?.reloadState() }
        NotificationCenter.default.addObserver(forName: .tblSwitchProfile, object: nil, queue: .main) { [weak self] n in
            guard let self, let id = n.object as? String else { return }
            self.select(id)
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.didWakeNotification, object: nil)
        // После сна сразу просим свежие данные, чтобы старые не успели посереть.
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Actions.run(ActionConfig(action: "refreshQuota", app: nil, url: nil, profile: nil))
        }
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        watchQuota()
        // Claude Code sessions: once a second (Claude Code rewrites its status files in place, so a folder watch misses changes).
        sessionsTick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshSessions() }
        // Раз в 30 с пересчитываем «время до сброса» и устаревание (без перерисовки, если ничего не изменилось).
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refreshQuota(); self?.refreshMonitorData() }
        // Время, VPN, батарея — раз в 5 с.
        fastTick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshLocal() }
        ensureFnSelectorInAllModes()
        if LocationTracker.enabledInSettings() { location = LocationTracker(); location?.start() }

        apply()
        log("started, profile=\(active)")
    }

    // MARK: конфиг и состояние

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

    // MARK: профиль по активному приложению

    func autoProfile(for bundleId: String?) -> String? {
        guard let bundleId, let id = config.appProfiles?[bundleId], profile(id) != nil else { return nil }
        return id
    }

    // Which profile belongs on screen for the app in front.
    func resolved() -> String {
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

    // MARK: отрисовка

    func apply() {
        if let old = bar { PrivateTB.dismiss(old); bar = nil }
        quotaViews = []; valueViews = []; clockViews = []; vpnViews = []; batteryViews = []; diskViews = []; weatherIcons = []; sessionViews = []
        updateStatusMenu()
        let p = profile(active)
        setSystemMode(p?.native == true ? (p?.systemMode ?? "app") : "app")
        guard let p, p.native != true else {
            PrivateTB.setControlStripPresence(App.trayId, false)
            return
        }
        let b = NSTouchBar()
        b.delegate = self
        // Тип flexibleSpace — системная гибкая распорка: разводит блоки по краям и центру.
        // Значки приложений, которых нет на этом Маке, пропускаем (стандартная раскладка общая для всех).
        b.defaultItemIdentifiers = (p.items ?? []).enumerated().compactMap { i, it in
            // Missing app: skip the icon, unless a label is set to show in its place (e.g. "Codex" before Codex is installed).
            if it.type == "appIcon", let app = it.app, !FileManager.default.fileExists(atPath: app), it.label == nil { return nil }
            return it.type == "flexibleSpace" ? .flexibleSpace : NSTouchBarItem.Identifier("tbl.\(p.id).\(i)")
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
        case "appIcon" where cfg.app.map({ !FileManager.default.fileExists(atPath: $0) }) ?? false:
            let label = NSTextField(labelWithString: cfg.label ?? "")
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            label.textColor = NSColor(white: 1, alpha: 0.75)
            content = label
            width = nil  // the width is meant for the icon; let the text size itself
        case "appIcon":
            // С заданной шириной: значок во всю высоту Touch Bar (30 pt) по центру ячейки, ячейки шире — значки дальше друг от друга.
            let side: CGFloat = cfg.width != nil ? 30 : 26
            let iv = NSImageView()
            if let path = cfg.app { iv.image = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path) } // без значка ярлыка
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
            let qv = QuotaView(provider: cfg.provider ?? "")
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

    // MARK: данные лимитов

    func refreshQuota() {
        guard !quotaViews.isEmpty else { return }
        let cache = QuotaLogic.load()
        quotaViews.forEach { $0.update(cache) }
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
        guard !sessionViews.isEmpty else { return }
        let c = ClaudeSessions.load()
        sessionViews.forEach { $0.update(c) }
    }

    // MARK: штатные режимы Touch Bar (профиль System = развёрнутая Control Strip)

    static let tbDomain = "com.apple.touchbar.agent" as CFString

    func setSystemMode(_ mode: String) {
        let cur = CFPreferencesCopyAppValue("PresentationModeGlobal" as CFString, App.tbDomain) as? String
        guard cur != mode else { return }
        CFPreferencesSetAppValue("PresentationModeGlobal" as CFString, mode as CFString, App.tbDomain)
        CFPreferencesAppSynchronize(App.tbDomain)
        restartControlStrip()
        log("system Touch Bar mode \(cur ?? "nil") -> \(mode)")
    }

    // Меню профилей по Fn должно открываться и в режиме System.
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

    // Сборщик пишет кэш атомарно (rename), поэтому следим за папкой, а не за файлом.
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

    // MARK: значок в Control Strip и меню в строке меню

    func setupTray() {
        let item = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(App.trayId))
        item.view = NSButton(title: "TBL", target: self, action: #selector(reapply))
        trayItem = item
        PrivateTB.addTrayItem(item)
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusMenu()
    }

    func updateStatusMenu() {
        guard let si = statusItem else { return }
        si.button?.title = "TB·\(profile(active)?.name ?? active)"
        let m = NSMenu()
        for p in config.profiles {
            let it = NSMenuItem(title: p.name, action: #selector(pick(_:)), keyEquivalent: "")
            it.representedObject = p.id
            it.target = self
            it.state = p.id == active ? .on : .off
            m.addItem(it)
        }
        m.addItem(.separator())
        let q = NSMenuItem(title: (Locale.preferredLanguages.first ?? "").hasPrefix("ru") ? "Выйти (вернуть штатный Touch Bar)" : "Quit (restore the standard Touch Bar)", action: #selector(quit), keyEquivalent: "q")
        q.target = self
        m.addItem(q)
        si.menu = m
    }

    @objc func pick(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { select(id) }
    }

    @objc func quit() {
        setSystemMode("app")
        if let b = bar { PrivateTB.dismiss(b) }
        if let t = trayItem { PrivateTB.removeTrayItem(t) }
        PrivateTB.setControlStripPresence(App.trayId, false)
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        if let b = bar { PrivateTB.dismiss(b) }
        PrivateTB.setControlStripPresence(App.trayId, false)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
