import AppKit
import SwiftUI

/// `DeskBuddies --render-preview out.png [memoji.png]` draws every generated
/// state (light and dark backgrounds) and exits. Used to check the visuals.
@MainActor
enum PreviewRenderer {
    static func run(to path: String, source: String?) {
        let me = Member(id: "preview-source", name: "Me", load: false)
        if let source, let data = try? Data(contentsOf: URL(fileURLWithPath: source)),
           let prepared = MemojiProcessor.prepare(data) {
            me.avatars[.base] = NSImage(data: prepared.png)
            me.face = prepared.face
        } else {
            me.avatars = Storage.loadAvatars(member: "me")
            me.face = Storage.loadFace(member: "me")
            me.deskFace = Storage.loadFace(member: "me", file: "desk-face")
        }
        var cases = StatePreview.members(from: me)
        let nobody = Member(id: "preview-none", name: "Ola Nordmann", load: false)
        nobody.presence = .working
        cases.append(("No Memoji", nobody))

        let row = { (dark: Bool) in
            HStack(spacing: 14) {
                ForEach(cases.indices, id: \.self) { i in
                    VStack(spacing: 4) {
                        AvatarView(member: cases[i].1, size: 64, animated: false, stillTime: 0.9)
                        Text(cases[i].0).font(.system(size: 9)).foregroundStyle(dark ? .white : .black)
                    }
                }
            }
            .padding(12)
            .background(dark ? Color(white: 0.18) : Color(white: 0.93))
        }
        let r = ImageRenderer(content: VStack(spacing: 0) { row(false); row(true) })
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}

/// `DeskBuddies --render-bubbles out.png` draws sample speech bubbles and their window size.
@MainActor
enum BubblePreview {
    static func run(to path: String) {
        let samples = [
            Bubble(memberId: "x", title: "lunch?", isMessage: true, onTap: {}),
            Bubble(memberId: "x", title: "Jonas waved at you 👋"),
            Bubble(memberId: "x", title: "Henrik", subtitle: "🎧 Lo-fi Focus – Study Beats\n“It's snowing again here in Oslo :)”",
                   actions: [BubbleAction(title: "Wave", primary: false) {}, BubbleAction(title: "Message", primary: true) {}],
                   trailing: "Working"),
            Bubble(memberId: "x", title: "Henrik", actions: [BubbleAction(title: "Message", primary: true) {}], trailing: "Away"),
            Bubble(memberId: "x", title: "Henrik", actions: [BubbleAction(title: "Wave", primary: false) {}, BubbleAction(title: "Message", primary: true) {}],
                   trailing: "Working", history: [ChatLine(mine: false, text: "lunch?", time: "11:52"),
                                                   ChatLine(mine: true, text: "yes! 12:15 at the usual place?", time: "11:53"),
                                                   ChatLine(mine: false, text: "👍", time: "11:53")]),
            Bubble(memberId: "x", title: "Can you check the doc I sent before the meeting at three?", isMessage: true, onTap: {}),
        ]
        let views = samples.map { b -> (BubbleView, NSSize) in
            let v = BubbleView(bubble: b) {}
            return (v, NSHostingView(rootView: v).fittingSize)
        }
        func row(_ dark: Bool) -> some View {
            HStack(alignment: .bottom, spacing: 20) {
                ForEach(views.indices, id: \.self) { i in views[i].0.frame(width: views[i].1.width, height: views[i].1.height) }
            }
            .padding(16)
            .background(dark ? Color(red: 0.12, green: 0.14, blue: 0.19) : Color(red: 0.85, green: 0.89, blue: 0.93))
            .environment(\.colorScheme, dark ? .dark : .light)
        }
        for (dark, suffix) in [(false, "-light"), (true, "-dark")] {
            NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
            let r = ImageRenderer(content: row(dark))
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: suffix + ".png")))
            }
        }
        let content = HStack(alignment: .bottom, spacing: 20) {
            ForEach(views.indices, id: \.self) { i in
                VStack(spacing: 2) {
                    views[i].0.frame(width: views[i].1.width, height: views[i].1.height).border(Color.red.opacity(0.4))
                    Text("\(Int(views[i].1.width))×\(Int(views[i].1.height))").font(.system(size: 9))
                }
            }
        }.padding(16).background(Color(white: 0.93))
        let r = ImageRenderer(content: content)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
