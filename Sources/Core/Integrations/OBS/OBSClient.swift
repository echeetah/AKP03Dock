// <module id="Core.OBSClient" version="1.0.0" domain="DOM-OBS" layer="LAY-IO">
//   <purpose>OBS WebSocket v5 client: connect, authenticate, track recording/streaming/scene/mute, send requests.</purpose>
//   <context>Reconnects with a capped backoff and only after OBS has been configured once, so users without OBS see no background traffic.</context>
//   <map>
//     <symbol name="OBSClient">Native WebSocket client for OBS Studio (obs-websocket v5 protocol)</symbol>
//     <symbol name="OBSClient.updateConnectionSettings">Update connection settings and persist them (host/port to `UserDefaults`, password to</symbol>
//     <symbol name="OBSClient.connectIfConfigured">Connect at app launch, but only if OBS was configured in a previous session</symbol>
//     <symbol name="OBSClient.connect">Explicitly (re)connect. Resets auto-reconnect state so a fresh backoff sequence starts</symbol>
//     <symbol name="OBSClient.disconnect">Explicitly disconnect. Suppresses any further auto-reconnect attempts until `connect()`</symbol>
//     <symbol name="OBSClient.executeAction">public func executeAction(_ action: OBSAction) {</symbol>
//     <symbol name="OBSClient.sendRequest">public func sendRequest(type: String, data: [String: Any] = [:]) {</symbol>
//     <symbol name="OBSClient.computeAuth">public static func computeAuth(password: String, salt: String, challenge: String) -&gt; Strin</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import CryptoKit
import Combine

/// Native WebSocket client for OBS Studio (obs-websocket v5 protocol).
public class OBSClient: ObservableObject {
    
    @Published public var isConnected: Bool = false
    @Published public var isRecording: Bool = false
    @Published public var isStreaming: Bool = false
    @Published public var currentScene: String = ""
    @Published public var mutedInputs: Set<String> = []

    public var host: String = SettingsStore.shared.obsHost
    public var port: Int = SettingsStore.shared.obsPort
    public var password: String = SettingsStore.shared.obsPassword

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession

    // MARK: - Reconnect State

    /// True once the user has explicitly called `disconnect()`; suppresses auto-reconnect
    /// until the next explicit `connect()`.
    private var userInitiatedDisconnect: Bool = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt: Int = 0
    /// Backoff schedule in seconds; the last value repeats as a cap for further attempts.
    private let reconnectSchedule: [TimeInterval] = [2, 5, 10, 15]

    public init() {
        self.urlSession = URLSession(configuration: .default)
    }

    deinit {
        // Deliberately NOT calling `disconnect()`: it hops to the main queue to reset the
        // `@Published` flags, and capturing `self` in an escaping closure from inside `deinit`
        // resurrects a half-destroyed object — undefined behaviour that can crash on release.
        // Cancelling the socket and the reconnect task is all that actually needs to happen;
        // the published state dies with the object anyway.
        userInitiatedDisconnect = true
        reconnectTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
    }

    // MARK: - Persistence

    /// Update connection settings and persist them (host/port to `UserDefaults`, password to
    /// the Keychain), without connecting. Call `connect()` afterward to establish a session.
    public func updateConnectionSettings(host: String, port: Int, password: String) {
        self.host = host
        self.port = port
        self.password = password
        SettingsStore.shared.obsHost = host
        SettingsStore.shared.obsPort = port
        SettingsStore.shared.obsPassword = password
        SettingsStore.shared.obsConfigured = true
    }

    // MARK: - Connection Lifecycle

    /// True when OBS connection details have been saved at least once, i.e. the user has
    /// actually set OBS up. Used to decide whether to auto-connect at app launch: without
    /// this gate, every user who never touches OBS would get an endless background reconnect
    /// loop against a port nothing is listening on.
    public var hasStoredConfiguration: Bool {
        SettingsStore.shared.obsConfigured
    }

    /// Connect at app launch, but only if OBS was configured in a previous session.
    ///
    /// Without this, OBS-bound buttons and the recording/streaming status dots stayed dead
    /// after a login-launch until the user manually opened the configurator and pressed
    /// Connect — the same failure mode the device itself had before `start()` moved into the
    /// app delegate.
    public func connectIfConfigured() {
        guard hasStoredConfiguration else { return }
        print("[OBSClient] Auto-connecting to previously configured OBS at \(host):\(port)")
        connect()
    }

    /// Explicitly (re)connect. Resets auto-reconnect state so a fresh backoff sequence starts
    /// if this connection later drops unexpectedly.
    public func connect() {
        userInitiatedDisconnect = false
        reconnectAttempt = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        openSocket()
    }

    /// Explicitly disconnect. Suppresses any further auto-reconnect attempts until `connect()`
    /// is called again.
    public func disconnect() {
        userInitiatedDisconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket()
    }

    private func openSocket() {
        teardownSocket()

        guard let url = URL(string: "ws://\(host):\(port)") else { return }
        webSocketTask = urlSession.webSocketTask(with: url)
        webSocketTask?.resume()

        listenForMessages()
    }

