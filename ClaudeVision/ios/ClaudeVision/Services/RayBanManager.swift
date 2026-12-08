import Foundation
import Combine
import UIKit
import MWDATCore
import MWDATCamera

@MainActor
class RayBanManager: NSObject, ObservableObject, FrameSource {

    // MARK: - FrameSource Protocol

    @Published var latestFrame: Data?
    @Published var latestImage: UIImage?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var connectionStatus: FrameSourceStatus = .disconnected
    @Published var frameCount: Int = 0

    let sourceType: FrameSourceType = .rayBan

    // MARK: - State

    @Published var glassesName: String = "Not Connected"
    @Published var hasActiveDevice: Bool = false
    @Published var registrationState: String = "unregistered"
    @Published var isRegistered: Bool = false

    // DAT SDK 1.x: DeviceSession -> Camera -> Stream
    private var deviceSession: DeviceSession?
    private var camera: Camera?
    private var deviceSelector: AutoDeviceSelector?
    private let sessionTokens = ListenerTokenBag()
    private let streamTokens = ListenerTokenBag()
    private var deviceMonitorTask: Task<Void, Never>?
    private var registrationTask: Task<Void, Never>?
    /// start() was asked for before registration finished; resume once registered.
    private var startAfterRegistration = false

    private var frameInterval: TimeInterval = 1.0
    private var jpegQuality: CGFloat = 0.5
    private var lastCaptureTime: Date = .distantPast

    // MARK: - Configuration

    func configure(frameInterval: TimeInterval = 1.0, jpegQuality: CGFloat = 0.5) {
        self.frameInterval = frameInterval
        self.jpegQuality = jpegQuality
    }

    // MARK: - Registration (MUST complete before streaming)

    func startMonitoringRegistration() {
        let wearables = Wearables.shared
        registrationTask = Task { @MainActor in
            for await state in wearables.registrationStateStream() {
                switch state {
                case .registered:
                    self.registrationState = "registered"
                    self.isRegistered = true
                    print("[RayBan] Registration complete")
                    if self.startAfterRegistration {
                        self.startAfterRegistration = false
                        try? self.start()
                    }
                case .registering:
                    self.registrationState = "registering"
                    print("[RayBan] Registration in progress...")
                case .available, .unavailable:
                    self.registrationState = "unregistered"
                    self.isRegistered = false
                    print("[RayBan] Not registered")
                @unknown default:
                    break
                }
            }
        }

        // Check current state
        let currentState = wearables.registrationState
        switch currentState {
        case .registered:
            isRegistered = true
            registrationState = "registered"
        case .registering:
            registrationState = "registering"
        case .available, .unavailable:
            registrationState = "unregistered"
        @unknown default:
            break
        }
    }

