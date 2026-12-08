import Foundation

struct ClaudeConfig: Codable {
    var gatewayHost: String = ""  // your Mac's LAN IP, shown on the dashboard
    var gatewayPort: Int = 18790
    var videoFrameInterval: TimeInterval = 1.0
    var videoJPEGQuality: Double = 0.85
    var speechPauseThreshold: TimeInterval = 1.5
    var elevenLabsAPIKey: String = ""
    var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel (default)
    var channelToken: String = ""

    /// Host with whitespace, any scheme, path, or ":port" stripped, so a pasted
    /// "http://192.168.1.20:18790/" can't crash URL building.
    var cleanHost: String {
        var h = gatewayHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if h.filter({ $0 == ":" }).count == 1, let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
        return h
    }

    /// False when the host is blank or points at the phone itself (localhost),
    /// which can never reach the Mac.
    var hostIsUsable: Bool {
        let loopback: Set<String> = ["", "localhost", "127.0.0.1", "::1", "0.0.0.0"]
        return !loopback.contains(cleanHost.lowercased())
    }

    var hostProblem: String {
        cleanHost.isEmpty
            ? "Enter your Mac's IP address in Settings → Host (it's shown on the dashboard at http://localhost:18790 on your Mac)."
            : "\"\(cleanHost)\" is this iPhone, not your Mac. Enter your Mac's IP address in Settings → Host (shown on the dashboard)."
    }

    var trimmedToken: String { channelToken.trimmingCharacters(in: .whitespacesAndNewlines) }

    var safePort: Int { (1...65535).contains(gatewayPort) ? gatewayPort : 18790 }

    var baseURL: URL {
        URL(string: "http://\(cleanHost.isEmpty ? "127.0.0.1" : cleanHost):\(safePort)") ?? URL(string: "http://127.0.0.1:18790")!
    }

    var wsURL: URL {
        var comps = URLComponents()
        comps.scheme = "ws"
        comps.host = cleanHost.isEmpty ? "127.0.0.1" : cleanHost
        comps.port = safePort
        comps.path = "/ws"
        let token = trimmedToken
        if !token.isEmpty {
            comps.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        return comps.url ?? URL(string: "ws://127.0.0.1:18790/ws")!
    }

    var chatURL: URL { baseURL.appendingPathComponent("chat") }
    var healthURL: URL { baseURL.appendingPathComponent("health") }
    var toolsURL: URL { baseURL.appendingPathComponent("tools") }

    // MARK: - Persistence

    private static let storageKey = "ClaudeConfig"

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    static func load() -> ClaudeConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let config = try? JSONDecoder().decode(ClaudeConfig.self, from: data) else {
            return ClaudeConfig()
        }
        return config
    }
}
