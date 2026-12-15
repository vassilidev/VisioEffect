import AppKit
import Combine
import SwiftUI

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let engine = Engine()
    private let updater = Updater()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var approval: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--remove-camera") {
            let installer = ExtensionInstaller()
            installer.onChange = { state in
                if case .ready = state { exit(0) }
                if case .failed(let message) = state {
                    FileHandle.standardError.write(Data((message + "\n").utf8))
                    exit(1)
                }
            }
            installer.uninstall()
            app.run()
        }
        let delegate = AppDelegate()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {   // unit tests: no camera, no window
            app.delegate = delegate
        }
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "VisioEffect")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        // macOS waits for the user (allow the camera, or restart after a camera update): show what to do, even at login
        approval = engine.$status.removeDuplicates().sink { [weak self] status in
            if [.needsExtension, .needsRestart].contains(status) { DispatchQueue.main.async { self?.showWindow() } }
        }
        engine.begin()
        updater.start()
        // the camera only works while the app runs: start it at login, once by default (never a copy outside Applications)
        if !UserDefaults.standard.bool(forKey: "loginDefaulted"), Bundle.main.bundlePath.hasPrefix("/Applications/") {
            UserDefaults.standard.set(true, forKey: "loginDefaulted")
            engine.startsAtLogin = true
        }
        // an update waits for a quiet moment: no call, window closed
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, self.updater.available != nil, self.engine.status != .live, self.window?.isVisible != true else { return }
            self.updater.install()
        }
        if !launchedAtLogin, !CommandLine.arguments.contains("--background") { showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.end()
    }

    private var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: window

    @objc func showWindow() {
        if window == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "VisioEffect"
            window.appearance = NSAppearance(named: .aqua)   // the website's light look, whatever the system's
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(Theme.pink)
            window.contentView = NSHostingView(rootView: MainView(engine: engine, updater: updater))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("VisioEffect")
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)   // Dock icon and menu bar while the window is open
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        engine.stopCalibrating()   // or it would go on in the next call, unseen: gestures learnt from the call, a recording cut short
        engine.previewOpen = false
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status: String = {
            switch engine.status {
            case .live where engine.shownCard != nil: return "En visio · hors antenne"
            case .live: return "En visio · effets actifs"
            case .preview: return "Aperçu ouvert"
            case .idle: return "En veille · webcam éteinte"
            case .starting: return "Démarrage…"
            case .needsRestart: return "Redémarre ton Mac pour finir la mise à jour"
            default: return "Action requise : ouvre VisioEffect"
            }
        }()
        menu.addItem(NSMenuItem(title: status, action: nil, keyEquivalent: ""))
        if let age = engine.decorAge, age >= Engine.decorStale {
            menu.addItem(NSMenuItem(title: "Décor vu il y a \(age < 60 ? "\(age) min" : "\(age / 60) h") derrière toi : sors du cadre 2 s", action: nil, keyEquivalent: ""))
        }
        if let version = updater.available {
            menu.addItem(item("Installer VisioEffect \(version) et redémarrer", #selector(installUpdate)))
        }
        menu.addItem(item("Ouvrir VisioEffect…", #selector(showWindow)))
        menu.addItem(.separator())
        // even with the webcam off: the next call then starts off air
        if let card = engine.shownCard {
            menu.addItem(item("Revenir à l’antenne (écran « \(card.title) »)", #selector(goOnAir)))
        } else {
            let screens = NSMenu()
            for card in engine.cards {
                let launch = item("\(card.emoji)  \(card.title)", #selector(goOffAir(_:)))
                launch.tag = card.id
                screens.addItem(launch)
            }
            let entry = NSMenuItem(title: "Passer hors antenne", action: nil, keyEquivalent: "")
            entry.submenu = screens
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        // checkboxes inside the items: clicking one leaves the menu open, to switch several effects in a row
        for (index, slot) in engine.slots.enumerated() where !(slot.effect is OffAir) {
            let box = NSButton(checkboxWithTitle: slot.effect.name, target: self, action: #selector(toggleEffect(_:)))
            box.state = slot.enabled ? .on : .off
            box.tag = index
            box.sizeToFit()
            box.frame.origin = NSPoint(x: 14, y: 3)
            let row = NSView(frame: NSRect(x: 0, y: 0, width: box.fittingSize.width + 28, height: box.fittingSize.height + 6))
            row.addSubview(box)
            let entry = NSMenuItem()
            entry.view = row
            menu.addItem(entry)
        }
        // only while the webcam runs: clicked with the webcam off, the effect would go off at the start of the next call
        let running = [.live, .preview].contains(engine.status) && engine.shownCard == nil
        let ready = engine.slots.indices.filter { running && engine.slots[$0].enabled && !(engine.slots[$0].effect is OffAir) }
        if !ready.isEmpty {
            menu.addItem(.separator())
            let title = NSMenuItem(title: "Lancer maintenant, sans geste", action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)
            for index in ready {
                let launch = item("▶︎  " + engine.slots[index].effect.name, #selector(launchEffect(_:)))
                launch.tag = index
                menu.addItem(launch)
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("Calibrer le décor", #selector(calibrate)))
        menu.addItem(.separator())
        menu.addItem(item("Quitter VisioEffect", #selector(NSApplication.terminate(_:)), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return item
    }

    @objc private func toggleEffect(_ sender: NSButton) {
        engine.slots[sender.tag].enabled = sender.state == .on
    }

    @objc private func launchEffect(_ sender: NSMenuItem) {
        engine.slots[sender.tag].test()
    }

    @objc private func goOffAir(_ sender: NSMenuItem) {
        engine.goOffAir(engine.cards.first { $0.id == sender.tag })
    }

    @objc private func goOnAir() {
        engine.goOffAir(nil)
    }

    @objc private func installUpdate() {
        updater.install()
    }

    @objc private func calibrate() {
        showWindow()
        engine.calibrate()
    }

    @objc private func replayOnboarding() {
        UserDefaults.standard.set(false, forKey: "onboarded")
        showWindow()
    }

    @objc private func toggleDebug(_ sender: NSMenuItem) {
        engine.debug.toggle()
        sender.state = engine.debug ? .on : .off
    }

    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Masquer VisioEffect", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Fermer la fenêtre", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(.separator())
        app.addItem(item("Revoir la prise en main", #selector(replayOnboarding)))
        let debug = item("Mode debug", #selector(toggleDebug(_:)), key: "d")
        debug.keyEquivalentModifierMask = [.command, .option]
        app.addItem(debug)
        app.addItem(.separator())
        app.addItem(withTitle: "Quitter VisioEffect", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        return main
    }
}