    func register() async {
        guard !isRegistered else {
            print("[RayBan] Already registered")
            return
        }

        do {
            print("[RayBan] Starting registration with Meta AI...")
            connectionStatus = .connecting
            try await Wearables.shared.startRegistration()
        } catch {
            print("[RayBan] Registration error: \(error)")
            connectionStatus = .error("Registration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - FrameSource Implementation

    func start() throws {
        guard !isRunning, deviceSelector == nil else { return }

        let wearables = Wearables.shared
        if wearables.registrationState == .registered {
            isRegistered = true
            registrationState = "registered"
        }
        guard isRegistered else {
            print("[RayBan] Not registered (state: \(wearables.registrationState)) — starting registration first")
            connectionStatus = .error("Approve VisionClaude in the Meta AI app (Settings → Connect Glasses via Meta AI).")
            startAfterRegistration = true
            Task { await register() }
            return
        }

        connectionStatus = .connecting
        let selector = AutoDeviceSelector(wearables: wearables)
        deviceSelector = selector

        // Create the session only once the selector has an active device;
        // creating it earlier fails with noEligibleDevice.
        deviceMonitorTask = Task { @MainActor in
            for await device in selector.activeDeviceStream() {
                self.hasActiveDevice = device != nil
                self.glassesName = device != nil ? "Ray-Ban Meta" : "No Device"
                print("[RayBan] Active device: \(device != nil)")
                if let id = device { self.logDevice(id) }
                if device != nil && self.deviceSession == nil {
                    await self.waitForAudioToSettle()
                    if self.deviceSession == nil, self.deviceSelector === selector {
                        self.startSession(with: selector)
                    }
                }
            }
        }
    }

    private var sessionAttempts = 0

    /// True when the app was built with VC_WIFI_STREAMING = YES (Config/Local.xcconfig). Xcode writes the
    /// value into Info.plist (VCWiFiStreaming) along with the `_bonjour._tcp` service Meta's SDK needs.
    static let usesWiFiStreaming: Bool =
        (Bundle.main.object(forInfoDictionaryKey: "VCWiFiStreaming") as? String)?.uppercased() == "YES"

    /// Meta: "the HFP route must be settled before the stream starts."
    /// Wait until the glasses mic is the input and the route has been quiet for 2s (max ~8s).
    private func waitForAudioToSettle() async {
        let audio = AudioSessionManager.shared
        for _ in 0..<16 {
            if audio.hasGlassesMic && Date().timeIntervalSince(audio.lastRouteChange) >= 2.0 { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        print("[RayBan] Audio settled (glasses mic: \(audio.hasGlassesMic)) — starting session")
    }

    private func logDevice(_ id: DeviceIdentifier) {
        guard let d = Wearables.shared.deviceForIdentifier(id) else {
            print("[RayBan] Device \(id): no metadata"); return
        }
        let compat = d.compatibility()
        print("[RayBan] Device '\(d.nameOrId())' type=\(d.deviceType()) link=\(d.linkState) compatibility=\(compat)")
        switch compat {
        case .deviceUpdateRequired:
            connectionStatus = .error("Glasses firmware update required — update them in the Meta AI app.")
        case .sdkUpdateRequired:
            connectionStatus = .error("Meta SDK update required for these glasses.")
        default: break
        }
    }

    private func startSession(with selector: AutoDeviceSelector) {
        sessionAttempts += 1
        let wearables = Wearables.shared
        do {
            let session = try wearables.createSession(deviceSelector: selector)
            deviceSession = session
            session.statePublisher.listen { [weak self] (state: DeviceSessionState) in
                Task { @MainActor [weak self] in self?.handleSessionState(state) }
            }.store(in: sessionTokens)
            session.errorPublisher.listen { [weak self] (error: DeviceSessionError) in
                Task { @MainActor [weak self] in
                    print("[RayBan] Session error: \(error)")
                    if error == .datAppOnTheGlassesUpdateRequired {
                        self?.connectionStatus = .error("Your glasses need a Meta software update. Opening Meta AI…")
                        try? await Wearables.shared.openDATGlassesAppUpdate()
                    } else {
                        self?.connectionStatus = .error(error.localizedDescription)
                    }
                }
            }.store(in: sessionTokens)
            print("[RayBan] Starting device session...")
            try session.start()
        } catch {
            print("[RayBan] Could not start session: \(error)")
            connectionStatus = .error(error.localizedDescription)
            deviceSession = nil
            sessionTokens.clear()
        }
    }

    private func handleSessionState(_ state: DeviceSessionState) {
        print("[RayBan] Session state: \(state)")
        switch state {
        case .started:
            if camera == nil { Task { await self.startCamera() } }
        case .stopped:
            streamTokens.clear()
            camera = nil
            deviceSession = nil
            sessionTokens.clear()
            isRunning = false
            if let sel = deviceSelector, sessionAttempts < 4 {
                connectionStatus = .connecting
                print("[RayBan] Session stopped; retrying (attempt \(sessionAttempts + 1)) in 3s")
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    await self.waitForAudioToSettle()
                    if self.deviceSession == nil, self.deviceSelector === sel { self.startSession(with: sel) }
                }
            } else {
                connectionStatus = .error("Glasses session keeps stopping. Turn the glasses off and on with the power switch, check Developer Mode in Meta AI, then reselect Meta Ray-Ban.")
            }
        default:
            break
        }
    }

    private func startCamera() async {
        guard let session = deviceSession, session.state == .started, camera == nil else { return }
        let wearables = Wearables.shared
        do {
            let status = try await wearables.checkPermissionStatus(.camera)
            print("[RayBan] Camera permission: \(status)")
            if status != .granted {
                print("[RayBan] Requesting camera permission (opens Meta AI)...")
                guard try await wearables.requestPermission(.camera) == .granted else {
                    connectionStatus = .error("Camera permission denied. Grant it in the Meta AI app.")
                    return
                }
            }
        } catch {
            print("[RayBan] Permission error: \(error)")
            connectionStatus = .error(error.localizedDescription)
            return
        }

        // Wi-Fi build (paid Apple team, VC_WIFI_STREAMING = YES): full 720x1280 @ 30fps, so Claude can
        // read small text. Bluetooth Classic (free Apple ID): 504x896 @ 15fps to fit the bandwidth.
        // Either way the SDK lowers quality on its own if the link can't keep up.
        let config = Self.usesWiFiStreaming
            ? StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 30)
            : StreamConfiguration(videoCodec: .raw, resolution: .medium, frameRate: 15)
        print("[RayBan] Requesting \(Self.usesWiFiStreaming ? "720x1280 @ 30fps (Wi-Fi build)" : "504x896 @ 15fps (Bluetooth build)")")
        do {
            guard let newCamera = try session.addCamera(config: config) else {
                connectionStatus = .error("Couldn't create the glasses camera. Try again.")
                return
            }
            camera = newCamera
            let stream = newCamera.stream

            stream.statePublisher.listen { [weak self] (state: StreamState) in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    print("[RayBan] Stream state: \(state)")
                    switch state {
                    case .streaming:
                        self.isRunning = true
                        self.sessionAttempts = 0
                        self.connectionStatus = .connected
                    case .stopped:
                        self.isRunning = false
                        self.streamTokens.clear()
                        self.camera?.stop()
                        self.camera = nil
                        if self.deviceSession != nil { self.connectionStatus = .disconnected }
                    default:
                        self.connectionStatus = .connecting
                    }
                }
            }.store(in: streamTokens)

            stream.videoFramePublisher.listen { [weak self] (frame: VideoFrame) in
                guard let image = frame.makeUIImage() else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.latestImage = image
                    self.frameCount += 1
                    let now = Date()
                    if now.timeIntervalSince(self.lastCaptureTime) >= self.frameInterval {
                        self.lastCaptureTime = now
                        if let jpeg = image.jpegData(compressionQuality: self.jpegQuality) {
                            self.latestFrame = jpeg
                            if self.frameCount < 5 || self.frameCount % 300 == 0 {
                                print("[RayBan] Frame \(self.frameCount) (\(jpeg.count) bytes)")
                            }
                        }
                    }
                }
            }.store(in: streamTokens)

            stream.errorPublisher.listen { [weak self] (error: StreamError) in
                Task { @MainActor [weak self] in
                    print("[RayBan] Stream error: \(error)")
                    self?.connectionStatus = .error(error.localizedDescription)
                }
            }.store(in: streamTokens)

            print("[RayBan] Starting camera stream...")
            stream.start()
        } catch {
            print("[RayBan] addCamera failed: \(error)")
            connectionStatus = .error(error.localizedDescription)
        }
    }

    func stop() {
        sessionAttempts = 0
        startAfterRegistration = false
        streamTokens.clear()
        camera?.stop()
        camera = nil
        let session = deviceSession
        deviceSession = nil
        sessionTokens.clear()
        session?.stop()
        deviceMonitorTask?.cancel()
        deviceMonitorTask = nil
        deviceSelector = nil
        isRunning = false
        connectionStatus = .disconnected
        latestFrame = nil
        latestImage = nil
        glassesName = "Not Connected"
        hasActiveDevice = false
    }

    func consumeFrame() -> Data? {
        return latestFrame
    }

    func cleanup() {
        stop()
        registrationTask?.cancel()
        registrationTask = nil
    }
}
