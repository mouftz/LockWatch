import AppKit
import Foundation
import IOKit.ps

/// Watches for someone using the Mac while the screen is locked. All state lives on the main thread.
///
/// Triggers: wrong password (failedLoginCount goes up), keyboard/trackpad input or wake (lid opened),
/// charger unplugged. Each trigger waits its grace period; a successful unlock inside it cancels the
/// alert. Bark goes out immediately when an alert fires; ntfy follows as soon as the photo is taken.
/// In Lost mode every alert carries the precise location, and unlocking the Mac is itself an alert.
final class Watcher {
    var cfg: Config
    var pausedUntil: Date?
    var onAlert: ((String) -> Void)?
    let locator: Locator

    private let camera = Camera()
    private(set) var locked = false
    private var lockedAt = Date.distantPast
    private var lastIdle: Double = .greatestFiniteMagnitude
    private var lastFailedCount: Int?
    private var wasOnAC = onACPower()

    private var pendingEvents: [String] = []
    private var pendingPhoto: Data?
    private var pendingWork: DispatchWorkItem?
    private var lastAlertAt = Date.distantPast
    private var photoInFlight = false
    private var ntfyWaiting: (title: String, body: String, mapURL: String?)?

    init(cfg: Config, locator: Locator) {
        self.cfg = cfg
        self.locator = locator
    }

    var isPaused: Bool {
        if let until = pausedUntil, until > Date() { return true }
        return false
    }

