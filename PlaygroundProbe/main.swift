// Playground Probe: checks whether Image Playground's ImageCreator works on
// this Mac and what it produces for calm desk-buddy portraits.
// Usage: PlaygroundProbe <outDir> [referenceImage.png]

import AppKit
import ImagePlayground

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
let reference: CGImage? = args.count > 2
    ? NSImage(contentsOfFile: args[2])?.cgImage(forProposedRect: nil, context: nil, hints: nil) : nil
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var logLines: [String] = []
func log(_ s: String) {
    logLines.append(s)
    print(s)
    try? logLines.joined(separator: "\n").write(to: outDir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
}

func save(_ img: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("\(name).png"))
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Testing Image Playground…"
        let label = NSTextField(labelWithString: "Generating test portraits. This closes by itself.")
        label.frame = NSRect(x: 16, y: 30, width: 300, height: 20)
        window.contentView?.addSubview(label)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await run(); NSApp.terminate(nil) }
    }

    @MainActor
    func run() async {
        let creator: ImageCreator
        do {
            creator = try await ImageCreator()
        } catch {
            log("ImageCreator unavailable: \(error)")
            return
        }
        log("Available styles: \(creator.availableStyles.map { "\($0)" })")
        let style: ImagePlaygroundStyle = creator.availableStyles.contains(.animation) ? .animation : (creator.availableStyles.first ?? .animation)

        let calm = "calm relaxed neutral expression, mouth closed, soft gentle look, head and shoulders, facing forward, plain background"
        var jobs: [(String, [ImagePlaygroundConcept])] = []
        if let i = args.firstIndex(of: "--buddy"), i + 1 < args.count {
            let animal = args[i + 1]
            let look = "calm, gentle, mouth closed"
            func gen(_ name: String, _ concepts: [ImagePlaygroundConcept]) async -> CGImage? {
                let start = Date()
                do {
                    for try await image in creator.images(for: concepts, style: .emoji, limit: 1) {
                        save(image.cgImage, name)
                        log("\(name): ok in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
                        return image.cgImage
                    }
                } catch { log("\(name): failed: \(error)") }
                return nil
            }
            guard let base = await gen("\(animal)-base", [.text("calm \(animal)")]) else { return }
            let states = [
                ("music", "wearing headphones"),
                ("coffee", "holding a coffee mug"),
                ("wave", "waving hello"),
            ]
            for (state, extra) in states {
                _ = await gen("\(animal)-\(state)-ref", [.image(base), .text("\(extra), \(look)")])
                _ = await gen("\(animal)-\(state)-text", [.text("calm \(animal) \(extra)")])
            }
            return
        }
        if ProcessInfo.processInfo.environment["PROBE_ANIMALS"] != nil || args.contains("--animals") {
            for (name, s) in [("anim-otter", ImagePlaygroundStyle.animation), ("emoji-otter", .emoji)] {
                let start = Date()
                do {
                    for try await image in creator.images(for: [.text("a calm otter, \(calm)")], style: s, limit: 1) {
                        save(image.cgImage, name)
                        log("\(name): ok \(image.cgImage.width)×\(image.cgImage.height) alpha \(image.cgImage.alphaInfo.rawValue) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
                    }
                } catch { log("\(name): failed: \(error)") }
            }
            return
        }
        if let reference {
            jobs += [
                ("ref-calm", [.image(reference), .text(calm)]),
                ("ref-headphones", [.image(reference), .text("wearing over-ear headphones, \(calm)")]),
                ("ref-coffee", [.image(reference), .text("holding a coffee mug, \(calm)")]),
            ]
        }
        for (name, concepts) in jobs {
            let start = Date()
            do {
                var n = 0
                for try await image in creator.images(for: concepts, style: style, limit: 1) {
                    n += 1
                    save(image.cgImage, "\(name)-\(n)")
                    log("\(name): ok \(image.cgImage.width)×\(image.cgImage.height) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
                }
            } catch {
                log("\(name): failed: \(error)")
            }
        }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
