import AppKit
import SwiftUI

/// One window for the whole app, as asked. Tabs live inside it.
final class MainWindowController: NSObject, NSWindowDelegate {

    static let shared = MainWindowController()

    private var window: NSWindow?

    func show(tab: MainTab? = nil) {
        if let tab { Navigation.shared.tab = tab }

        if window == nil { build() }
        guard let window else { return }

        // The Dock icon and the app's menus exist only while this window is
        // open. Everything else Incant does happens from the menu bar.
        let joiningDock = NSApp.activationPolicy() != .regular
        if joiningDock {
            NSApp.setActivationPolicy(.regular)
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        // Straight after an app joins the Dock, macOS can leave the menu bar
        // showing the previous app's menus until it is activated once more.
        if joiningDock {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                // Not if it was closed again in the meantime.
                guard window.isVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Closing the window takes Incant back out of the Dock. It keeps
    /// running in the menu bar.
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func build() {
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        created.title = "Incant"
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.backgroundColor = Theme.windowBackground
        created.minSize = NSSize(width: 900, height: 620)
        created.delegate = self

        let host = NSHostingView(rootView: RootView())
        host.autoresizingMask = [.width, .height]
        created.contentView = host

        // Centre only when there is no remembered frame. Centring after the
        // restore, as this used to, threw the saved position away each launch.
        if !created.setFrameUsingName("IncantMainWindow") {
            created.center()
        }
        created.setFrameAutosaveName("IncantMainWindow")

        window = created
    }
}