    /// Lost mode always watches, even when disabled or paused.
    var isActive: Bool { cfg.lostMode || (cfg.enabled && !isPaused) }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in self.setLocked(true) }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in self.setLocked(false) }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            if screenIsLockedNow() && !self.locked { self.setLocked(true, armImmediately: true) }
            if self.armed && self.cfg.triggers.inputWhileLocked {
                self.event("Mac woke up / lid opened", grace: self.cfg.touchGraceSeconds)
            }
        }

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<Watcher>.fromOpaque(ctx).takeUnretainedValue().powerChanged()
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }

        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in self.pollInput() }
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in self.pollPassword() }

        if screenIsLockedNow() { setLocked(true) }
        log("LockWatch running — bark:\(cfg.barkKey.isEmpty ? "off" : "on") ntfy:\(cfg.ntfyTopic.isEmpty ? "off" : "on") photo:\(cfg.takePhoto) enabled:\(cfg.enabled)")
    }

    private func setLocked(_ isLocked: Bool, armImmediately: Bool = false) {
        guard isLocked != locked else { return }
        locked = isLocked
        if isLocked {
            lockedAt = armImmediately ? Date.distantPast : Date()
            lastIdle = .greatestFiniteMagnitude
            lastFailedCount = failedLoginCount()
            wasOnAC = onACPower()
            if isActive {
                log("screen locked — armed in \(armImmediately ? 0 : Int(cfg.armDelaySeconds))s")
            } else {
                log("screen locked — not armed (\(cfg.enabled ? "paused" : "disabled"))")
            }
        } else {
            log("screen unlocked — disarmed")
            if cfg.lostMode {
                // someone got in while it's lost — always tell the owner, with location
                pendingWork?.cancel()
                pendingWork = nil
                let events = pendingEvents + ["Mac was UNLOCKED while marked as lost"]
                pendingEvents = []
                dispatchAlert(events)
                return
            }
            if pendingWork != nil {
                log("cancelled pending alert (unlocked within grace period): \(pendingEvents.joined(separator: "; "))")
            }
            pendingWork?.cancel()
            pendingWork = nil
            pendingEvents = []
            if ntfyWaiting == nil && !photoInFlight { pendingPhoto = nil }
        }
    }

    private var armed: Bool { locked && isActive && Date().timeIntervalSince(lockedAt) >= cfg.armDelaySeconds }

    private func pollInput() {
        guard locked, let idle = hidIdleSeconds() else { return }
        defer { lastIdle = idle }
        if armed && cfg.triggers.inputWhileLocked && idle + 0.25 < lastIdle && idle < 2 {
            event("Keyboard/trackpad used while locked", grace: cfg.touchGraceSeconds)
        }
    }

    private func pollPassword() {
        guard locked, let n = failedLoginCount() else { return }
        if let prev = lastFailedCount, n > prev, isActive, cfg.triggers.wrongPassword {
            event("Wrong password entered (\(n) failed attempt\(n == 1 ? "" : "s"))", grace: cfg.graceSeconds)
        }
        lastFailedCount = n
    }

    private func powerChanged() {
        let ac = onACPower()
        defer { wasOnAC = ac }
        if wasOnAC && !ac && armed && cfg.triggers.chargerUnplugged {
            event("Charger unplugged", grace: cfg.touchGraceSeconds)
        }
    }

    private func event(_ what: String, grace: Double) {
        guard Date().timeIntervalSince(lastAlertAt) >= cfg.cooldownSeconds else { return }
        if pendingEvents.contains(what) { return }
        log("event: \(what)")
        pendingEvents.append(what)

        if cfg.takePhoto && pendingPhoto == nil && !photoInFlight {
            photoInFlight = true
            camera.capture { data in DispatchQueue.main.async { self.photoArrived(data) } }
        }

        // an instant trigger overrides a pending delayed one
        if let existing = pendingWork {
            guard grace <= 0 else { return }
            existing.cancel()
        }
        let work = DispatchWorkItem { self.fire() }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, grace), execute: work)
    }

    private func photoArrived(_ data: Data?) {
        photoInFlight = false
        if let data {
            pendingPhoto = data
            Camera.save(data)
        }
        if let w = ntfyWaiting {
            ntfyWaiting = nil
            Notifier.sendNtfy(cfg: cfg, title: w.title, body: w.body, photo: data, mapURL: w.mapURL) { _ in }
            pendingPhoto = nil
        }
    }

    private func fire() {
        pendingWork = nil
        guard locked, !pendingEvents.isEmpty else { return }
        let events = pendingEvents
        pendingEvents = []
        dispatchAlert(events)
    }

    private func dispatchAlert(_ events: [String]) {
        lastAlertAt = Date()
        let host = Host.current().localizedName ?? "Mac"
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let lost = cfg.lostMode
        let title = lost ? "📍 LOST \(host) is being used" : "🚨 Someone is using \(host)"
        let base = events.map { "• \($0)" }.joined(separator: "\n") + "\nat \(f.string(from: Date()))"
        let summary = events.joined(separator: "; ")
        log("ALERT\(lost ? " (lost)" : ""): \(summary)")
        onAlert?(summary)

        guard lost else { send(title: title, body: base, mapURL: nil); return }
        // Lost: include precise location (cached while lost, so this is usually instant)
        locator.report { report in
            if report == nil { log("location: unavailable for this alert") }
            let body = base + "\n" + (report?.text ?? "📍 location unavailable")
            self.send(title: title, body: body, mapURL: report?.mapURL)
        }
    }

    private func send(title: String, body: String, mapURL: String?) {
        // Bark: right now, without a photo
        if !cfg.barkKey.isEmpty { Notifier.sendBark(cfg: cfg, title: title, body: body, url: mapURL) { _ in } }
        // ntfy: with the photo — now if we have it, otherwise as soon as it's taken
        guard !cfg.ntfyTopic.isEmpty else { return }
        if photoInFlight {
            ntfyWaiting = (title, body, mapURL)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { // camera stuck → send without photo
                if let w = self.ntfyWaiting {
                    self.ntfyWaiting = nil
                    Notifier.sendNtfy(cfg: self.cfg, title: w.title, body: w.body, photo: nil, mapURL: w.mapURL) { _ in }
                }
            }
        } else {
            Notifier.sendNtfy(cfg: cfg, title: title, body: body, photo: pendingPhoto, mapURL: mapURL) { _ in }
            pendingPhoto = nil
        }
    }
}
