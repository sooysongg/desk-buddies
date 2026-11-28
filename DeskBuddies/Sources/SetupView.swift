import AppKit
import SwiftUI

/// Builds stand-in members showing every state for a member's Memoji.
enum StatePreview {
    static func members(from source: Member) -> [(String, Member)] {
        func make(_ p: Presence, gesture: Gesture? = nil, track: String? = nil) -> Member {
            let m = Member(id: "preview-\(source.id)-\(p.rawValue)-\(gesture?.rawValue ?? "")-\(track ?? "")",
                           name: source.name, load: false)
            m.avatars = source.avatars
            m.face = source.face
            m.deskFace = source.deskFace
            m.presence = p
            m.gesture = gesture
            m.track = track
            return m
        }
        return [
            ("Working", make(.working)),
            ("Music", make(.working, track: "Song")),
            ("Wave", make(.working, gesture: .wave)),
            ("Focus", make(.focus)),
            ("Meeting", make(.meeting)),
            ("Away", make(.away)),
            ("Done", make(.offline)),
        ]
    }
}

struct SetupView: View {
    @ObservedObject var state: AppState
    var onDone: () -> Void
    @State private var profileImage: NSImage? = MemojiProcessor.profilePicture()
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Your desk buddy").font(.title2.bold())

                memojiSection

                TextField("Your name", text: Binding(get: { state.me.name }, set: { state.setMyName($0) }))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)

                previewSection

                Divider()

                ConnectionSection(state: state)

                Divider()

                if !state.isLive || !state.teammates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.isLive ? "Teammates" : "Demo teammates").font(.headline)
                    Text(state.isLive
                         ? "Paste a Memoji onto a teammate to change how they look on your screen."
                         : "Simulated until we connect a server. Paste a Memoji for them, or leave them as initials.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(state.teammates) { m in TeammateRow(member: m, state: state) }
                Divider()
                }

                Picker("Show me as away after", selection: $state.profile.awayMinutes) {
                    Text("30 seconds (for testing)").tag(0.5)
                    Text("1 minute").tag(1.0)
                    Text("5 minutes").tag(5.0)
                    Text("10 minutes").tag(10.0)
                    Text("15 minutes").tag(15.0)
                }
                .frame(maxWidth: 360)
                Toggle("Share the song I'm listening to on Spotify", isOn: $state.profile.shareTrack)
                Toggle("Show me as in a meeting during calendar events", isOn: Binding(
                    get: { state.profile.useCalendar }, set: { state.setUseCalendar($0) }))
                Text("Messages that arrive during Focus or a meeting are shown when it ends.")
                    .font(.caption).foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Done") { onDone() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        }
        .frame(width: 620, height: 680)
    }

    // MARK: Sections

    @ViewBuilder private var previewSection: some View {
        if state.me.hasMemoji {
            VStack(alignment: .leading, spacing: 8) {
                Text("How you'll look").font(.headline)
                HStack(spacing: 10) {
                    ForEach(Array(StatePreview.members(from: state.me).enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 4) {
                            AvatarView(member: item.1, size: 54)
                            Text(item.0).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            }
        }
    }

    private var memojiSection: some View {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 10) {
                        VStack(spacing: 4) {
                            StickerWell(image: state.me.avatars[.desk],
                                        onImage: { useDesk($0) },
                                        onClear: { state.clearDesk(for: state.me) })
                                .frame(width: 120, height: 120)
                            Text("Behind the computer").font(.caption.bold())
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add the Memoji sticker where you're behind the computer. The app adds the rest: headphones, waving, and an empty laptop when you're away.")
                            .fixedSize(horizontal: false, vertical: true)
                        Text("In Messages: + → Stickers → Memoji, right-click the behind-the-computer sticker → Copy. Then click the big box and press ⌘V.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Open Messages") { openMessages() }
                        }
                        if let message {
                            Text(message).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
    }

    private func useDesk(_ data: Data) {
        message = state.setDesk(data, for: state.me) ? nil : "That didn't look like an image. Try copying the sticker again."
    }

    private func use(_ data: Data) {
        message = state.setMemoji(data, for: state.me) ? nil : "That didn't look like an image. Try copying the sticker again."
    }

    private func useProfilePicture() {
        guard let data = MemojiProcessor.liftedProfilePicture() else {
            message = "Couldn't separate your profile picture from its background."
            return
        }
        use(data)
    }

    private func openMessages() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.MobileSMS") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

private struct TeammateRow: View {
    @ObservedObject var member: Member
    let state: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StickerWell(image: member.avatars[.base],
                        onImage: { state.setMemoji($0, for: member) },
                        onClear: { state.clearMemoji(for: member) })
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Name", text: Binding(get: { member.name }, set: { member.name = $0; state.saveTeammates() }))
                    TextField("City", text: Binding(get: { member.city }, set: { member.city = $0; state.saveTeammates() }))
                }
            }
            .textFieldStyle(.roundedBorder)
        }
    }
}


// MARK: - Connection

private struct ConnectionSection: View {
    @ObservedObject var state: AppState
    @State private var url = ""
    @State private var key = ""
    @State private var inviteCode = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var exportMessage: String?
    @State private var mateName = ""
    @State private var mateAvatar: Data?

