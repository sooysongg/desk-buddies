// Memoji Probe — checks whether Memoji stickers / Genmoji inserted from the
// macOS emoji picker reach an app as usable images (via NSAdaptiveImageGlyph
// or a plain text attachment), and previews them floating near the Dock.

import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Image helpers

struct ImageInfo {
    let best: CGImage?
    let summary: String
}

func analyze(_ data: Data) -> ImageInfo {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else {
        return ImageInfo(best: nil, summary: "unreadable image data (\(data.count) bytes)")
    }
    let count = CGImageSourceGetCount(src)
    var best: CGImage?
    var sizes: [String] = []
    for i in 0..<count {
        guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
        sizes.append("\(img.width)×\(img.height)")
        if best == nil || img.width > best!.width { best = img }
    }
    let type = (CGImageSourceGetType(src) as String?) ?? "?"
    let alpha = best.map(hasAlpha) ?? false
    let kb = String(format: "%.0f KB", Double(data.count) / 1024)
    return ImageInfo(
        best: best,
        summary: "\(type) · \(kb) · \(count) image(s): \(sizes.joined(separator: ", ")) · transparent: \(alpha ? "yes" : "no")"
    )
}

func hasAlpha(_ img: CGImage) -> Bool {
    switch img.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: return false
    default: return true
    }
}

func pngData(_ img: CGImage) -> Data? {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, img, nil)
    return CGImageDestinationFinalize(dest) ? out as Data : nil
}

func checkerboard() -> NSColor {
    let s: CGFloat = 8
    let img = NSImage(size: NSSize(width: s * 2, height: s * 2), flipped: false) { _ in
        NSColor(white: 0.85, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: s * 2, height: s * 2).fill()
        NSColor(white: 0.70, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: s, height: s).fill()
        NSRect(x: s, y: s, width: s, height: s).fill()
        return true
    }
    return NSColor(patternImage: img)
}

// MARK: - Floating "buddy" preview near the Dock

enum BuddyPanels {
    static var panels: [NSPanel] = []

    static func show(_ img: CGImage) {
        guard let screen = NSScreen.main else { return }
        let size: CGFloat = 64
        let vf = screen.visibleFrame // excludes Dock and menu bar
        let x = vf.maxX - 24 - size - CGFloat(panels.count) * (size + 6)
        let y = vf.minY + 8
        let panel = NSPanel(
            contentRect: NSRect(x: x, y: y, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        let iv = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        iv.image = NSImage(cgImage: img, size: .zero)
        iv.imageScaling = .scaleProportionallyUpOrDown
        panel.contentView = iv
        panel.orderFrontRegardless()
        panels.append(panel)
    }

    static func clear() {
        panels.forEach { $0.close() }
        panels.removeAll()
    }
}

// MARK: - Text view that logs what arrives on paste

final class ProbeTextView: NSTextView {
    var onPaste: (([String]) -> Void)?
    override var supportsAdaptiveImageGlyph: Bool { true }
    override func paste(_ sender: Any?) {
        onPaste?(NSPasteboard.general.types?.map(\.rawValue) ?? [])
        super.paste(sender)
    }
}

// MARK: - Main controller

final class ProbeController: NSObject, NSTextViewDelegate {
    let window: NSWindow
    let textView = ProbeTextView()
    let logLabel = NSTextField(wrappingLabelWithString: "")
    let results = NSStackView()
    var seen = Set<String>()
    var captureCount = 0
    let capturesDir: URL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("captures")

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        super.init()
        window.title = "Memoji Probe"
        window.center()
        buildUI()
    }

    func buildUI() {
        let intro = NSTextField(wrappingLabelWithString:
            "1. Click in the box below, then press “Open emoji picker” (or ⌃⌘Space).\n" +
            "2. Scroll to Memoji stickers (or Genmoji) and pick one. Also try copying a sticker from Messages and pasting here with ⌘V.\n" +
            "3. Each image that arrives shows up below: how it came in, its size, and whether it's transparent. It's also saved to the captures folder."
        )
        intro.font = .systemFont(ofSize: 12)
        intro.textColor = .secondaryLabelColor

        let picker = NSButton(title: "Open emoji picker", target: self, action: #selector(openPicker))
        picker.bezelColor = .controlAccentColor
        picker.keyEquivalent = "\r"
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearAll))
        let unfloat = NSButton(title: "Remove floating buddies", target: self, action: #selector(removeFloating))
        let folder = NSButton(title: "Show captures folder", target: self, action: #selector(showFolder))
        let buttons = NSStackView(views: [picker, clear, unfloat, folder])
        buttons.spacing = 8

        // Input text view
        textView.isRichText = true
        textView.importsGraphics = true
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 28)
        textView.delegate = self
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.onPaste = { [weak self] types in
            self?.log("Paste — pasteboard types: \(types.joined(separator: ", "))")
        }
        let inputScroll = NSScrollView()
        inputScroll.documentView = textView
        inputScroll.hasVerticalScroller = true
        inputScroll.borderType = .bezelBorder
        inputScroll.heightAnchor.constraint(equalToConstant: 90).isActive = true

        logLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logLabel.textColor = .secondaryLabelColor
        logLabel.isSelectable = true
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · adaptive image glyphs on: \(textView.supportsAdaptiveImageGlyph)")

        // Results list
        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 10
        results.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(results)
        results.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            results.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            results.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            results.topAnchor.constraint(equalTo: flipped.topAnchor),
            results.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
        let resultsScroll = NSScrollView()
        resultsScroll.documentView = flipped
        resultsScroll.hasVerticalScroller = true
        resultsScroll.drawsBackground = false
        flipped.widthAnchor.constraint(equalTo: resultsScroll.contentView.widthAnchor).isActive = true

        let header = NSTextField(labelWithString: "Captured images")
        header.font = .boldSystemFont(ofSize: 13)

        let root = NSStackView(views: [intro, buttons, inputScroll, logLabel, header, resultsScroll])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for v in [intro, inputScroll, logLabel, resultsScroll] {
            v.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true
        }
        resultsScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        window.contentView = root
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
    }

    // MARK: Actions

    @objc func openPicker() {
        window.makeFirstResponder(textView)
        NSApp.orderFrontCharacterPalette(nil)
    }

    @objc func clearAll() {
        textView.string = ""
        seen.removeAll()
        results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        logLabel.stringValue = ""
    }

    @objc func removeFloating() { BuddyPanels.clear() }

    @objc func showFolder() {
        try? FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([capturesDir])
    }

    func log(_ line: String) {
        let lines = (logLabel.stringValue.isEmpty ? [] : logLabel.stringValue.components(separatedBy: "\n")) + [line]
        logLabel.stringValue = lines.suffix(5).joined(separator: "\n")
    }

    // MARK: Scanning the text for images

    func textDidChange(_ notification: Notification) { scan() }

    func scan() {
        guard let storage = textView.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)

        storage.enumerateAttribute(.adaptiveImageGlyph, in: full) { value, _, _ in
            guard let glyph = value as? NSAdaptiveImageGlyph else { return }
            let key = "glyph:\(glyph.contentIdentifier)"
            guard !seen.contains(key) else { return }
            seen.insert(key)
            add(kind: "Adaptive image glyph (official Memoji/Genmoji path)",
                description: glyph.contentDescription,
                identifier: glyph.contentIdentifier,
                data: glyph.imageContent,
                type: type(of: glyph).contentType)
        }

        storage.enumerateAttribute(.attachment, in: full) { value, _, _ in
            guard let att = value as? NSTextAttachment else { return }
            let key = "att:\(ObjectIdentifier(att).hashValue)"
            guard !seen.contains(key) else { return }
            seen.insert(key)
            var data = att.fileWrapper?.regularFileContents ?? att.contents
            if data == nil, let img = att.image, let tiff = img.tiffRepresentation { data = tiff }
            guard let data else {
                log("Attachment arrived but had no readable image data")
                return
            }
            let type = att.fileType.flatMap { UTType($0) } ?? UTType.data
            add(kind: "Plain text attachment",
                description: att.fileWrapper?.preferredFilename ?? "—",
                identifier: "—",
                data: data,
                type: type)
        }
    }

