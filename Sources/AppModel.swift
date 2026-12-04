import AppKit
import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

/// App state shared by the menu bar and the Settings window. Used from the main thread only.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var config: Config { didSet { configChanged(from: oldValue) } }
    @Published var configError: String?
    @Published var lastAlert: String?
    @Published var lastAlertAt: Date?
    @Published var pausedUntil: Date? { didSet { watcher.pausedUntil = pausedUntil } }
    @Published var testStatus: String?
    @Published var cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var locationAuthorized = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    let locator: Locator
    let watcher: Watcher
    let remote: RemoteControl
    private let testCamera = Camera()
    private var settingsWindow: NSWindow?

    private init() {
        let (cfg, err) = Config.load()
        let loc = Locator()
        locator = loc
        watcher = Watcher(cfg: cfg, locator: loc)
        remote = RemoteControl(cfg: cfg)
        config = cfg
        configError = err
    }

    func start() {
        locationAuthorized = locator.isAuthorized
        locator.onAuthorizationChange = { [weak self] in
            guard let self else { return }
            self.locationAuthorized = self.locator.isAuthorized
            self.locator.setTracking(self.config.lostMode)
        }
        locator.setTracking(config.lostMode)
        watcher.onAlert = { [weak self] summary in
            DispatchQueue.main.async {
                self?.lastAlert = summary
                self?.lastAlertAt = Date()
            }
        }
        watcher.start()
        remote.onCommand = { [weak self] cmd in
            guard let self else { return }
            let lost = cmd == "lost"
            if self.config.lostMode != lost {
                log("phone command: \(cmd)")
                self.config.lostMode = lost
            }
        }
        remote.start()

        // un-pause automatically and keep the menu's status current
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            if let until = self?.pausedUntil, until <= Date() { self?.pausedUntil = nil }
        }

        // First run: turn on "Open at login" and ask for permissions up front —
        // nobody can answer a permission prompt while the Mac is locked or lost.
        let firstRun = !UserDefaults.standard.bool(forKey: "didFirstRun")
        if firstRun {
            UserDefaults.standard.set(true, forKey: "didFirstRun")
            setLaunchAtLogin(true)
        }
        if cameraStatus == .notDetermined { requestCamera() }
        if locator.status == .notDetermined { locator.requestPermission() }
        if firstRun || (config.barkKey.isEmpty && config.ntfyTopic.isEmpty) { openSettings() }
    }

    // MARK: - Derived state

    var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }

    var statusLine: String {
        if config.lostMode { return "📍 Lost mode — sending location with alerts" }
        if !config.enabled { return "Off — not watching" }
        if let until = pausedUntil, until > Date() {
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        return "On — watching while locked"
    }

    var iconName: String {
        if config.lostMode { return "location.circle.fill" }
        if !config.enabled || isPaused { return "lock.slash" }
        return "lock.shield"
    }

    // MARK: - Actions

    private func configChanged(from old: Config) {
        guard config != old else { return }
        if configError == nil { config.save() }
        watcher.cfg = config
        remote.cfg = config
        if config.lostMode != old.lostMode { lostModeChanged() }
    }

    func resetConfig() {
        var fresh = Config()
        fresh.ntfyTopic = Config.randomTopic()
        configError = nil
        config = fresh
        config.save()
    }

    private func lostModeChanged() {
        let host = Host.current().localizedName ?? "Mac"
        locator.setTracking(config.lostMode)
        if config.lostMode {
            log("LOST MODE ON")
            if config.lostMode && !locator.isAuthorized { locator.requestPermission() }
            locator.report(maxAge: 60, timeout: 10) { report in
                let body = "Every alert from \(host) will now include its location.\n"
                    + (report?.text ?? "📍 Location unavailable right now — check Location Services for LockWatch.")
                self.notifyQuietly(title: "📍 Lost mode ON — \(host)", body: body, mapURL: report?.mapURL)
            }
        } else {
            log("lost mode off")
            notifyQuietly(title: "✅ Lost mode off — \(host)", body: "Alerts no longer include location.", mapURL: nil)
        }
    }

    /// Status messages go to ntfy only (Bark alerts are critical and would ring); Bark if ntfy isn't set up.
    private func notifyQuietly(title: String, body: String, mapURL: String?) {
        if !config.ntfyTopic.isEmpty {
            Notifier.sendNtfy(cfg: config, title: title, body: body, photo: nil, mapURL: mapURL) { _ in }
        } else if !config.barkKey.isEmpty {
            Notifier.sendBark(cfg: config, title: title, body: body, url: mapURL) { _ in }
        }
    }

    func pause(for seconds: TimeInterval) {
        pausedUntil = Date().addingTimeInterval(seconds)
        log("paused until \(pausedUntil!)")
    }

    func resume() {
        pausedUntil = nil
        log("resumed")
    }

    func sendTest() {
        testStatus = config.takePhoto ? "Taking photo…" : "Sending…"
        let cfg = config
        let go: (Data?) -> Void = { photo in
            DispatchQueue.main.async {
                self.testStatus = "Sending…"
                let finish: (String?) -> Void = { mapURL in
                    let loc = cfg.lostMode ? (mapURL.map { "\n📍 \($0)" } ?? "\n📍 location unavailable") : ""
                    Notifier.send(cfg: cfg, title: "✅ LockWatch test", body: "If you see this, alerts work.\(loc)",
                                  photo: photo, mapURL: mapURL) { results in
                        self.testStatus = results.joined(separator: " · ")
                    }
                }
                if cfg.lostMode { self.locator.report { finish($0?.mapURL) } } else { finish(nil) }
            }
        }
        if cfg.takePhoto { testCamera.capture(go) } else { go(nil) }
    }

    func requestCamera() {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            DispatchQueue.main.async { self.cameraStatus = AVCaptureDevice.authorizationStatus(for: .video) }
        }
    }

    func requestLocation() {
        if locator.status == .notDetermined {
            locator.requestPermission()
        } else {
            openPrivacy("Privacy_LocationServices")
        }
    }

    func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("login item: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if on && SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            w.title = "LockWatch Settings"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(model: self))
            w.setContentSize(NSSize(width: 560, height: 720))
            w.center()
            settingsWindow = w
        }
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        locationAuthorized = locator.isAuthorized
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
