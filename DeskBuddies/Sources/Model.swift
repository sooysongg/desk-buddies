import AppKit
import Combine
import ImageIO
import SwiftUI

// MARK: - Basic types

/// What a person is doing, as everyone else sees it.
enum Presence: String, Codable {
    case working, focus, meeting, away, offline
}

/// Short-lived gestures that play on top of the presence.
enum Gesture: String, Codable {
    case wave, peek
}

/// Stored avatar images. `base` is the main Memoji (props are drawn on it);
/// `desk` is the optional Apple sticker of the person behind a computer.
/// (gen-* slots are leftovers from earlier experiments and get cleared on paste.)
enum Slot: String, CaseIterable, Codable {
    case base
    case desk
    /// Apple's laptop cut out of the `desk` sticker, used when nobody is at the desk.
    case deskLaptop = "desk-laptop"
    case music = "gen-music"
    case wave = "gen-wave"
}

/// Messages exchanged between teammates. Codable so a real network
/// transport can send them as JSON later.
enum Event: Codable {
    case presence(id: String, presence: Presence, note: String, track: String?)
    case startedWorking(id: String)
    case wave(from: String, to: String)
    case peek(from: String, to: String)
    /// Short message; `to == nil` means everyone.
    case message(from: String, to: String?, text: String)
    /// A teammate's Memoji (sent by the Windows version).
    case avatar(id: String, png: Data)
    /// A teammate appeared or renamed; `wantsReply` when they just joined.
    case hello(id: String, name: String, wantsReply: Bool)
    /// My rendered avatar, for clients that can't draw it themselves.
    case frame(png: Data)
}

// MARK: - Member

final class Member: ObservableObject, Identifiable {
    let id: String
    let isMe: Bool
    @Published var name: String
    @Published var city: String
    @Published var presence: Presence = .offline
    @Published var note: String = ""
    @Published var track: String?
    @Published var gesture: Gesture?
    @Published var avatars: [Slot: NSImage] = [:]
    /// Face rectangle in the avatar image, normalised with a top-left origin.
    @Published var face: CGRect?
    /// Face rectangle in the `desk` sticker.
    @Published var deskFace: CGRect?
    private var gestureToken = 0

    init(id: String, name: String, city: String = "", isMe: Bool = false, load: Bool = true) {
        self.id = id
        self.name = name
        self.city = city
        self.isMe = isMe
        guard load else { return }
        self.avatars = Storage.loadAvatars(member: id)
        self.face = Storage.loadFace(member: id)
        self.deskFace = Storage.loadFace(member: id, file: "desk-face")
        if avatars[.desk] == nil, let data = try? Data(contentsOf: Storage.avatarURL(member: id, slot: .base)),
           AppState.storeIfDeskSticker(data, member: self) {
            Storage.removeAvatar(member: id, slot: .base)
            Storage.removeFace(member: id)
            avatars[.base] = nil
            face = nil
        }
        // Avatars saved before face detection existed: process them once.
        if face == nil, avatars[.music] == nil,
           let data = try? Data(contentsOf: Storage.avatarURL(member: id, slot: .base)),
           let prepared = MemojiProcessor.prepare(data) {
            Storage.saveAvatar(prepared.png, member: id, slot: .base)
            Storage.saveFace(prepared.face, member: id)
            avatars[.base] = NSImage(data: prepared.png)
            face = prepared.face
        }
    }

    var hasMemoji: Bool { avatars[.base] != nil || avatars[.desk] != nil }

