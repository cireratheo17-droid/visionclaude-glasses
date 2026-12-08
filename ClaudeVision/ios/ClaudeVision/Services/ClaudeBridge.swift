import Foundation
import AVFoundation

/// Bridges the iOS app to either:
/// - Channel mode (WebSocket → Claude Code session, uses ALL your MCP tools + skills)
/// - Gateway mode (REST → standalone gateway server, uses Claude API)
///
/// Channel mode is the default and preferred mode.
class ClaudeBridge: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    @Published var isConnected: Bool = false
    @Published var mode: ConnectionMode = .channel

    enum ConnectionMode: String {
        case channel  // WebSocket → Claude Code session
        case gateway  // REST → gateway server (fallback)
    }

    // Callbacks
    var onReply: ((String, String?) -> Void)?    // (text, audioURL?)
    var onStatus: ((String) -> Void)?
    var onThinking: ((String) -> Void)?
    var onDisconnect: (() -> Void)?

    private var webSocket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var config: ClaudeConfig
    private var conversationId: String?
    private var reconnectAttempts = 0
    private var isManualDisconnect = false
    private var pingTimer: Timer?
    /// Bumped on every new socket. Callbacks from an older socket are ignored, so one
    /// dropped connection schedules exactly one reconnect (the old code reconnected from
    /// both the receive error and the close delegate, and the reconnects multiplied).
    private var connectionGeneration = 0
    private var reconnectScheduled = false

    init(config: ClaudeConfig) {
        self.config = config
        super.init()
    }

    func updateConfig(_ config: ClaudeConfig) {
        self.config = config
    }

    // MARK: - Channel Mode (WebSocket)

    func connectWebSocket() {
        isManualDisconnect = false
        reconnectAttempts = 0
        openSocket()
    }

    /// Reconnect after the app comes back to the foreground or the network changes
    /// (e.g. Wi-Fi to cellular). Does nothing if the user disconnected on purpose.
    func reconnectIfNeeded() {
        guard !isManualDisconnect, !isConnected, webSocket != nil || reconnectAttempts > 0 else { return }
        reconnectAttempts = 0
        reconnectScheduled = false
        openSocket()
    }

    private func openSocket() {
        // Tear down any previous socket first so its callbacks can't fire a second reconnect.
        connectionGeneration += 1
        pingTimer?.invalidate()
        pingTimer = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil

        guard config.hostIsUsable else {
            print("[Bridge] Not connecting: host not set to the Mac")
            onStatus?("host_not_set")
            return
        }
        let wsURL = config.wsURL
        print("[Bridge] Connecting WebSocket to ws://\(config.cleanHost):\(config.safePort)/ws")  // token not logged

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.waitsForConnectivity = false
        sessionConfig.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: sessionConfig, delegate: self, delegateQueue: .main)
        self.urlSession = session
        var request = URLRequest(url: wsURL)
        if !config.trimmedToken.isEmpty {
            request.setValue("Bearer \(config.trimmedToken)", forHTTPHeaderField: "Authorization")
        }
        let task = session.webSocketTask(with: request)
        self.webSocket = task
        task.resume()
        receiveMessage(generation: connectionGeneration)
    }

    func disconnect() {
        isManualDisconnect = true
        connectionGeneration += 1
        reconnectScheduled = false
        pingTimer?.invalidate()
        pingTimer = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        isConnected = false
        onDisconnect?()
    }

    private func receiveMessage(generation: Int) {
        webSocket?.receive { [weak self] result in
            guard let self else { return }
            DispatchQueue.main.async {
                guard generation == self.connectionGeneration else { return }  // stale socket
                self.handleReceive(result, generation: generation)
            }
        }
    }

    private func handleReceive(_ result: Result<URLSessionWebSocketTask.Message, Error>, generation: Int) {
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleWebSocketMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleWebSocketMessage(text)
                    }
                @unknown default:
                    break
                }
                self.receiveMessage(generation: generation) // Keep listening
            case .failure(let error):
                print("[Bridge] WebSocket receive error: \(error)")
                self.connectionLost()
            }
    }

    /// The socket died (network switch, PC asleep, server restarted). Mark it and retry.
    private func connectionLost() {
        let wasConnected = isConnected
        isConnected = false
        pingTimer?.invalidate()
        pingTimer = nil
        if wasConnected { onStatus?("reconnecting") }
        attemptReconnect()
    }

    private func handleWebSocketMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch type {
            case "status":
                let status = json["status"] as? String ?? ""
                print("[Bridge] Status: \(status)")
                if status == "connected" {
                    self.isConnected = true
                    self.reconnectAttempts = 0
                    self.startPingTimer()
                }
                self.onStatus?(status)

            case "reply":
                let replyText = json["text"] as? String ?? ""
                let audioUrl = json["audio_url"] as? String
                let fullAudioUrl: String?
                if let audioPath = audioUrl {
                    // The server requires the channel token for /files/ too.
                    var comps = URLComponents(string: "http://\(self.config.cleanHost):\(self.config.safePort)\(audioPath)")
                    if !self.config.trimmedToken.isEmpty {
                        let existing = comps?.queryItems ?? []
                        comps?.queryItems = existing + [URLQueryItem(name: "token", value: self.config.trimmedToken)]
                    }
                    fullAudioUrl = comps?.url?.absoluteString
                } else {
                    fullAudioUrl = nil
                }
                print("[Bridge] Reply: \(replyText.prefix(80))...")
                self.onReply?(replyText, fullAudioUrl)

            case "thinking":
                let thinkText = json["text"] as? String ?? ""
                self.onThinking?(thinkText)

            default:
                break
            }
        }
    }

    // MARK: - Send Messages

    /// Send text + optional image via WebSocket (channel mode)
    /// Returns false if there is no open connection, so the caller doesn't wait for a reply that can't come.
    @discardableResult
    func sendMessage(text: String, image: Data? = nil, source: String = "iphone") -> Bool {
        guard mode == .channel else {
            // Fallback to REST
            Task { try? await chatREST(text: text, images: image.map { [$0] } ?? []) }
            return true
        }
        guard isConnected, let socket = webSocket else {
            print("[Bridge] Not sending: not connected")
            return false
        }

        var payload: [String: Any] = [
            "id": "ios-\(Date().timeIntervalSince1970)",
            "text": text,
            "source": source,
        ]

        if let imageData = image {
            payload["image"] = imageData.base64EncodedString()
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return false }

        socket.send(.string(jsonString)) { error in
            if let error {
                print("[Bridge] WebSocket send error: \(error)")
            }
        }

        print("[Bridge] Sent: \"\(text.prefix(60))\" source=\(source) image=\(image != nil)")
        return true
    }

    /// Upload image via HTTP multipart (for large images, avoids base64 bloat over WS)
    func uploadImage(text: String, image: Data, source: String = "iphone") async throws {
        let url = config.baseURL.appendingPathComponent("upload")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !config.trimmedToken.isEmpty {
            request.setValue("Bearer \(config.trimmedToken)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "VisionClaude-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        let fields: [(String, String)] = [
            ("id", "ios-\(Date().timeIntervalSince1970)"),
            ("text", text),
            ("source", source),
        ]
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(image)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body
        request.timeoutInterval = 30  // cellular uploads can be slow, but don't hang forever

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Upload failed")
        }
        print("[Bridge] Uploaded \(source) image (\(image.count / 1024)KB)")
    }

    // MARK: - Gateway Mode (REST fallback)

    func chatREST(text: String, images: [Data] = []) async throws -> ChatResponse {
        let base64Images = images.map { $0.base64EncodedString() }
        let request = ChatRequest(text: text, images: base64Images, conversation_id: conversationId)

        var urlRequest = URLRequest(url: config.chatURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 60
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: body)
        }

        let chatResponse = try JSONDecoder().decode(ChatResponse.self, from: data)
        conversationId = chatResponse.conversation_id
        return chatResponse
    }

    func checkHealth() async throws -> HealthResponse {
        let url = config.healthURL
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(HealthResponse.self, from: data)
    }

    // MARK: - Reconnection

    /// Keeps retrying (2s, 4s … up to 15s apart) until it reconnects or the user taps Disconnect.
    /// The old version reset its counter on every try, and gave up after 5 on paper only.
    private func attemptReconnect() {
        guard !isManualDisconnect, !reconnectScheduled else { return }
        reconnectScheduled = true
        reconnectAttempts += 1
        let delay = min(Double(reconnectAttempts) * 2.0, 15.0)
        print("[Bridge] Reconnecting in \(delay)s (attempt \(reconnectAttempts))")
        let generation = connectionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.reconnectScheduled, generation == self.connectionGeneration else { return }
            self.reconnectScheduled = false
            guard !self.isManualDisconnect else { return }
            self.openSocket()
        }
    }

    private func startPingTimer() {
        pingTimer?.invalidate()
        // 20s keeps cellular NATs from silently dropping the idle connection.
        let generation = connectionGeneration
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.webSocket?.sendPing { error in
                guard let error else { return }
                print("[Bridge] Ping failed: \(error)")
                DispatchQueue.main.async {
                    guard let self, generation == self.connectionGeneration else { return }
                    self.connectionLost()
                }
            }
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol proto: String?) {
        print("[Bridge] WebSocket opened")
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        print("[Bridge] WebSocket closed: \(closeCode)")
        guard webSocketTask === webSocket else { return }  // an old socket we already replaced
        connectionLost()
    }

    func resetConversation() {
        conversationId = nil
    }
}

enum ClaudeBridgeError: LocalizedError {
    case invalidResponse
    case serverError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from server"
        case .serverError(let code, let message):
            return "Server error (\(code)): \(message)"
        }
    }
}
