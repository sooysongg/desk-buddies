import AppKit
import Combine
import SwiftUI

// MARK: - SwiftUI strip

private struct FramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

final class StripActions {
    var tapped: (Member) -> Void = { _ in }
    var framesChanged: ([String: CGRect]) -> Void = { _ in }
    var dragChanged: () -> Void = {}
    var dragEnded: () -> Void = {}
}

struct GlassBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 20))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

struct StripView: View {
    @ObservedObject var state: AppState
    let actions: StripActions
    static let avatarSize: CGFloat = 52

    var body: some View {
        HStack(spacing: 8) {
            ForEach(state.teammates) { m in
                AvatarView(member: m, size: Self.avatarSize)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: FramesKey.self, value: [m.id: g.frame(in: .named("strip"))])
                    })
                    .contentShape(Rectangle())
                    .onTapGesture { actions.tapped(m) }
                    .help(m.name)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .modifier(GlassBackground())
        .padding(6) // room for the glass edge
        .coordinateSpace(name: "strip")
        .onPreferenceChange(FramesKey.self) { actions.framesChanged($0) }
        .simultaneousGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { _ in actions.dragChanged() }
                .onEnded { _ in actions.dragEnded() }
        )
    }
}

// MARK: - Box colours (follow light and dark mode)

extension Color {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
    static let boxFill = adaptive(light: NSColor(white: 0.985, alpha: 0.98), dark: NSColor(white: 0.17, alpha: 0.98))
    static let boxBorder = adaptive(light: NSColor(white: 0, alpha: 0.10), dark: NSColor(white: 1, alpha: 0.12))
    static let chip = adaptive(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.10))
}

/// The box shape used by bubbles and the message box: fill, hairline border, soft shadow.
struct BoxBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.boxFill)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.boxBorder, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: 7, y: 2)
    }
}

// MARK: - Bubble view

struct BubbleView: View {
    let bubble: Bubble
    let dismiss: () -> Void
    /// Called when the box changes height (history opened/closed).
    var resized: () -> Void = {}
    @State private var showHistory = false

