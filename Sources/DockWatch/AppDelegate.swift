// Created: 2026-10-18 11:20 -05:00 · Edited: 2026-12-27 11:25 -06:00
// F1-T4 / F2-T4 / F3-T3 / F6-T3 — wires the monitors to the tracker, the store, the hold, the ejector and the status item.
import AppKit
import DockCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let keepAwakeKey = "keepDockAwake"
    /// How long an eject result stays beside the volume in the menu.
    static let ejectResultLifetime: TimeInterval = 60

    private var statusItem: StatusItemController!
    private var thunderbolt: ThunderboltMonitor!
    private var usb: USBMonitor!
    private var volumes: VolumeMonitor!
    private var sleep: SleepMonitor!
    private var power: PowerMonitor!
    /// By the dock's Thunderbolt node (D43); replaced by the USB fallback only if that monitor cannot start.
    private var tracker = DockTracker()
    /// True while the menu's problem line is showing a failed log write, the only problem a
    /// later successful write may clear (A5).
    private var logProblemShown = false
    private var policy = HoldPolicy()
    private let assertion = AssertionController()
    private let ejector = VolumeEjector()
    private let store = EventStore(directory: EventStore.defaultDirectory())
    private var ejectMenu = EjectMenuModel(lifetime: AppDelegate.ejectResultLifetime)
    private var query = EventQuery()
    private var losses = LossCoalescer()
    private var arrivals = ArrivalAnnouncer()
    private let notifier = LossNotifier()
    private var asleep = false
    /// Non-nil only while the USB monitor is starting: the devices already present.
    private var launchBatch: [USBEvent]?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController()
        statusItem.onOpenLog = { [store] in NSWorkspace.shared.activateFileViewerSelecting([store.url]) }
        statusItem.onToggleKeepAwake = { [weak self] in self?.toggleKeepAwake() }
        statusItem.ejectEntries = { [weak self] in self?.ejectEntries() ?? [] }
        statusItem.onEject = { [weak self] bsd in self?.eject(bsdName: bsd) }
        statusItem.onEjectAll = { [weak self] in self?.ejectAll() }
        statusItem.onToggleLaunchAtLogin = { [weak self] in self?.toggleLaunchAtLogin() }
        statusItem.countersText = { [weak self] in self?.countersText() ?? "" }
        statusItem.timelineLines = { [weak self] in self?.query.recent(20).map(\.menuLine) ?? [] }
        // FR4: the menu knows the recent past at launch — the whole 24 hours the counters cover,
        // not only the last 500 lines (F4c).
        query = EventQuery(seed: store.recent(since: Date().addingTimeInterval(-24 * 3600), atLeast: 500))
        notifier.requestPermissionOnce()
        statusItem.setLaunchAtLogin(on: LaunchAtLogin.isEnabled, available: LaunchAtLogin.isAvailable)

        // D36 (F8): on unless the owner turned it off; the choice survives relaunch (FR5).
        // `bool(forKey:)` reads an absent key as false, which would lose the default, so
        // only a stored value overrides it.
        let toggle = HoldPolicy.resolve(stored: UserDefaults.standard.object(forKey: Self.keepAwakeKey) as? Bool)
        policy = HoldPolicy(toggle: toggle, docked: false)
        statusItem.setKeepAwake(on: toggle)
        // D37: the log says when the app was watching, so an absence reads as one and not as a
        // quiet day (A4). The pid matches `pmset -g log`'s assertion lines.
        record(Event(kind: .appLaunch, subject: "DockWatch",
                     detail: ["pid": String(ProcessInfo.processInfo.processIdentifier), "toggle": toggle ? "on" : "off"]))
        render()

        thunderbolt = ThunderboltMonitor { [weak self] in self?.handle($0) }
        usb = USBMonitor { [weak self] in self?.handle($0) }
        volumes = VolumeMonitor { [weak self] in self?.handle($0) }
        sleep = SleepMonitor { [weak self] in self?.handle($0) }
        power = PowerMonitor { [weak self] in self?.handle($0) }
        // The devices already present arrive inside `start()`; they are held, applied to the
        // tracker together and judged after, so the order IOKit lists them in does not decide
        // which are the dock's (A3, F4c).
        // The Thunderbolt nodes first, so the USB batch is judged against a dock already known.
        // If they cannot be watched, the dock is its USB device, as before F1b, and the menu
        // says so: a dock the app cannot see by Thunderbolt must not be a dock never held.
        let wasDocked = tracker.state == .docked
        do {
            #if DEBUG
            // The fallback cannot be produced on demand, so a debug build can be told to take it (F1b-T4).
            if ProcessInfo.processInfo.environment["DOCKWATCH_NO_THUNDERBOLT"] != nil { throw ThunderboltMonitorError.notificationPort }
            #endif
            try thunderbolt.start()
        } catch {
            tracker = DockTracker(identifiedBy: .usb)
            statusItem.showProblem("Thunderbolt watch failed (\(error)); the dock is recognised by its USB device")
            log("Thunderbolt monitor failed to start: \(error)")
        }
        launchBatch = []
        start("USB monitor") { try usb.start() }
        let batch = launchBatch ?? []
        launchBatch = nil
        for (e, onDock) in zip(batch, tracker.prime(batch)) { record(e, onDock: onDock) }
        if (tracker.state == .docked) != wasDocked { apply(policy.apply(.dockChanged(tracker.state == .docked))) }
        start("volume monitor") { try volumes.start() }
        start("sleep monitor") { try sleep.start() }
        start("power monitor") { try power.start() }
        start("ejector") { try ejector.start() }
    }

    /// Quit: the `app.quit` line lands first, synchronously, then the hold is released and
    /// `hold.off` follows it (A4). A bare `hold.off` cannot say whether the owner quit, turned
    /// the toggle off, or pulled the dock; the line before it now does.
    func applicationWillTerminate(_ notification: Notification) {
        record(Event(kind: .appQuit, subject: "DockWatch",
                     detail: ["pid": String(ProcessInfo.processInfo.processIdentifier), "held": assertion.isHeld ? "true" : "false"]))
        apply(HoldPolicy.Decision(hold: false, reapply: false))
    }

    private func start(_ name: String, _ body: () throws -> Void) {
        do { try body() } catch {
            // No fourth icon state (FR1 names three); the failure is said in the menu.
            statusItem.showProblem("\(name) failed to start: \(error)")
            log("\(name) failed to start: \(error)")
        }
    }

    // MARK: the hold (FR5)

    private func toggleKeepAwake() {
        let on = !policy.toggle
        UserDefaults.standard.set(on, forKey: Self.keepAwakeKey)
        statusItem.setKeepAwake(on: on)
        apply(policy.apply(.toggleChanged(on)))
    }

    /// Puts the policy's answer into force and logs a change of hold state (D21).
    private func apply(_ decision: HoldPolicy.Decision) {
        let before = assertion.isHeld
        let ok = assertion.set(held: decision.hold, reapply: decision.reapply)
        if !ok { statusItem.showProblem("Sleep assertion: \(assertion.lastError ?? "unknown failure")") }
        if assertion.isHeld != before || (decision.reapply && assertion.isHeld) {
            record(Event(kind: assertion.isHeld ? .holdOn : .holdOff, subject: AssertionController.name,
                         detail: decision.reapply ? ["reapplied": "true"] : [:]))
        }
        render()
    }

    private func render() {
        statusItem.render(state: tracker.state, held: assertion.isHeld)
    }

    // MARK: launch at login (FR7)

    private func toggleLaunchAtLogin() {
        if let problem = LaunchAtLogin.set(enabled: !LaunchAtLogin.isEnabled) {
            statusItem.showProblem(problem)
        }
        statusItem.setLaunchAtLogin(on: LaunchAtLogin.isEnabled, available: LaunchAtLogin.isAvailable)
    }

    // MARK: counters and losses (FR4, FR6)

    private func countersText() -> String {
        let c = query.counters()
        return "Last 24 h: \(c.devicesLost) device\(c.devicesLost == 1 ? "" : "s") lost · \(c.volumesLost) volume\(c.volumesLost == 1 ? "" : "s") lost · \(c.chargerDrops) charger drop\(c.chargerDrops == 1 ? "" : "s") · \(c.wakes) wake\(c.wakes == 1 ? "" : "s")"
    }

    /// A dock loss while awake: collect for two seconds, then notify once (D27).
    private func noteLoss(_ loss: LossCoalescer.Loss) {
        guard !asleep else { return }
        if losses.add(loss) { scheduleLossFlush() }
    }

    private func announceDock(_ name: String?) {
        guard let name else { return }
        notifier.post(title: ArrivalAnnouncer.title, body: ArrivalAnnouncer.body(dockName: name))
    }

    private func flushLosses() {
        guard let flush = losses.flush() else { return }
        notifier.post(flush)
    }

    private func scheduleLossFlush() {
        DispatchQueue.main.asyncAfter(deadline: .now() + losses.window) { [weak self] in self?.flushLosses() }
    }

    // MARK: eject (FR9)

    /// Mounted external volumes whose disk hangs off the dock's USB controller.
    private func dockVolumes() -> [VolumeInfo] {
        guard let dock = tracker.dockLocationID else { return [] }
        return volumes.mountedVolumes.filter { v in
            guard let loc = v.usbLocationID else { return false }
            return DockMembership.isOnDock(usbLocationID: loc, dockLocationID: dock)
        }
    }

    private func ejectEntries() -> [EjectEntry] {
        ejectMenu.rows(mounted: dockVolumes().map { (bsdName: $0.bsdName, title: $0.name) })
            .map { EjectEntry(bsdName: $0.bsdName, title: $0.title, status: $0.status, isEjectable: $0.isEjectable) }
    }

    private func eject(bsdName: String) {
        guard let volume = dockVolumes().first(where: { $0.bsdName == bsdName }) else {
            // The row was built when the menu opened; the volume went away since (F6 review, 5).
            reportEject(bsdName: bsdName, title: bsdName, text: "No longer mounted", done: false)
            return
        }
        do {
            try ejector.eject(bsdName: bsdName, mountPath: volume.path) { [weak self] result in
                self?.reportEject(bsdName: bsdName, title: volume.name, text: result.menuText, done: result.isDone)
            }
        } catch {
            reportEject(bsdName: bsdName, title: volume.name, text: "Could not eject: \(error)", done: false)
        }
    }

    private func reportEject(bsdName: String, title: String, text: String, done: Bool) {
        ejectMenu.record(bsdName: bsdName, title: title, text: text, done: done)
        record(Event(kind: .volumeEject, subject: title, detail: ["bsd": bsdName, "result": text, "done": done ? "true" : "false"]))
    }

    private func ejectAll() {
        for volume in dockVolumes() { eject(bsdName: volume.bsdName) }
    }

    // MARK: events → store

    private func record(_ event: Event) {
        query.append(event)
        if store.append(event) {
            if logProblemShown { statusItem.clearProblem(); logProblemShown = false }
        } else {
            statusItem.showProblem("Log: \(store.lastError ?? "unknown failure")")
            logProblemShown = true
        }
        log("\(event.kind.rawValue) \(event.subject) \(event.detail.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
    }

    /// One USB line in the log. Returns the name the loss notification uses.
    @discardableResult
    private func record(_ e: USBEvent, onDock: Bool) -> String {
        var detail = ["vendor": String(format: "0x%04x", e.device.vendorID),
                      "product": String(format: "0x%04x", e.device.productID),
                      "location": String(format: "0x%08x", e.device.locationID)]
        if e.initial { detail["initial"] = "true" }
        if onDock { detail["dock"] = "true" }
        let name = e.device.productName ?? String(format: "%04x:%04x", e.device.vendorID, e.device.productID)
        record(Event(kind: e.kind == .attached ? .usbAttached : .usbDetached, subject: name, detail: detail))
        return name
    }

    private func handle(_ e: USBEvent) {
        if e.initial, launchBatch != nil { launchBatch?.append(e); return }
        // Judged by DockCore, before the tracker moves, against the dock's controller current or
        // remembered, so the children that terminate after the dock device still count (F4b).
        // By Thunderbolt the USB device named like the dock is one more device on it (D43).
        let isDockItself = tracker.identifiedBy == .usb && tracker.identity.matches(e.device)
        let onDock = tracker.isOnDock(e.device)
        let name = record(e, onDock: onDock)
        if tracker.apply(e) {
            dockChanged(name: name)
        } else if e.kind == .detached, onDock, !isDockItself {
            noteLoss(.device(name))
        }
    }

    /// The dock's Thunderbolt node came or went (D43). Only the dock's own node is logged (D44);
    /// the Mac's ports are switches too and say nothing.
    private func handle(_ e: ThunderboltEvent) {
        guard tracker.identity.matches(e.node) else { return }
        let name = e.node.name ?? "Thunderbolt dock"
        var detail = ["uid": String(format: "0x%016llx", e.node.uid)]
        if let c = e.node.controller { detail["controller"] = String(format: "0x%02x", c) }
        if e.initial { detail["initial"] = "true" }
        record(Event(kind: e.kind == .attached ? .thunderboltAttached : .thunderboltDetached, subject: name, detail: detail))
        // At launch the tracker only learns the dock is there; the hold is decided once, after
        // the USB batch, and a dock found at launch is not news (D33).
        if tracker.apply(e), !e.initial { dockChanged(name: name) }
    }

    /// The tracker changed state, by whichever device decides it.
    private func dockChanged(name: String) {
        apply(policy.apply(.dockChanged(tracker.state == .docked)))
        // Whether the dock's return is news is DockCore's to say (F9).
        announceDock(arrivals.dockChanged(docked: tracker.state == .docked, name: name, asleep: asleep))
        if tracker.state == .undocked, !asleep, losses.dockDetached() { scheduleLossFlush() }
    }

    private func handle(_ e: VolumeEvent) {
        let kind: Event.Kind
        switch e.kind {
        case .mounted:
            kind = .volumeMounted
            ejectMenu.volumeMounted(bsdName: e.volume.bsdName)   // a remounted drive never reads "Ejected"
        case .unmounted: kind = .volumeUnmounted
        case .disappeared: kind = .volumeDisappeared
        }
        var detail = ["bsd": e.volume.bsdName]
        if let p = e.volume.path { detail["path"] = p }
        if let p = e.volume.protocolName { detail["protocol"] = p }
        if let m = e.volume.model { detail["model"] = m }
        if let l = e.volume.usbLocationID { detail["usbLocation"] = String(format: "0x%08x", l) }
        if e.initial { detail["initial"] = "true" }
        // By the disk's USB location against the dock's controller, current or remembered: the
        // volumes of a dock loss arrive after its last USB device (F4c).
        let onDock = tracker.isOnDock(usbLocationID: e.volume.usbLocationID)
        if onDock { detail["dock"] = "true" }
        record(Event(kind: kind, subject: e.volume.name, detail: detail))
        if e.kind == .disappeared, onDock { noteLoss(.volume(e.volume.name)) }
    }

    private func handle(_ e: SleepEvent) {
        switch e.kind {
        case .willSleep:
            asleep = true
            record(Event(kind: .systemSleep, subject: "system"))
        case .wake:
            asleep = false
            record(Event(kind: .systemWake, subject: "system"))
            announceDock(arrivals.woke(docked: tracker.state == .docked))   // a dock that woke the Mac
            apply(policy.apply(.didWake))   // NFR8: re-assert after a wake
        }
    }

    private func handle(_ e: PowerEvent) {
        var detail: [String: String] = ["source": e.state.source]
        if let w = e.state.watts { detail["watts"] = String(w) }
        if let w = e.previousWatts, !e.state.external { detail["lastWatts"] = String(w) }
        if e.initial { detail["initial"] = "true" }
        record(Event(kind: e.state.external ? .powerConnected : .powerDisconnected, subject: e.state.source, detail: detail))
    }
}

/// stderr mirror of the log, for development runs. Uses the store's formatter.
func log(_ line: String) {
    FileHandle.standardError.write(Data("\(EventLine.timestamp.string(from: Date())) \(line)\n".utf8))
}