    private func teardownSocket() {
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.isRecording = false
            self.isStreaming = false
        }
    }

    // MARK: - Auto-Reconnect

    /// Schedule a reconnect attempt with backoff, unless the user has explicitly disconnected
    /// or a reconnect is already pending.
    private func scheduleReconnect() {
        guard !userInitiatedDisconnect else { return }
        guard reconnectTask == nil else { return }

        let delay = reconnectSchedule[min(reconnectAttempt, reconnectSchedule.count - 1)]
        reconnectAttempt += 1

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self = self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            guard !self.userInitiatedDisconnect else { return }
            print("[OBSClient] Attempting to reconnect to OBS at \(self.host):\(self.port)...")
            self.openSocket()
        }
    }

    // MARK: - Message Loop

    private func listenForMessages() {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleIncomingJSON(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleIncomingJSON(text)
                    }
                @unknown default:
                    break
                }
                self.listenForMessages()

            case .failure(let error):
                print("[OBSClient] WebSocket error: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.isConnected = false
                }
                self.scheduleReconnect()
            }
        }
    }
    
    private func handleIncomingJSON(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = json["op"] as? Int,
              let d = json["d"] as? [String: Any] else { return }
        
        switch op {
        case 0: // Hello
            handleHello(d)
        case 2: // Identified
            reconnectAttempt = 0
            DispatchQueue.main.async {
                self.isConnected = true
                print("[OBSClient] Successfully authenticated & connected to OBS!")
            }
            fetchInitialState()
        case 5: // Event
            handleEvent(d)
        case 7: // RequestResponse
            handleResponse(d)
        default:
            break
        }
    }
    
    private func handleHello(_ d: [String: Any]) {
        var authString: String? = nil
        
        if let auth = d["authentication"] as? [String: Any],
           let salt = auth["salt"] as? String,
           let challenge = auth["challenge"] as? String {
            authString = generateAuthResponse(password: password, salt: salt, challenge: challenge)
        }
        
        var identifyPayload: [String: Any] = [
            "op": 1,
            "d": [
                "rpcVersion": 1,
                "eventSubscriptions": 0x7FFFFFFF // Subscribe to all events
            ] as [String: Any]
        ]
        
        if let authString = authString {
            var dataDict = identifyPayload["d"] as! [String: Any]
            dataDict["authentication"] = authString
            identifyPayload["d"] = dataDict
        }
        
        sendJSON(identifyPayload)
    }
    
    private func handleEvent(_ d: [String: Any]) {
        guard let eventType = d["eventType"] as? String,
              let eventData = d["eventData"] as? [String: Any] else { return }
        
        DispatchQueue.main.async {
            switch eventType {
            case "RecordStateChanged":
                if let active = eventData["outputActive"] as? Bool {
                    self.isRecording = active
                }
            case "StreamStateChanged":
                if let active = eventData["outputActive"] as? Bool {
                    self.isStreaming = active
                }
            case "CurrentProgramSceneChanged":
                if let scene = eventData["sceneName"] as? String {
                    self.currentScene = scene
                }
            case "InputMuteStateChanged":
                if let inputName = eventData["inputName"] as? String,
                   let muted = eventData["inputMuted"] as? Bool {
                    if muted {
                        self.mutedInputs.insert(inputName)
                    } else {
                        self.mutedInputs.remove(inputName)
                    }
                }
            default:
                break
            }
        }
    }
    
    private func handleResponse(_ d: [String: Any]) {
        guard let requestType = d["requestType"] as? String,
              let responseData = d["responseData"] as? [String: Any] else { return }
        
        DispatchQueue.main.async {
            if requestType == "GetRecordStatus", let active = responseData["outputActive"] as? Bool {
                self.isRecording = active
            }
            if requestType == "GetStreamStatus", let active = responseData["outputActive"] as? Bool {
                self.isStreaming = active
            }
            if requestType == "GetCurrentProgramScene", let scene = responseData["currentProgramSceneName"] as? String {
                self.currentScene = scene
            }
        }
    }
    
    private func fetchInitialState() {
        sendRequest(type: "GetRecordStatus")
        sendRequest(type: "GetStreamStatus")
        sendRequest(type: "GetCurrentProgramScene")
    }
    
    // MARK: - Commands
    
    public func executeAction(_ action: OBSAction) {
        switch action {
        case .toggleRecord:
            sendRequest(type: "ToggleRecord")
        case .toggleStream:
            sendRequest(type: "ToggleStream")
        case .switchScene(let sceneName):
            sendRequest(type: "SetCurrentProgramScene", data: ["sceneName": sceneName])
        case .toggleAudioMute(let sourceName):
            sendRequest(type: "ToggleInputMute", data: ["inputName": sourceName])
        }
    }
    
    public func sendRequest(type: String, data: [String: Any] = [:]) {
        let request: [String: Any] = [
            "op": 6,
            "d": [
                "requestType": type,
                "requestId": UUID().uuidString,
                "requestData": data
            ] as [String: Any]
        ]
        sendJSON(request)
    }
    
    private func sendJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let string = String(data: data, encoding: .utf8) else { return }
        webSocketTask?.send(.string(string)) { error in
            if let error = error {
                print("[OBSClient] Failed to send message: \(error)")
            }
        }
    }
    
    // MARK: - Auth Helper
    
    public static func computeAuth(password: String, salt: String, challenge: String) -> String {
        // Step 1: secret = Base64(SHA256(password + salt))
        let secretInput = password + salt
        let secretHash = SHA256.hash(data: Data(secretInput.utf8))
        let secretBase64 = Data(secretHash).base64EncodedString()
        
        // Step 2: response = Base64(SHA256(secretBase64 + challenge))
        let responseInput = secretBase64 + challenge
        let responseHash = SHA256.hash(data: Data(responseInput.utf8))
        return Data(responseHash).base64EncodedString()
    }
    
    private func generateAuthResponse(password: String, salt: String, challenge: String) -> String {
        Self.computeAuth(password: password, salt: salt, challenge: challenge)
    }
}