    func add(kind: String, description: String, identifier: String, data: Data, type: UTType) {
        let info = analyze(data)
        captureCount += 1
        log("#\(captureCount): \(kind)")

        // Save raw + PNG
        try? FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
        let base = String(format: "capture-%02d", captureCount)
        let ext = type.preferredFilenameExtension ?? "bin"
        try? data.write(to: capturesDir.appendingPathComponent("\(base).\(ext)"))
        if let best = info.best, let png = pngData(best) {
            try? png.write(to: capturesDir.appendingPathComponent("\(base).png"))
        }

        // Row UI
        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        if let best = info.best { imageView.image = NSImage(cgImage: best, size: .zero) }
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = checkerboard().cgColor
        imageView.layer?.cornerRadius = 6
        imageView.widthAnchor.constraint(equalToConstant: 96).isActive = true
        imageView.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let title = NSTextField(labelWithString: "#\(captureCount) · \(kind)")
        title.font = .boldSystemFont(ofSize: 12)
        let details = NSTextField(wrappingLabelWithString:
            "Description: \(description.isEmpty ? "—" : description)\n" +
            "Content type: \(type.identifier)\n" +
            "\(info.summary)\n" +
            "ID: \(identifier)"
        )
        details.font = .systemFont(ofSize: 11)
        details.textColor = .secondaryLabelColor
        details.isSelectable = true

        let float = NSButton(title: "Float near Dock", target: nil, action: nil)
        if let best = info.best {
            let handler = ButtonHandler { BuddyPanels.show(best) }
            float.target = handler
            float.action = #selector(ButtonHandler.fire)
            objc_setAssociatedObject(float, "handler", handler, .OBJC_ASSOCIATION_RETAIN)
        } else {
            float.isEnabled = false
        }

        let text = NSStackView(views: [title, details, float])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        details.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true

        let row = NSStackView(views: [imageView, text])
        row.alignment = .top
        row.spacing = 12
        results.insertArrangedSubview(row, at: 0)
    }
}

final class ButtonHandler: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: ProbeController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        controller = ProbeController()
        controller.show()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Memoji Probe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit") // macOS adds “Emoji & Symbols” to a menu titled Edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
