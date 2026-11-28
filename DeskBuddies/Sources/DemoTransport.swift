import Foundation

/// Stand-in for a real network connection: simulates two teammates so the
/// prototype can be felt before there is a server. A real transport (for
/// example Supabase Realtime) would send and receive the same `Event`s.
final class DemoTransport: PresenceTransport {
    var onEvent: ((Event) -> Void)?
    var onStatus: ((String) -> Void)?
    private var meId = ""
    private var ids: [String] = []
    private var runToken = 0

    enum Action: CaseIterable {
        case startWork, note, music, backToWork, waveAtMe, away, doneForDay
        var title: String {
            switch self {
            case .startWork: return "Starts working"
            case .note: return "Writes a note"
            case .music: return "Plays music"
            case .backToWork: return "Back to work"
            case .waveAtMe: return "Waves at you"
            case .away: return "Steps away"
            case .doneForDay: return "Done for the day"
            }
        }
    }

    func start(meId: String, teammates: [TeammateConfig]) {
        self.meId = meId
        ids = teammates.map(\.id)
        playScript()
    }

    /// A gentle scripted day so things happen on their own.
    func playScript() {
        runToken += 1
        let token = runToken
        ids.forEach { emit(.presence(id: $0, presence: .offline, note: "", track: nil)) }
        guard ids.count >= 2 else { return }
        let a = 0, b = 1
        let script: [(Double, Action, Int)] = [
            (4, .startWork, a),
            (14, .startWork, b),
            (16, .note, b),
            (30, .music, a),
            (90, .backToWork, b),
            (120, .backToWork, a),
            (150, .waveAtMe, b),
            (200, .away, a),
            (260, .startWork, a),
        ]
        for (t, action, who) in script {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self, self.runToken == token else { return }
                self.trigger(action, teammate: who)
            }
        }
    }

    func trigger(_ action: Action, teammate index: Int) {
        guard ids.indices.contains(index) else { return }
        let id = ids[index]
        let notes = ["It's snowing again here in Oslo :)", "Deep in a design review", "Lunch was great today"]
        switch action {
        case .startWork:
            emit(.presence(id: id, presence: .working, note: "", track: nil))
            emit(.startedWorking(id: id))
        case .note:
            emit(.presence(id: id, presence: .working, note: notes[index % notes.count], track: nil))
        case .music:
            emit(.presence(id: id, presence: .working, note: "", track: "Lo-fi Focus – Study Beats"))
        case .backToWork:
            emit(.presence(id: id, presence: .working, note: "", track: nil))
        case .waveAtMe:
            emit(.wave(from: id, to: meId))
        case .away:
            emit(.presence(id: id, presence: .away, note: "", track: nil))
        case .doneForDay:
            emit(.presence(id: id, presence: .offline, note: "", track: nil))
        }
    }

    func stop() { runToken += 1 }

    /// Simulated teammates react to what I do.
    func send(_ event: Event) {
        switch event {
        case let .message(from, to, _):
            let who = to ?? ids.first
            if let who, ids.contains(who) {
                let replies = ["Sounds good!", "😊", "Give me 5 min", "Haha yes"]
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    self?.emit(.message(from: who, to: from, text: replies.randomElement()!))
                }
            }
        case let .wave(from, to) where ids.contains(to):
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.emit(.wave(from: to, to: from))
            }
        case let .startedWorking(from):
            if let first = ids.first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    self?.emit(.wave(from: first, to: from))
                }
            }
        default:
            break
        }
    }

    private func emit(_ e: Event) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(e) }
    }
}
