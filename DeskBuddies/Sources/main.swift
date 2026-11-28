import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let state = AppState()
    var strip: StripController!
    var dockIcon: DockIconController!
    var composer: ComposerController!
    var setupWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        strip = StripController(state: state)
        dockIcon = DockIconController(state: state)
        composer = ComposerController(state: state, strip: strip)
        state.start()
        if !state.me.hasMemoji { openSetup() }
    }

    /// Clicking the Dock icon (my avatar) opens setup.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSetup()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Right-click on the Dock icon: my status.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { statusMenu() }

    // MARK: Menus

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        let current = state.effectivePresence
        func item(_ title: String, _ p: Presence?, _ action: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            if let p { i.state = (current == p) ? .on : .off }
            return i
        }
        menu.addItem(item("Working", .working, #selector(setWorking)))
        menu.addItem(item("Focus (do not disturb)", .focus, #selector(setFocus)))
        menu.addItem(item("Done for today", .offline, #selector(setDone)))
        menu.addItem(.separator())
        menu.addItem(item(state.me.note.isEmpty ? "Write a note…" : "Change note…", nil, #selector(editNote)))
        if !state.me.note.isEmpty { menu.addItem(item("Clear note", nil, #selector(clearNote))) }
        menu.addItem(item("Send a message…  ⌥,", nil, #selector(composeMessage)))
        menu.addItem(item("Edit avatar & connection…", nil, #selector(openSetupAction)))
        menu.addItem(.separator())
        guard state.demo != nil else {
            menu.addItem(item("Reset strip position", nil, #selector(resetStrip)))
            return menu
        }

        let demo = NSMenuItem(title: "Demo", action: nil, keyEquivalent: "")
        let demoMenu = NSMenu()
        for (index, m) in state.teammates.enumerated() {
            let personItem = NSMenuItem(title: m.name, action: nil, keyEquivalent: "")
            let personMenu = NSMenu()
            for action in DemoTransport.Action.allCases {
                let a = NSMenuItem(title: action.title, action: #selector(runDemo(_:)), keyEquivalent: "")
                a.target = self
                a.representedObject = DemoCommand(action: action, index: index)
                personMenu.addItem(a)
            }
            personItem.submenu = personMenu
            demoMenu.addItem(personItem)
        }
        demoMenu.addItem(.separator())
        demoMenu.addItem(item("Replay the demo day", nil, #selector(replayDemo)))
        demoMenu.addItem(item("Reset strip position", nil, #selector(resetStrip)))
        demo.submenu = demoMenu
        menu.addItem(demo)
        return menu
    }

    func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Set Up Desk Buddies…", action: #selector(openSetupAction), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Desk Buddies", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let statusItem = NSMenuItem()
        let status = statusMenu()
        status.title = "Status"
        status.delegate = self
        statusItem.submenu = status
        main.addItem(statusItem)
        NSApp.mainMenu = main
    }

    /// Rebuild the Status menu each time it opens so checkmarks are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in statusMenu().items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }

    // MARK: Actions

    @objc func setWorking() { state.choose(.working) }
    @objc func setFocus() { state.choose(.focus) }
    @objc func setDone() { state.finishDay() }
    @objc func clearNote() { state.setNote("") }
    @objc func openSetupAction() { openSetup() }
    @objc func replayDemo() { state.demo?.playScript() }
    @objc func resetStrip() { strip.resetPosition() }
    @objc func composeMessage() { composer.show(to: nil) }

    @objc func runDemo(_ sender: NSMenuItem) {
        guard let cmd = sender.representedObject as? DemoCommand else { return }
        state.demo?.trigger(cmd.action, teammate: cmd.index)
    }

    @objc func editNote() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Your note"
        alert.informativeText = "Teammates see it when they click your avatar."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = state.me.note
        field.placeholderString = "It's snowing again here in Oslo :)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            state.setNote(field.stringValue.trimmingCharacters(in: .whitespaces))
        }
    }

    func openSetup() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = setupWindow { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Desk Buddies"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SetupView(state: state) { [weak w] in w?.close() })
        w.center()
        w.makeKeyAndOrderFront(nil)
        setupWindow = w
    }
}

final class DemoCommand: NSObject {
    let action: DemoTransport.Action
    let index: Int
    init(action: DemoTransport.Action, index: Int) { self.action = action; self.index = index }
}

if let i = CommandLine.arguments.firstIndex(of: "--render-preview"), i + 1 < CommandLine.arguments.count {
    let args = CommandLine.arguments
    MainActor.assumeIsolated { PreviewRenderer.run(to: args[i + 1], source: i + 2 < args.count ? args[i + 2] : nil) }
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--render-bubbles"), i + 1 < CommandLine.arguments.count {
    let out = CommandLine.arguments[i + 1]
    MainActor.assumeIsolated { BubblePreview.run(to: out) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
