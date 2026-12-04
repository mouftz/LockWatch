import Foundation

/// Listens for "lost" / "found" commands published to the private ntfy control topic
/// (`<ntfyTopic>-control`). Alert notifications carry buttons that publish these for you.
///
/// Polls every 20 s and remembers the last message id, so a command sent while the Mac
/// was asleep or offline is picked up as soon as it's back (ntfy.sh keeps messages ~12 h).
final class RemoteControl {
    var cfg: Config
    var onCommand: ((String) -> Void)?

    private let lastIdKey = "lastControlMessageId"
    private var polling = false

    init(cfg: Config) { self.cfg = cfg }

    func start() {
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in self.poll() }
        poll()
    }

    func poll() {
        guard !polling, !cfg.ntfyTopic.isEmpty,
              var comps = URLComponents(string: cfg.controlURL + "/json") else { return }
        let since = UserDefaults.standard.string(forKey: lastIdKey) ?? "1h"
        comps.queryItems = [.init(name: "poll", value: "1"), .init(name: "since", value: since)]
        guard let url = comps.url else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if !cfg.ntfyToken.isEmpty { req.setValue("Bearer \(cfg.ntfyToken)", forHTTPHeaderField: "Authorization") }
        polling = true
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            DispatchQueue.main.async {
                self.polling = false
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                      let text = String(data: data, encoding: .utf8) else { return }
                var lastCommand: String?
                var lastId: String?
                for line in text.split(separator: "\n") {
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                          obj["event"] as? String == "message", let id = obj["id"] as? String else { continue }
                    lastId = id
                    let msg = (obj["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if ["lost", "found"].contains(msg) { lastCommand = msg }
                }
                if let lastId { UserDefaults.standard.set(lastId, forKey: self.lastIdKey) }
                // only the newest command matters ("lost" then "found" = found)
                if let lastCommand { self.onCommand?(lastCommand) }
            }
        }.resume()
    }
}

extension Config {
    var controlTopic: String { ntfyTopic + "-control" }
    var controlURL: String {
        ntfyServer.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            + "/" + controlTopic
    }
}
