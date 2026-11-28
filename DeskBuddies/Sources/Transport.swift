import Foundation

/// Sends and receives desk-buddy events. Implemented by the simulated demo
/// teammates and by the real Supabase connection.
protocol PresenceTransport: AnyObject {
    var onEvent: ((Event) -> Void)? { get set }
    var onStatus: ((String) -> Void)? { get set }
    func start(meId: String, teammates: [TeammateConfig])
    func send(_ event: Event)
    func stop()
}

/// The JSON sent over the channel. The Windows web version uses the same shape.
struct WireMessage: Codable {
    var v = 1
    var kind: String          // hello, state, started, wave, chat, avatar, frame
    var from: String
    var name: String?
    var to: String?
    var presence: String?
    var note: String?
    var track: String?
    var text: String?
    var image: String?        // base64 PNG
    var platform: String? = "mac"
}

/// Live connection through Supabase Realtime (broadcast on one channel per room).
/// Speaks the Phoenix channel protocol over a plain WebSocket, so no SDK is needed.
final class RealtimeTransport: PresenceTransport {
    var onEvent: ((Event) -> Void)?
    var onStatus: ((String) -> Void)?
    /// My name, read whenever a message goes out.
    var myName: () -> String = { "" }

    private let socketURL: URL
    private let topic: String
    private let clientId: String
    private var localMeId = "me"
    private var task: URLSessionWebSocketTask?
    private var ref = 0
    private var joinRef = "1"
    private var heartbeat: Timer?
    private var stopped = false
    private var joined = false
    private var knownNames: [String: String] = [:]
    /// Signed-in access for private rooms; nil means an old public room.
    private let auth: SupabaseAuth?
    private var tokenTimer: Timer?

    init?(projectURL: String, key: String, room: String, clientId: String, auth: SupabaseAuth?) {
        self.auth = auth
        var base = projectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        base = base.replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !r.isEmpty, base.hasPrefix("ws"),
              var comps = URLComponents(string: base + "/realtime/v1/websocket") else { return nil }
        comps.queryItems = [URLQueryItem(name: "apikey", value: k), URLQueryItem(name: "vsn", value: "1.0.0")]
        guard let url = comps.url else { return nil }
        socketURL = url
        topic = "realtime:" + r
        self.clientId = clientId
    }

    func start(meId: String, teammates: [TeammateConfig]) {
        localMeId = meId
        stopped = false
        connect()
    }