    private var projectFilled: Bool {
        ![url, key].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    private var connection: Connection? { state.profile.connection }
    private var hasPrivateRoom: Bool { connection?.isPrivate == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Connection").font(.headline)
                Spacer()
                Circle().fill(state.connectionStatus == "Connected" ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                Text(state.isLive ? state.connectionStatus : "Demo teammates").font(.caption).foregroundStyle(.secondary)
            }
            Text("Your Supabase project carries the live connection. Find the URL and publishable key under Project Settings → API. Rooms are private: only people you invite can join.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Project URL, e.g. https://abcd1234.supabase.co", text: $url)
                .disabled(hasPrivateRoom)
            TextField("Publishable or anon key", text: $key)
                .disabled(hasPrivateRoom)

            if hasPrivateRoom {
                HStack {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text("Private room").font(.callout)
                    Spacer()
                    Button("Copy invite code", action: copyInvite)
                        .help("For a teammate using the Mac or Windows app").disabled(busy)
                    Button("Leave room", role: .destructive) {
                        state.profile.connection = nil
                        state.reconnect()
                    }
                    .disabled(busy)
                }
            } else {
                if connection != nil {
                    Text("You're in an old open room that anyone with the file can join. Create a private room to replace it, then send new files to your teammates.")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Create private room", action: createRoom).disabled(!projectFilled || busy)
                    Text("or").foregroundStyle(.secondary)
                    TextField("Invite code", text: $inviteCode).frame(maxWidth: 140)
                    Button("Join", action: joinRoom)
                        .disabled(!projectFilled || busy || inviteCode.trimmingCharacters(in: .whitespaces).isEmpty)
                    if busy { ProgressView().controlSize(.small) }
                }
            }
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Windows teammate").font(.subheadline.bold())
                HStack(alignment: .top, spacing: 12) {
                    StickerWell(image: mateAvatar.flatMap { NSImage(data: $0) },
                                onImage: { mateAvatar = $0 },
                                onClear: { mateAvatar = nil })
                        .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Their name", text: $mateName).frame(maxWidth: 220)
                        Text("Paste their behind-the-computer Memoji in the box. It and the name are built into the file, so they only need to open it.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Create file for them…", action: export)
                            .disabled(!hasPrivateRoom || busy)
                    }
                }
            }
            .padding(.top, 4)
            if let exportMessage {
                Text(exportMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear {
            if let c = state.profile.connection { url = c.projectURL; key = c.key }
        }
    }

    /// My Memoji as the favicon of the file (they're looking at me).
    private func ownerIcon() -> String? {
        let slot: Slot = state.me.avatars[.desk] != nil ? .desk : .base
        guard let data = try? Data(contentsOf: Storage.avatarURL(member: state.me.id, slot: slot)),
              let src = NSImage(data: data), let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        guard let ctx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        return ctx.makeImage().flatMap(MemojiProcessor.pngData)?.base64EncodedString()
    }

    /// Keeps the picture small enough to send over the live channel.
    static func smallPNG(_ data: Data) -> Data? {
        guard let src = NSImage(data: data),
              let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let s = min(1, 256 / CGFloat(max(cg.width, cg.height)))
        let w = Int(CGFloat(cg.width) * s), h = Int(CGFloat(cg.height) * s)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage().flatMap(MemojiProcessor.pngData)
    }

    static func randomCode() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<10).map { _ in chars.randomElement()! })
    }

    // MARK: Rooms

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        errorText = nil
        Task { @MainActor in
            do { try await work() } catch { errorText = error.localizedDescription }
            busy = false
        }
    }

    private func createRoom() {
        run {
            let auth = SupabaseAuth(projectURL: url, key: key)
            let room = try await auth.rpcString("create_room")
            state.profile.connection = Connection(projectURL: url, key: key, room: room, isPrivate: true)
            state.reconnect()
        }
    }

    private func joinRoom() {
        run {
            let auth = SupabaseAuth(projectURL: url, key: key)
            let room = try await auth.rpcString("redeem_invite", ["c": inviteCode.trimmingCharacters(in: .whitespaces)])
            state.profile.connection = Connection(projectURL: url, key: key, room: room, isPrivate: true)
            inviteCode = ""
            state.reconnect()
        }
    }

    private func newInvite() async throws -> String {
        guard let c = connection, let auth = state.supabase else { throw SupabaseAuth.Failure.server("Not in a private room") }
        return try await auth.rpcString("create_invite", ["r": c.room])
    }

    private func copyInvite() {
        run {
            let code = try await newInvite()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
            exportMessage = "Invite code \(code) copied. It works once and expires in 14 days."
        }
    }

    /// Writes the web version with this project and a fresh invite built in.
    private func export() {
        run { try await writeFile(invite: try await newInvite()) }
    }

    @MainActor
    private func writeFile(invite: String) async throws {
        guard let c = state.profile.connection,
              let template = Bundle.main.url(forResource: "DeskBuddies", withExtension: "html"),
              var html = try? String(contentsOf: template, encoding: .utf8) else {
            exportMessage = "The web version is missing from the app bundle."
            return
        }
        func js(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        html = html.replacingOccurrences(of: "__SUPABASE_URL__", with: js(c.projectURL.trimmingCharacters(in: .whitespaces)))
            .replacingOccurrences(of: "__SUPABASE_KEY__", with: js(c.key.trimmingCharacters(in: .whitespaces)))
            .replacingOccurrences(of: "__ROOM__", with: "")
            .replacingOccurrences(of: "__INVITE__", with: js(invite))
            .replacingOccurrences(of: "__MATE_NAME__", with: js(mateName.trimmingCharacters(in: .whitespaces)))
            .replacingOccurrences(of: "__MATE_AVATAR__", with: mateAvatar.flatMap(Self.smallPNG)?.base64EncodedString() ?? "")
            .replacingOccurrences(of: "__OWNER_ICON__", with: ownerIcon() ?? "")
        let panel = NSSavePanel()
        let who = mateName.trimmingCharacters(in: .whitespaces)
        panel.nameFieldStringValue = who.isEmpty ? "Desk Buddies.html" : "Desk Buddies for \(who).html"
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            exportMessage = "Saved. Send this file to your teammate; they open it in Chrome or Edge."
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            exportMessage = "Couldn't save: \(error.localizedDescription)"
        }
    }
}