    /// Width that hugs the text (and buttons), wrapping only past 240 pt.
    static func width(for b: Bubble) -> CGFloat {
        func w(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
        var widest = w(b.title, .systemFont(ofSize: 12, weight: .semibold))
            + (b.trailing.map { w($0, .systemFont(ofSize: 11)) + 26 } ?? 0)
        for line in (b.subtitle ?? "").split(separator: "\n") {
            widest = max(widest, w(String(line), .systemFont(ofSize: 11)))
        }
        let buttons = b.actions.reduce(CGFloat(0)) { $0 + w($1.title, .systemFont(ofSize: 11, weight: .medium)) + 20 }
            + CGFloat(max(0, b.actions.count - 1)) * 6
        widest = max(widest, buttons)
        if !b.history.isEmpty { widest = max(widest, 196) }
        return min(ceil(widest) + 28, 240)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: bubble.trailing == nil ? .center : .leading, spacing: 6) {
                if let trailing = bubble.trailing {
                    // Info box: name left, status right, on one line.
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(bubble.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text(bubble.title).font(.system(size: 12, weight: bubble.isMessage ? .regular : .semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let sub = bubble.subtitle {
                    Text(sub).font(.system(size: 11)).foregroundStyle(.secondary)
                        .multilineTextAlignment(bubble.trailing == nil ? .center : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !bubble.history.isEmpty {
                    // Hidden until asked for, so a click doesn't always show old messages.
                    Button(showHistory ? "Hide messages" : "Today's messages (\(bubble.history.count))") {
                        showHistory.toggle()
                        DispatchQueue.main.async { resized() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .underline()
                    .foregroundStyle(.secondary)
                }
                if !bubble.history.isEmpty && showHistory {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(bubble.history.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(line.time).font(.system(size: 10)).foregroundStyle(.tertiary)
                                Text((line.mine ? "You: " : "") + line.text)
                                    .font(.system(size: 11))
                                    .foregroundStyle(line.mine ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if !bubble.actions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(bubble.actions) { a in
                            Button {
                                a.run(); dismiss()
                            } label: {
                                Text(a.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(a.primary ? Color.accentColor : Color.chip))
                                    .foregroundStyle(a.primary ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: Self.width(for: bubble))
            .background(BoxBackground())
            Triangle().fill(Color.boxFill).frame(width: 14, height: 7).offset(y: -0.5)
        }
        .padding(10)
        .contentShape(Rectangle())
        .onTapGesture {
            bubble.onTap?()
            dismiss()
        }
        .help(bubble.onTap != nil ? "Click to reply" : "")
    }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Panels

private func makePanel(size: NSSize) -> NSPanel {
    let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = .floating
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = true
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    return p
}

/// Owns the floating strip of teammates next to the Dock, and the speech bubbles above it.
final class StripController {
    let state: AppState
    let panel: NSPanel
    private let hosting: NSHostingView<StripView>
    private let actions = StripActions()
    private var frames: [String: CGRect] = [:]
    private var dragStartOrigin: NSPoint?
    private var dragStartMouse: NSPoint?
    private var justDragged = false
    private var bubblePanel: NSPanel?
    /// The message box's frame while it's open, so bubbles go above it instead of on top.
    var composerFrame: () -> NSRect? = { nil }
    private var clickMonitors: [Any] = []
    private var bubbleToken = 0
    private var bag = Set<AnyCancellable>()

    init(state: AppState) {
        self.state = state
        hosting = NSHostingView(rootView: StripView(state: state, actions: actions))
        panel = makePanel(size: hosting.fittingSize)
        panel.contentView = hosting

        actions.tapped = { [weak self] m in
            guard let self, !self.justDragged else { return }
            self.state.tapped(m)
        }
        actions.framesChanged = { [weak self] in self?.frames = $0 }
        actions.dragChanged = { [weak self] in self?.dragMoved() }
        actions.dragEnded = { [weak self] in self?.dragFinished() }

        state.$bubble.receive(on: RunLoop.main).sink { [weak self] b in
            if let b { self?.show(b) } else { self?.hideBubble() }
        }.store(in: &bag)
        state.$teammates.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.resize() }
        }.store(in: &bag)

        place()
        panel.orderFrontRegardless()
    }

    // MARK: Placement

    /// Default spot: right-hand side of the screen, vertically centred on the Dock.
    func defaultOrigin(for size: NSSize) -> NSPoint {
        guard let screen = NSScreen.main else { return .zero }
        let full = screen.frame, visible = screen.visibleFrame
        let dockHeight = visible.minY - full.minY
        let y = dockHeight > 0 ? full.minY + (dockHeight - size.height) / 2 + 2 : full.minY + 8
        return NSPoint(x: full.maxX - size.width - 16, y: max(full.minY, y))
    }

    func place() {
        let size = hosting.fittingSize
        if let saved = UserDefaults.standard.string(forKey: "stripOrigin") {
            let o = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -20, dy: -20).contains(o) }) {
                panel.setFrame(NSRect(origin: o, size: size), display: true)
                return
            }
        }
        panel.setFrame(NSRect(origin: defaultOrigin(for: size), size: size), display: true)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "stripOrigin")
        place()
    }

    private func resize() {
        let size = hosting.fittingSize
        var f = panel.frame
        f.origin.x += f.width - size.width // keep the right edge in place
        f.size = size
        panel.setFrame(f, display: true)
    }

    // MARK: Dragging

    private func dragMoved() {
        if dragStartOrigin == nil {
            dragStartOrigin = panel.frame.origin
            dragStartMouse = NSEvent.mouseLocation
            hideBubble()
        }
        guard let o = dragStartOrigin, let m = dragStartMouse else { return }
        let now = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: o.x + now.x - m.x, y: o.y + now.y - m.y))
        justDragged = true
    }

    private func dragFinished() {
        dragStartOrigin = nil
        dragStartMouse = nil
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "stripOrigin")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.justDragged = false }
    }

    // MARK: Bubbles

    private func show(_ bubble: Bubble) {
        hideBubble()
        var view = BubbleView(bubble: bubble) { [weak self] in self?.state.bubble = nil }
        view.resized = { [weak self] in self?.refitBubble() }
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = makePanel(size: size)
        p.level = .popUpMenu
        p.contentView = host

        // Point the bubble at the member's avatar (strip coordinates have a top-left origin).
        let strip = panel.frame
        let anchorX: CGFloat
        if let f = frames[bubble.memberId] {
            anchorX = strip.minX + f.midX
        } else {
            anchorX = strip.midX
        }
        // Arrow tip just above the strip, never over the avatars.
        let base = composerFrame().map { $0.maxY - 16 } ?? strip.maxY - 10
        var origin = NSPoint(x: anchorX - size.width / 2, y: base)
        if let screen = panel.screen ?? NSScreen.main {
            origin.x = min(max(origin.x, screen.frame.minX + 6), screen.frame.maxX - size.width - 6)
        }
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        bubblePanel = p
        watchOutsideClicks()

        bubbleToken += 1
        let token = bubbleToken
        DispatchQueue.main.asyncAfter(deadline: .now() + bubble.duration) { [weak self] in
            guard let self, self.bubbleToken == token else { return }
            self.state.bubble = nil
        }
    }

    /// A click anywhere outside the bubble closes it (clicks in other apps too).
    private func watchOutsideClicks() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.state.bubble = nil
        }) { clickMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let self, event.window !== self.bubblePanel { self.state.bubble = nil }
            return event
        }) { clickMonitors.append(local) }
    }

    /// Grows or shrinks the bubble upward when its history is opened or closed.
    private func refitBubble() {
        guard let p = bubblePanel, let host = p.contentView else { return }
        let size = host.fittingSize
        p.setFrame(NSRect(origin: p.frame.origin, size: size), display: true)
        // Give the reader time once they open it.
        bubbleToken += 1
        let token = bubbleToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.bubbleToken == token else { return }
            self.state.bubble = nil
        }
    }

    /// Screen x of a teammate's avatar centre, for pointing boxes at them.
    func avatarMidX(_ id: String) -> CGFloat? {
        frames[id].map { panel.frame.minX + $0.midX }
    }

    private func hideBubble() {
        guard let p = bubblePanel else { return }
        bubblePanel = nil
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        p.close()
    }
}

// MARK: - Dock icon

/// Draws my own avatar as the app's Dock icon and keeps it in sync with my status.
@MainActor
final class DockIconController {
    private let state: AppState
    private var bag = Set<AnyCancellable>()

    init(state: AppState) {
        self.state = state
        state.me.objectWillChange
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] in self?.render() }
            .store(in: &bag)
        render()
    }

    func render() {
        let renderer = ImageRenderer(content:
            AvatarView(member: state.me, size: 256, animated: false)
                .frame(width: 256, height: 256))
        renderer.scale = 2
        if let img = renderer.nsImage {
            NSApp.applicationIconImage = img
        }
    }
}