    func stop() {
        stopped = true
        heartbeat?.invalidate()
        tokenTimer?.invalidate()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    // MARK: Socket

    private func connect() {
        guard !stopped else { return }
        joined = false
        guard let auth else { open(token: nil); return }
        status("Signing in…")
        Task { @MainActor in
            do {
                let token = try await auth.accessToken()
                self.open(token: token)
            } catch {
                self.status("Couldn't sign in: \(error.localizedDescription)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.connect() }
            }
        }
    }

    private func open(token: String?) {
        guard !stopped else { return }
        status("Connecting…")
        let t = URLSession.shared.webSocketTask(with: socketURL)
        task = t
        t.resume()
        receive(on: t)
        ref += 1
        joinRef = String(ref)
        var payload: [String: Any] = ["config": ["broadcast": ["self": false, "ack": false],
                                                 "presence": ["key": clientId],
                                                 "private": token != nil]]
        if let token { payload["access_token"] = token }
        sendFrame(["topic": topic, "event": "phx_join", "ref": joinRef, "join_ref": joinRef, "payload": payload])
        // Private rooms: hand the server a fresh token before the old one expires.
        tokenTimer?.invalidate()
        if let auth {
            tokenTimer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let fresh = try? await auth.accessToken() else { return }
                    self.ref += 1
                    self.sendFrame(["topic": self.topic, "event": "access_token", "ref": String(self.ref),
                                    "join_ref": self.joinRef, "payload": ["access_token": fresh]])
                }
            }
        }
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.ref += 1
            self.sendFrame(["topic": "phoenix", "event": "heartbeat", "payload": [:], "ref": String(self.ref)])
        }
    }

    private func reconnectSoon() {
        guard !stopped else { return }
        heartbeat?.invalidate()
        status("Reconnecting…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.connect() }
    }

    private func receive(on t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self, t === self.task else { return }
            switch result {
            case .success(.string(let text)):
                DispatchQueue.main.async { self.handleFrame(text) }
                self.receive(on: t)
            case .success(.data(let data)):
                if let text = String(data: data, encoding: .utf8) { DispatchQueue.main.async { self.handleFrame(text) } }
                self.receive(on: t)
            case .success:
                self.receive(on: t)
            case .failure(let error):
                DispatchQueue.main.async {
                    self.status("Connection lost: \(error.localizedDescription)")
                    self.reconnectSoon()
                }
            }
        }
    }

    private func sendFrame(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { [weak self] error in
            if let error { DispatchQueue.main.async { self?.status("Send failed: \(error.localizedDescription)") } }
        }
    }

    private func status(_ s: String) { onStatus?(s) }

    private func handleFrame(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else { return }
        let payload = obj["payload"] as? [String: Any] ?? [:]
        switch event {
        case "phx_reply":
            guard (obj["ref"] as? String) == joinRef else { return }
            if (payload["status"] as? String) == "ok" {
                joined = true
                status("Connected")
                broadcast(WireMessage(kind: "hello", from: clientId))
            } else {
                let reason = ((payload["response"] as? [String: Any])?["reason"] as? String) ?? "join refused"
                if reason.localizedCaseInsensitiveContains("unauthorized") || reason.localizedCaseInsensitiveContains("permission") {
                    status("Not a member of this room")
                } else {
                    status("Couldn't join: \(reason)")
                }
            }
        case "phx_error", "phx_close":
            reconnectSoon()
        case "system":
            if (payload["status"] as? String) == "error" {
                status("Server error: \(payload["message"] as? String ?? "unknown")")
            }
        case "broadcast":
            guard let inner = payload["payload"] as? [String: Any],
                  let innerData = try? JSONSerialization.data(withJSONObject: inner),
                  let msg = try? JSONDecoder().decode(WireMessage.self, from: innerData) else { return }
            receive(msg)
        default:
            break
        }
    }

    // MARK: Events ↔ wire

    private func local(_ id: String?) -> String? {
        guard let id else { return nil }
        return id == clientId ? localMeId : id
    }

    private func remote(_ id: String) -> String { id == localMeId ? clientId : id }

    private func receive(_ m: WireMessage) {
        guard m.from != clientId else { return }
        let name = m.name ?? knownNames[m.from] ?? "Teammate"
        if m.kind == "hello" || knownNames[m.from] != name {
            knownNames[m.from] = name
            onEvent?(.hello(id: m.from, name: name, wantsReply: m.kind == "hello"))
        }
        switch m.kind {
        case "state":
            let p = Presence(rawValue: m.presence ?? "") ?? .working
            onEvent?(.presence(id: m.from, presence: p, note: m.note ?? "", track: m.track))
        case "started":
            onEvent?(.startedWorking(id: m.from))
        case "wave":
            if let to = local(m.to) { onEvent?(.wave(from: m.from, to: to)) }
        case "chat":
            if let text = m.text, !text.isEmpty { onEvent?(.message(from: m.from, to: local(m.to), text: text)) }
        case "avatar":
            if let b64 = m.image, let png = Data(base64Encoded: b64) { onEvent?(.avatar(id: m.from, png: png)) }
        default:
            break // "hello" handled above; "frame" is for web clients
        }
    }

    func send(_ event: Event) {
        var m: WireMessage
        switch event {
        case let .presence(_, presence, note, track):
            m = WireMessage(kind: "state", from: clientId, presence: presence.rawValue, note: note, track: track)
        case .startedWorking:
            m = WireMessage(kind: "started", from: clientId)
        case let .wave(_, to):
            m = WireMessage(kind: "wave", from: clientId, to: remote(to))
        case let .message(_, to, text):
            m = WireMessage(kind: "chat", from: clientId, to: to.map(remote), text: text)
        case let .frame(png):
            m = WireMessage(kind: "frame", from: clientId, image: png.base64EncodedString())
        case .avatar, .hello, .peek:
            return
        }
        broadcast(m)
    }

    private func broadcast(_ msg: WireMessage) {
        guard joined || msg.kind == "hello" else { return }
        var m = msg
        m.name = myName()
        guard let data = try? JSONEncoder().encode(m),
              let inner = try? JSONSerialization.jsonObject(with: data) else { return }
        ref += 1
        sendFrame(["topic": topic, "event": "broadcast", "ref": String(ref), "join_ref": joinRef,
                   "payload": ["type": "broadcast", "event": "msg", "payload": inner]])
    }
}
