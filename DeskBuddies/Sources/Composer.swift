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

private struct ComposerView: View {
    let placeholder: String
    let initial: String
    let changed: (String) -> Void
    let send: (String) -> Void
    let close: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.fill").foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit {
                    send(text)
                    close()
                }
                .onExitCommand { close() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 300)
        .modifier(GlassBackground())
        .padding(6)
        .onAppear {
            text = initial
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: text) { _, new in changed(new) }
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
        let kept = draft
        let view = ComposerView(placeholder: placeholder, initial: kept,
                                changed: { [weak self] in self?.draft = $0 },
                                send: { [weak self] text in self?.draft = ""; self?.state.sendMessage(text, to: target) },
                                close: { [weak self] in self?.draft = ""; self?.close() })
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
        let s = strip.panel.frame
        var origin = NSPoint(x: s.midX - size.width / 2, y: s.maxY + 4)
        if let screen = strip.panel.screen ?? NSScreen.main {
            origin.x = min(max(origin.x, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        }
        p.setFrameOrigin(origin)
        p.makeKeyAndOrderFront(nil)
        panel = p
        // Close when clicking elsewhere.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                object: p, queue: .main) { [weak self] _ in
            // Keep a half-written message; close only an empty box.
            if self?.draft.isEmpty ?? true { self?.close() }
        }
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