    /// Plays a gesture for a few seconds.
    func play(_ g: Gesture, for seconds: Double = 4) {
        gestureToken += 1
        let token = gestureToken
        gesture = g
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.gestureToken == token else { return }
            self.gesture = nil
        }
    }

    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    /// Short status for the right side of the info box.
    var statusLabel: String {
        switch presence {
        case .working: return "Working"
        case .focus: return "Focus"
        case .meeting: return "In a meeting"
        case .away: return "Away"
        case .offline: return "Done for today"
        }
    }

    /// Extra lines under the name: the song and the note.
    func statusDetails(shareTrack: Bool) -> String? {
        var lines: [String] = []
        if presence == .working, shareTrack, let track { lines.append("🎧 \(track)") }
        if !note.isEmpty { lines.append("“\(note)”") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

// MARK: - Bubbles

struct BubbleAction: Identifiable {
    let id = UUID()
    let title: String
    let primary: Bool
    let run: () -> Void
}

/// One line of today's conversation with a teammate.
struct ChatLine: Codable {
    let mine: Bool
    let text: String
    let time: String
}

struct Bubble: Identifiable {
    let id = UUID()
    let memberId: String
    let title: String
    var subtitle: String? = nil
    var actions: [BubbleAction] = []
    var duration: Double = 8
    /// Status shown right-aligned on the title line (info boxes); makes the box left-aligned.
    var trailing: String? = nil
    /// Plain message text (no bold title); clicking the bubble runs `onTap`.
    var isMessage = false
    var onTap: (() -> Void)? = nil
    /// Today's conversation, shown in the info box.
    var history: [ChatLine] = []
}

// MARK: - App state

final class AppState: ObservableObject {
    @Published var me: Member
    @Published var teammates: [Member]
    @Published var bubble: Bubble?
    @Published var profile: Profile {
        didSet {
            Storage.saveProfile(profile)
            monitor.awayAfter = profile.awayMinutes * 60
            pushMyPresence()
        }
    }

    private(set) var transport: PresenceTransport
    /// Simulated teammates, used when no server is set up.
    private(set) var demo: DemoTransport?
    @Published var connectionStatus = "Not connected"
    /// Signed-in Supabase access for the current private room.
    private(set) var supabase: SupabaseAuth?
    /// Opens the message composer (set by the app delegate).
    var openComposer: (Member?) -> Void = { _ in }
    let monitor = SelfMonitor()
    private var lastSeen: [String: Date] = [:]
    private var timers: [Timer] = []
    private var frameWork: DispatchWorkItem?
    private var meObserver: AnyCancellable?

    /// What I picked myself: working or focus.
    private(set) var chosenPresence: Presence = .working
    private var isIdle = false
    private var inMeeting = false
    let calendar = CalendarMonitor()
    /// Today's conversations per teammate (both ways), kept on this Mac only.
    private var chatLog: [String: [ChatLine]] = Storage.loadChat(day: AppState.today)
    private var chatDay = AppState.today

    private func remember(_ memberId: String, mine: Bool, _ text: String) {
        if chatDay != Self.today { chatLog = [:]; chatDay = Self.today }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        chatLog[memberId, default: []].append(ChatLine(mine: mine, text: text, time: f.string(from: Date())))
        chatLog[memberId] = Array(chatLog[memberId, default: []].suffix(100))
        Storage.saveChat(chatLog, day: chatDay)
    }

    func history(with memberId: String) -> [ChatLine] {
        chatDay == Self.today ? chatLog[memberId, default: []] : []
    }

    /// Messages that arrived while I was in Focus or a meeting; shown afterwards.
    private var held: [(member: Member, text: String)] = []
    private var doneForToday: Bool {
        get { UserDefaults.standard.string(forKey: "doneDay") == Self.today }
        set { UserDefaults.standard.set(newValue ? Self.today : nil, forKey: "doneDay") }
    }

    static var today: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
    }

    init() {
        let profile = Storage.loadProfile()
        self.profile = profile
        self.me = Member(id: "me", name: profile.name, isMe: true)
        let demo = DemoTransport()
        self.demo = demo
        self.transport = demo
        self.teammates = []
        if !configureTransport() {
            self.teammates = profile.teammates.map { Member(id: $0.id, name: $0.name, city: $0.city) }
        }
    }

    var isLive: Bool { demo == nil }

    /// Uses the Supabase connection when it is filled in, otherwise the demo.
    @discardableResult
    private func configureTransport() -> Bool {
        guard let c = profile.connection else { supabase = nil; return false }
        let auth = c.isPrivate == true ? SupabaseAuth(projectURL: c.projectURL, key: c.key) : nil
        guard let live = RealtimeTransport(projectURL: c.projectURL, key: c.key, room: c.room,
                                           clientId: profile.clientId, auth: auth)
        else { supabase = nil; return false }
        supabase = auth
        live.myName = { [weak self] in self?.me.name ?? "" }
        demo = nil
        transport = live
        return true
    }

    /// Re-reads the connection settings and reconnects (or falls back to the demo).
    func reconnect() {
        transport.stop()
        bubble = nil
        lastSeen = [:]
        if configureTransport() {
            teammates = []
        } else {
            let d = DemoTransport()
            demo = d
            transport = d
            connectionStatus = "Not connected"
            teammates = profile.teammates.map { Member(id: $0.id, name: $0.name, city: $0.city) }
        }
        startTransport()
    }

    private func startTransport() {
        transport.onEvent = { [weak self] in self?.handle($0) }
        transport.onStatus = { [weak self] in self?.connectionStatus = $0 }
        transport.start(meId: me.id, teammates: profile.teammates)
        pushMyPresence()
        sendFrame()
    }

    func start() {
        startTransport()
        // Keep peers up to date, and notice when they disappear.
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, self.isLive else { return }
            self.pushMyPresence()
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, self.isLive else { return }
            for m in self.teammates where Date().timeIntervalSince(self.lastSeen[m.id] ?? .distantPast) > 150 {
                if m.presence != .offline { m.presence = .offline }
            }
        })
        // Send a fresh picture of me whenever I change.
        meObserver = me.objectWillChange.sink { [weak self] in self?.scheduleFrame() }

        monitor.awayAfter = profile.awayMinutes * 60
        monitor.onIdleChanged = { [weak self] idle in
            self?.isIdle = idle
            self?.pushMyPresence()
        }
        monitor.onTrackChanged = { [weak self] track in
            self?.me.track = track
            self?.pushMyPresence()
        }
        monitor.onFirstActivityToday = { [weak self] in self?.startDay() }
        monitor.start()

        calendar.onMeetingChanged = { [weak self] busy in
            self?.inMeeting = busy
            self?.pushMyPresence()
        }
        if profile.useCalendar { calendar.start() }

        if doneForToday {
            pushMyPresence()
        } else {
            startDay()
        }
    }

    // MARK: My own status

    var effectivePresence: Presence {
        if doneForToday { return .offline }
        if inMeeting { return .meeting }
        if isIdle { return .away }
        return chosenPresence
    }

    func startDay() {
        guard UserDefaults.standard.string(forKey: "startedDay") != Self.today || me.presence == .offline else {
            pushMyPresence(); return
        }
        UserDefaults.standard.set(Self.today, forKey: "startedDay")
        doneForToday = false
        chosenPresence = .working
        pushMyPresence()
        me.play(.wave)
        transport.send(.startedWorking(id: me.id))
    }

    func choose(_ p: Presence) {
        if doneForToday { doneForToday = false }
        chosenPresence = p
        pushMyPresence()
    }

    func finishDay() {
        doneForToday = true
        pushMyPresence()
    }

    func setNote(_ note: String) {
        me.note = note
        pushMyPresence()
    }

    func setMyName(_ name: String) {
        me.name = name
        profile.name = name
    }

    func pushMyPresence() {
        let p = effectivePresence
        if me.presence != p { me.presence = p }
        transport.send(.presence(id: me.id, presence: p, note: me.note,
                                 track: profile.shareTrack ? me.track : nil))
        if !isQuiet { showHeldMessages() }
    }

    /// Focus and meetings are quiet: no pop-ups until they end.
    var isQuiet: Bool { effectivePresence == .focus || effectivePresence == .meeting }

    func setUseCalendar(_ on: Bool) {
        profile.useCalendar = on
        if on { calendar.start() } else { calendar.stop(); inMeeting = false; pushMyPresence() }
    }

    /// Shows what arrived during Focus or a meeting, one sender at a time.
    private func showHeldMessages() {
        guard !held.isEmpty else { return }
        var order: [Member] = []
        var texts: [String: [String]] = [:]
        for h in held {
            if texts[h.member.id] == nil { order.append(h.member) }
            texts[h.member.id, default: []].append(h.text)
        }
        held = []
        for (i, m) in order.enumerated() {
            let text = texts[m.id, default: []].joined(separator: "\n")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(i) * 8) { [weak self] in
                self?.bubble = Bubble(memberId: m.id, title: text, duration: 15, isMessage: true,
                                      onTap: { [weak self] in self?.openComposer(m) })
            }
        }
    }

    // MARK: Pictures for the web version

    private func scheduleFrame() {
        guard isLive else { return }
        frameWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sendFrame() }
        frameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func sendFrame() {
        guard isLive else { return }
        MainActor.assumeIsolated {
            let r = ImageRenderer(content: AvatarView(member: me, size: 96, animated: false).frame(width: 96, height: 112, alignment: .bottom))
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                transport.send(.frame(png: png))
            }
        }
    }

    // MARK: Messages

    func sendMessage(_ text: String, to member: Member?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        transport.send(.message(from: me.id, to: member?.id, text: t))
        for m in (member.map { [$0] } ?? teammates) { remember(m.id, mine: true, t) }
        let target = member ?? teammates.first
        if let target {
            switch target.presence {
            case .focus, .meeting:
                let why = target.presence == .focus ? "focus" : "meeting"
                bubble = Bubble(memberId: target.id, title: "Sent. \(target.name) sees it after their \(why).", duration: 4)
            default:
                bubble = Bubble(memberId: target.id, title: "You: \(t)", duration: 3)
            }
        }
    }

    // MARK: Avatars & teammates

    /// Crops the Memoji, finds the face and saves both. Returns false if the image was unusable.
    @discardableResult
    func setMemoji(_ data: Data, for member: Member) -> Bool {
        // A sticker with Apple's laptop goes to the desk slot instead.
        if Self.storeIfDeskSticker(data, member: member) {
            objectWillChange.send()
            return true
        }
        guard let prepared = MemojiProcessor.prepare(data) else { return false }
        clearMemoji(for: member)
        Storage.saveAvatar(prepared.png, member: member.id, slot: .base)
        Storage.saveFace(prepared.face, member: member.id)
        member.avatars[.base] = NSImage(data: prepared.png)
        member.face = prepared.face
        objectWillChange.send()
        return true
    }

    func clearMemoji(for member: Member) {
        for slot in Slot.allCases where slot != .desk && slot != .deskLaptop {
            Storage.removeAvatar(member: member.id, slot: slot)
            member.avatars[slot] = nil
        }
        Storage.removeFace(member: member.id)
        member.face = nil
        objectWillChange.send()
    }

    /// Saves the "behind the computer" sticker, kept whole so Apple's laptop stays in view.
    @discardableResult
    func setDesk(_ data: Data, for member: Member) -> Bool {
        guard Self.storeDesk(data, member: member) else { return false }
        objectWillChange.send()
        return true
    }

    /// Saves the sticker to the desk slot if it contains Apple's laptop.
    static func storeIfDeskSticker(_ data: Data, member: Member) -> Bool {
        guard let fitted = MemojiProcessor.fitWhole(data),
              let src = CGImageSourceCreateWithData(fitted.png as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              MemojiProcessor.cutLaptop(cg) != nil else { return false }
        return storeDesk(data, member: member)
    }

    @discardableResult
    static func storeDesk(_ data: Data, member: Member) -> Bool {
        guard let fitted = MemojiProcessor.fitWhole(data) else { return false }
        Storage.saveAvatar(fitted.png, member: member.id, slot: .desk)
        if let face = fitted.face {
            Storage.saveFace(face, member: member.id, file: "desk-face")
        } else {
            Storage.removeFace(member: member.id, file: "desk-face")
        }
        member.avatars[.desk] = NSImage(data: fitted.png)
        member.deskFace = fitted.face
        if let src = CGImageSourceCreateWithData(fitted.png as CFData, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
           let laptop = MemojiProcessor.cutLaptop(cg), let png = MemojiProcessor.pngData(laptop) {
            Storage.saveAvatar(png, member: member.id, slot: .deskLaptop)
            member.avatars[.deskLaptop] = NSImage(data: png)
        } else {
            Storage.removeAvatar(member: member.id, slot: .deskLaptop)
            member.avatars[.deskLaptop] = nil
        }
        return true
    }

    func clearDesk(for member: Member) {
        Storage.removeAvatar(member: member.id, slot: .deskLaptop)
        member.avatars[.deskLaptop] = nil
        Storage.removeAvatar(member: member.id, slot: .desk)
        Storage.removeFace(member: member.id, file: "desk-face")
        member.avatars[.desk] = nil
        member.deskFace = nil
        objectWillChange.send()
    }

    func saveTeammates() {
        profile.teammates = teammates.map {
            TeammateConfig(id: $0.id, name: $0.name, city: $0.city)
        }
    }

    func member(_ id: String) -> Member? {
        id == me.id ? me : teammates.first { $0.id == id }
    }

    // MARK: Interactions

    func tapped(_ m: Member) {
        guard !m.isMe else { return }
        // Peek is paused for now (it looked odd); the event type stays for later.
        var actions: [BubbleAction] = []
        if m.presence == .working {
            actions.append(BubbleAction(title: "Wave", primary: false) { [weak self] in self?.wave(at: m) })
        }
        // Clicking someone goes straight to typing; status and today's conversation show above.
        openComposer(m)
        let title = m.city.isEmpty ? m.name : "\(m.name) · \(m.city)"
        let lines = history(with: m.id)
        bubble = Bubble(memberId: m.id, title: title, subtitle: m.statusDetails(shareTrack: true),
                        actions: actions, duration: lines.isEmpty ? 6 : 15, trailing: m.statusLabel,
                        history: Array(lines.suffix(8)))
    }

    func wave(at m: Member) {
        me.play(.wave, for: 3)
        transport.send(.wave(from: me.id, to: m.id))
    }

    // MARK: Incoming events

    /// Finds or creates the teammate a live message came from.
    @discardableResult
    private func ensureMember(_ id: String, name: String? = nil) -> Member? {
        guard id != me.id else { return nil }
        lastSeen[id] = Date()
        if let m = teammates.first(where: { $0.id == id }) {
            if let name, m.name != name { m.name = name }
            return m
        }
        guard isLive else { return nil }
        let m = Member(id: id, name: name ?? "Teammate")
        m.presence = .working
        teammates.append(m)
        return m
    }

    func handle(_ event: Event) {
        switch event {
        case let .hello(id, name, wantsReply):
            ensureMember(id, name: name)
            if wantsReply {
                pushMyPresence()
                sendFrame()
            }
            return
        case let .avatar(id, png):
            if let m = ensureMember(id) { setMemoji(png, for: m) }
            return
        case let .message(from, to, text):
            guard to == nil || to == me.id, let m = ensureMember(from) else { return }
            remember(m.id, mine: false, text)
            if isQuiet { held.append((m, text)); return }
            // The bubble sits above the sender, so no name; click it to reply.
            bubble = Bubble(memberId: m.id, title: text, duration: 15, isMessage: true,
                            onTap: { [weak self] in self?.openComposer(m) })
            return
        case .frame:
            return
        default:
            break
        }
        switch event {
        case let .presence(id, presence, note, track):
            guard let m = (isLive ? ensureMember(id) : member(id)), !m.isMe else { return }
            m.presence = presence
            m.note = note
            m.track = track

        case let .startedWorking(id):
            guard let m = member(id), !m.isMe else { return }
            m.play(.wave)
            guard !isQuiet else { return }
            bubble = Bubble(memberId: m.id, title: "\(m.name) just started working",
                            actions: [BubbleAction(title: "Wave back", primary: true) { [weak self] in self?.wave(at: m) }],
                            duration: 10)

        case let .wave(from, to):
            guard to == me.id, let m = member(from) else { return }
            m.play(.wave, for: 3)
            guard !isQuiet else { return }
            bubble = Bubble(memberId: m.id, title: "\(m.name) waved at you 👋", duration: 5)

        case .peek:
            break // paused for now


        case .message, .avatar, .hello, .frame:
            break // handled above
        }
    }
}
