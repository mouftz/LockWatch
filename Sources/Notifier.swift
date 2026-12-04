import Foundation

enum Notifier {
    /// Sends to every configured service. `done` gets a short human-readable result per service.
    static func send(cfg: Config, title: String, body: String, photo: Data?, mapURL: String? = nil,
                     done: (([String]) -> Void)? = nil) {
        let group = DispatchGroup()
        var results: [String] = []
        let lock = NSLock()
        func add(_ s: String) { lock.lock(); results.append(s); lock.unlock() }

        if !cfg.barkKey.isEmpty {
            group.enter()
            sendBark(cfg: cfg, title: title, body: body, url: mapURL) { ok in add("Bark: \(ok ? "sent" : "failed")"); group.leave() }
        }
        if !cfg.ntfyTopic.isEmpty {
            group.enter()
            sendNtfy(cfg: cfg, title: title, body: body, photo: photo, mapURL: mapURL) { ok in add("ntfy: \(ok ? "sent" : "failed")"); group.leave() }
        }
        if cfg.barkKey.isEmpty && cfg.ntfyTopic.isEmpty { add("No service set up — add a Bark key or ntfy topic") }
        group.notify(queue: .main) { done?(results.sorted()) }
    }

    static func sendBark(cfg: Config, title: String, body: String, url mapURL: String? = nil,
                         done: @escaping (Bool) -> Void) {
        guard let url = URL(string: trimmed(cfg.barkServer) + "/push") else { done(false); return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = [
            "device_key": cfg.barkKey,
            "title": title,
            "body": body,
            "level": "critical",   // rings through silent mode / Focus
            "volume": 10,
            "call": "1",           // keeps ringing for ~30 s
            "group": "LockWatch",
        ]
        if let mapURL { payload["url"] = mapURL } // tapping the alert opens the map
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        perform(req, label: "bark", done: done)
    }

    static func sendNtfy(cfg: Config, title: String, body: String, photo: Data?, mapURL: String? = nil,
                         done: @escaping (Bool) -> Void) {
        guard let url = URL(string: trimmed(cfg.ntfyServer) + "/" + cfg.ntfyTopic) else { done(false); return }
        var req = URLRequest(url: url)
        req.httpMethod = photo == nil ? "POST" : "PUT"
        req.setValue(ascii(title), forHTTPHeaderField: "Title")
        req.setValue("urgent", forHTTPHeaderField: "Priority")
        req.setValue(cfg.lostMode ? "rotating_light,round_pushpin" : "rotating_light", forHTTPHeaderField: "Tags")
        req.setValue(actions(cfg: cfg, mapURL: mapURL), forHTTPHeaderField: "Actions")
        if let mapURL { req.setValue(mapURL, forHTTPHeaderField: "Click") }
        if !cfg.ntfyToken.isEmpty { req.setValue("Bearer \(cfg.ntfyToken)", forHTTPHeaderField: "Authorization") }
        if let photo {
            req.setValue(ascii(body), forHTTPHeaderField: "Message")
            req.setValue("lockwatch.jpg", forHTTPHeaderField: "Filename")
            req.httpBody = photo
        } else {
            req.httpBody = Data(body.utf8)
        }
        perform(req, label: "ntfy", done: done)
    }

    /// Buttons on the ntfy notification: open the map, and switch Lost mode on/off from the phone.
    private static func actions(cfg: Config, mapURL: String?) -> String {
        var a: [String] = []
        if let mapURL { a.append("view, Open map, \(mapURL.replacingOccurrences(of: ",", with: "%2C"))") }
        if cfg.lostMode {
            a.append("http, Found it, \(cfg.controlURL), method=POST, body=found, clear=true")
        } else {
            a.append("http, Mark as lost, \(cfg.controlURL), method=POST, body=lost, clear=true")
        }
        return a.joined(separator: "; ")
    }

    private static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // HTTP headers must be ASCII; emoji etc. become spaces (the body keeps them).
    private static func ascii(_ s: String) -> String {
        String(s.unicodeScalars.map { $0.isASCII && $0 != "\n" ? Character($0) : " " })
            .trimmingCharacters(in: .whitespaces)
    }

    /// Retries with backoff — right after the lid opens, Wi-Fi often isn't up yet.
    private static func perform(_ req: URLRequest, label: String, attempt: Int = 1, done: @escaping (Bool) -> Void) {
        var r = req
        r.timeoutInterval = 20
        URLSession.shared.dataTask(with: r) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if err == nil, (200..<300).contains(code) {
                log("\(label): sent")
                done(true)
            } else if attempt < 6 {
                let wait = Double(min(30, 1 << attempt))
                let why = err?.localizedDescription ?? "HTTP \(code) \(String(data: data ?? Data(), encoding: .utf8) ?? "")"
                log("\(label): failed (\(why)), retry in \(Int(wait))s")
                DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
                    perform(req, label: label, attempt: attempt + 1, done: done)
                }
            } else {
                log("\(label): giving up")
                done(false)
            }
        }.resume()
    }
}
