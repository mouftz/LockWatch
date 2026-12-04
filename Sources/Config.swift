import Foundation

let supportDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/LockWatch")
let photoDir = supportDir.appendingPathComponent("photos")
let configURL = supportDir.appendingPathComponent("config.json")
let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/LockWatch.log")

// MARK: - Logging

private let logQueue = DispatchQueue(label: "lockwatch.log")
private let logFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f
}()

func log(_ msg: String) {
    let line = "[\(logFormatter.string(from: Date()))] \(msg)\n"
    logQueue.async {
        print(line, terminator: "")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
    }
}

// MARK: - Config

struct Config: Codable, Equatable {
    struct Triggers: Codable, Equatable {
        var wrongPassword = true
        var inputWhileLocked = true
        var chargerUnplugged = true

        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            wrongPassword = try c.decodeIfPresent(Bool.self, forKey: .wrongPassword) ?? wrongPassword
            inputWhileLocked = try c.decodeIfPresent(Bool.self, forKey: .inputWhileLocked) ?? inputWhileLocked
            chargerUnplugged = try c.decodeIfPresent(Bool.self, forKey: .chargerUnplugged) ?? chargerUnplugged
        }
    }

    var enabled = true
    var lostMode = false          // every alert includes precise location; overrides disabled / paused
    var barkServer = "https://api.day.app"
    var barkKey = ""
    var ntfyServer = "https://ntfy.sh"
    var ntfyTopic = ""
    var ntfyToken = ""            // optional: protected topics / self-hosted servers
    var takePhoto = true
    var armDelaySeconds = 5.0     // ignore input right after locking (that's you locking it)
    var touchGraceSeconds = 0.0   // touch / lid open / charger: unlock within this to cancel (0 = instant)
    var graceSeconds = 2.0        // wrong password: unlock within this to cancel
    var cooldownSeconds = 60.0    // minimum time between alerts
    var triggers = Triggers()

    init() {}

    // Missing keys fall back to defaults, so new settings never break an existing config.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? def }
        enabled = try v(.enabled, enabled)
        lostMode = try v(.lostMode, lostMode)
        barkServer = try v(.barkServer, barkServer)
        barkKey = try v(.barkKey, barkKey)
        ntfyServer = try v(.ntfyServer, ntfyServer)
        ntfyTopic = try v(.ntfyTopic, ntfyTopic)
        ntfyToken = try v(.ntfyToken, ntfyToken)
        takePhoto = try v(.takePhoto, takePhoto)
        armDelaySeconds = try v(.armDelaySeconds, armDelaySeconds)
        touchGraceSeconds = try v(.touchGraceSeconds, touchGraceSeconds)
        graceSeconds = try v(.graceSeconds, graceSeconds)
        cooldownSeconds = try v(.cooldownSeconds, cooldownSeconds)
        triggers = try v(.triggers, triggers)
    }

    static func randomTopic() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return "lockwatch-" + String((0..<24).map { _ in alphabet.randomElement()! })
    }

    /// Returns the config plus an error message if an existing file couldn't be read.
    /// An unreadable file is never overwritten automatically — it may hold the user's keys.
    static func load() -> (Config, String?) {
        try? FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: configURL) {
            do {
                return (try JSONDecoder().decode(Config.self, from: data), nil)
            } catch {
                log("config.json is invalid: \(error)")
                return (Config(), "Your settings file couldn't be read, so changes won't be saved until you reset it.")
            }
        }
        var cfg = Config()
        cfg.ntfyTopic = randomTopic()
        cfg.save()
        log("created default config at \(configURL.path)")
        return (cfg, nil)
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? data.write(to: configURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
    }
}
