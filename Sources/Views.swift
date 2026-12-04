import AppKit
import SwiftUI

@main
struct LockWatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.iconName)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }
}

// MARK: - Menu bar

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(model.statusLine)
        if let alert = model.lastAlert, let at = model.lastAlertAt {
            Text("Last alert \(at.formatted(date: .omitted, time: .shortened)): \(alert)")
        }
        Divider()
        Toggle("Watch While Locked", isOn: $model.config.enabled)
        Menu("Pause") {
            Button("15 Minutes") { model.pause(for: 15 * 60) }
            Button("1 Hour") { model.pause(for: 60 * 60) }
            Button("4 Hours") { model.pause(for: 4 * 60 * 60) }
            if model.isPaused {
                Divider()
                Button("Resume Now") { model.resume() }
            }
        }
        Toggle("Lost Mode", isOn: $model.config.lostMode)
        Divider()
        Button("Send Test Alert") { model.sendTest() }
        Button("Settings…") { model.openSettings() }
            .keyboardShortcut(",")
        Button("Open Photos Folder") { NSWorkspace.shared.open(photoDir) }
        Button("Open Log") { NSWorkspace.shared.open(logURL) }
        Divider()
        Button("Quit LockWatch") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            if let err = model.configError {
                Section {
                    Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Button("Reset Settings") { model.resetConfig() }
                }
            }

            Section {
                Toggle("Watch while locked", isOn: $model.config.enabled)
                Toggle(isOn: $model.config.lostMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lost mode")
                        Text("Every alert includes this Mac's precise location, and unlocking it also alerts you. Works even when watching is off.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Status", value: model.statusLine)
            }

            Section {
                TextField("Server", text: $model.config.ntfyServer)
                HStack {
                    TextField("Topic", text: $model.config.ntfyTopic)
                        .font(.system(.body, design: .monospaced))
                    Button("Copy") { model.copy(model.config.ntfyTopic) }
                    Button("New") { model.config.ntfyTopic = Config.randomTopic() }
                }
                SecureField("Access token (optional)", text: $model.config.ntfyToken)
            } header: {
                Text("ntfy — photo, map and buttons")
            } footer: {
                Text("Install the ntfy app, tap +, and subscribe to this topic. Anyone who knows the topic can read your alerts, so keep it private.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                TextField("Server", text: $model.config.barkServer)
                SecureField("Device key", text: $model.config.barkKey)
            } header: {
                Text("Bark — loud critical alert (iPhone)")
            } footer: {
                Text("Install Bark, copy the key from its URL (the part after api.day.app/). Leave empty to skip Bark.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("Send Test Alert") { model.sendTest() }
                    if let s = model.testStatus { Text(s).foregroundStyle(.secondary) }
                }
            }

            Section("Alert when, while locked") {
                Toggle("Wrong password is entered", isOn: $model.config.triggers.wrongPassword)
                Toggle("Keyboard or trackpad is touched, or the lid is opened", isOn: $model.config.triggers.inputWhileLocked)
                Toggle("Charger is unplugged", isOn: $model.config.triggers.chargerUnplugged)
            }

            Section {
                SecondsStepper(title: "Start watching after locking", value: $model.config.armDelaySeconds, range: 0...60,
                               zeroText: "Immediately")
                SecondsStepper(title: "Touch / lid / charger alert", value: $model.config.touchGraceSeconds, range: 0...60,
                               zeroText: "Instant", prefix: "After ")
                SecondsStepper(title: "Wrong password alert", value: $model.config.graceSeconds, range: 0...60,
                               zeroText: "Instant", prefix: "After ")
                SecondsStepper(title: "Minimum time between alerts", value: $model.config.cooldownSeconds,
                               range: 10...600, step: 10)
            } header: {
                Text("Timing")
            } footer: {
                Text("If you unlock the Mac before an alert's delay is up, that alert is cancelled — so a short delay stops you pinging yourself when you come back. Instant alerts can't be cancelled.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Take a webcam photo", isOn: $model.config.takePhoto)
                PermissionRow(title: "Camera", granted: model.cameraStatus == .authorized,
                              undetermined: model.cameraStatus == .notDetermined) {
                    model.cameraStatus == .notDetermined ? model.requestCamera() : model.openPrivacy("Privacy_Camera")
                }
                PermissionRow(title: "Location (for Lost mode)", granted: model.locationAuthorized,
                              undetermined: model.locator.status == .notDetermined) {
                    model.requestLocation()
                }
            } header: {
                Text("Photo & location")
            } footer: {
                Text("Grant both now. A permission prompt can't be answered once the Mac is locked or gone. Location is only sent in Lost mode.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(model.config.controlTopic)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") { model.copy(model.config.controlTopic) }
                }
            } header: {
                Text("Lost mode from your phone")
            } footer: {
                Text("Every ntfy alert has a “Mark as lost” button (and “Found it” while lost). You can also send the word lost or found to this topic, e.g. from ntfy.sh in a browser or an iOS Shortcut. The Mac picks it up within about 20 seconds once it's online.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Open LockWatch at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                HStack {
                    Button("Open Photos Folder") { NSWorkspace.shared.open(photoDir) }
                    Button("Open Log") { NSWorkspace.shared.open(logURL) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 500)
    }
}

struct SecondsStepper: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var zeroText: String? = nil
    var prefix: String = ""

    var label: String {
        if value == 0, let zeroText { return zeroText }
        let s = Int(value)
        return prefix + (s >= 60 && s % 60 == 0 ? "\(s / 60) min" : "\(s) s")
    }

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            LabeledContent(title, value: label)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let undetermined: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Label(undetermined ? "Not asked yet" : "Blocked", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                Button(undetermined ? "Allow…" : "Open Settings…", action: action)
            }
        }
    }
}
