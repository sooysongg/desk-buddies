import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A system-wide keyboard shortcut. Uses the Carbon hot-key API, which needs
/// no Accessibility permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var action: (() -> Void)?

    init(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x4442_4459), id: 1) // "DBDY"
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Panel that can take typing without activating the app (like Spotlight).
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// What the box shows about the person you're writing to.
private struct ComposerInfo {
    let name: String
    let status: String
    let details: String?
    let history: [ChatLine]
    let canWave: Bool
}

/// The one box: name and status, song/note, today's messages (on request) and
/// the message field with a wave button. Same look as the speech bubbles.
private struct ComposerView: View {
    let info: ComposerInfo?
    let placeholder: String
    let initial: String
    let changed: (String) -> Void
    let send: (String) -> Void
    let wave: () -> Void
    let close: () -> Void
    let resized: () -> Void
    let arrowOffset: CGFloat
    @State private var text = ""
    @State private var showHistory = false
    @State private var waved = false
    @FocusState private var focused: Bool

    private let fill = Color(white: 0.13).opacity(0.95)

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if let info {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(info.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(info.status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    if let details = info.details {
                        Text(details).font(.system(size: 11)).foregroundStyle(.white.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !info.history.isEmpty {
                        Button(showHistory ? "Hide messages" : "Today's messages (\(info.history.count))") {
                            showHistory.toggle()
                            DispatchQueue.main.async { resized(); focused = true }
                        }
                        .buttonStyle(.plain).font(.system(size: 11)).underline()
                        .foregroundStyle(.white.opacity(0.6))
                        if showHistory {
                            Divider().overlay(Color.white.opacity(0.15))
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(info.history.suffix(12).enumerated()), id: \.offset) { _, line in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(line.time).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                                        Text((line.mine ? "You: " : "") + line.text).font(.system(size: 11))
                                            .foregroundStyle(.white.opacity(line.mine ? 0.6 : 0.9))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    TextField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.14)))
                        .focused($focused)
                        .onSubmit { send(text); close() }
                        .onExitCommand { close() }
                    if info?.canWave == true {
                        Button { wave(); waved = true } label: {
                            Text("👋").font(.system(size: 13)).padding(.horizontal, 7).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain).disabled(waved).opacity(waved ? 0.5 : 1)
                        .help("Wave")
                    }
                }
                .padding(.top, info == nil ? 0 : 2)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(width: 260, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
            ComposerArrow().fill(fill).frame(width: 14, height: 7)
                .offset(x: arrowOffset)
        }
        .padding(4)
        .onAppear {
            text = initial
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: text) { _, new in changed(new) }
    }
}

private struct ComposerArrow: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Small floating text field above the strip for quick messages.
final class ComposerController {
    private let state: AppState
    /// What's typed so far (kept in sync by the view).
    fileprivate var draft = ""
    private let strip: StripController
    private var panel: NSPanel?
    private var hotKey: HotKey?
    private var resignObserver: Any?

    init(state: AppState, strip: StripController) {
        self.state = state
        self.strip = strip
        // ⌥ , (Option + comma) anywhere on the Mac.
        hotKey = HotKey(keyCode: kVK_ANSI_Comma, modifiers: optionKey) { [weak self] in self?.toggle() }
        state.openComposer = { [weak self] m in self?.show(to: m) }
        strip.composerFrame = { [weak self] in self?.panel?.frame }
    }

    func toggle() {
        if panel != nil { close() } else { show(to: nil) }
    }

    func show(to member: Member?) {
        closePanel()
        let target = member ?? (state.teammates.count == 1 ? state.teammates.first : nil)
        let placeholder = target.map { "Message \($0.name)…" } ?? "Message everyone…"
        let info = target.map { m in
            ComposerInfo(name: m.city.isEmpty ? m.name : "\(m.name) · \(m.city)", status: m.statusLabel,
                         details: m.statusDetails(shareTrack: true), history: state.history(with: m.id),
                         canWave: m.presence == .working)
        }
        // Centre the box over the person, clamped to the screen; the arrow points at them.
        let s = strip.panel.frame
        let anchorX = target.flatMap { strip.avatarMidX($0.id) } ?? s.midX
        let width: CGFloat = 268 // box + padding
        var x = anchorX - width / 2
        if let screen = strip.panel.screen ?? NSScreen.main {
            x = min(max(x, screen.frame.minX + 8), screen.frame.maxX - width - 8)
        }
        let arrow = max(-width / 2 + 20, min(anchorX - (x + width / 2), width / 2 - 20))
        let kept = draft
        let view = ComposerView(info: info, placeholder: placeholder, initial: kept,
                                changed: { [weak self] in self?.draft = $0 },
                                send: { [weak self] text in self?.draft = ""; self?.state.sendMessage(text, to: target) },
                                wave: { [weak self] in if let target { self?.state.wave(at: target) } },
                                close: { [weak self] in self?.draft = ""; self?.close() },
                                resized: { [weak self] in self?.refit() },
                                arrowOffset: arrow)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        p.setFrameOrigin(NSPoint(x: x, y: s.maxY - 2))
        p.makeKeyAndOrderFront(nil)
        panel = p
        // Close when clicking elsewhere, unless something has been typed.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                object: p, queue: .main) { [weak self] _ in
            if self?.draft.isEmpty ?? true { self?.close() }
        }
    }

    /// Grows or shrinks upward when today's messages are opened or closed.
    private func refit() {
        guard let p = panel, let host = p.contentView else { return }
        p.setFrame(NSRect(origin: p.frame.origin, size: host.fittingSize), display: true)
    }

    func close() {
        draft = ""
        closePanel()
    }

    private func closePanel() {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        panel?.close()
        panel = nil
    }
}
