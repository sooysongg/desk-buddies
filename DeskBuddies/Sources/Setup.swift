import AppKit
import SwiftUI

// MARK: - Sticker well (click, then ⌘V — or drop)

final class StickerWellView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var onImage: (Data) -> Void = { _ in }
    var onClear: () -> Void = {}
    var placeholder = "Click, then ⌘V"
    private var dropping = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([
            .fileURL, .png, .tiff, .rtfd,
            NSPasteboard.PasteboardType("com.apple.flat-rtfd"),
            NSPasteboard.PasteboardType("com.apple.uikit.attributedstring"),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    private var isFocused: Bool { window?.firstResponder === self }

    @objc func paste(_ sender: Any?) { take(from: .general) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isFocused, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
            take(from: .general); return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onClear() } else { super.keyDown(with: event) }
    }

    private func take(from pb: NSPasteboard) {
        if let png = StickerReader.png(from: pb) { onImage(png) } else { NSSound.beep() }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropping = true; return .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropping = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropping = false
        guard let png = StickerReader.png(from: sender.draggingPasteboard) else { return false }
        onImage(png)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.25).setFill()
        path.fill()
        if isFocused || dropping {
            NSColor.controlAccentColor.setStroke(); path.lineWidth = 2
        } else {
            NSColor.separatorColor.setStroke(); path.lineWidth = 1
            path.setLineDash([4, 3], count: 2, phase: 0)
        }
        path.stroke()
        if let image {
            let inset = r.insetBy(dx: 6, dy: 6)
            let s = min(inset.width / image.size.width, inset.height / image.size.height)
            let size = NSSize(width: image.size.width * s, height: image.size.height * s)
            image.draw(in: NSRect(x: inset.midX - size.width / 2, y: inset.midY - size.height / 2,
                                  width: size.width, height: size.height))
        } else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let text = (isFocused ? "Press ⌘V" : placeholder) as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

struct StickerWell: NSViewRepresentable {
    var image: NSImage?
    var onImage: (Data) -> Void
    var onClear: () -> Void

    func makeNSView(context: Context) -> StickerWellView { StickerWellView(frame: .zero) }
    func updateNSView(_ v: StickerWellView, context: Context) {
        v.image = image
        v.onImage = onImage
        v.onClear = onClear
    }
}

