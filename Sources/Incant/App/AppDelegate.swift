import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        DebugLog.begin("Incant launch")
        DebugLog.write("bundle: \(Bundle.main.bundleURL.path)")
        DebugLog.write("log file: \(DebugLog.path)")

        // Incant lives in the menu bar. It only takes a place in the Dock
        // while its window is open; see MainWindowController.
        NSApp.setActivationPolicy(.accessory)
        // Before any window exists, so nothing flashes the wrong colours.
        AppSettings.shared.applyAppearance()
        buildMainMenu()

        NotificationCenter.default.addObserver(
            forName: .incantOpenMainWindow,
            object: nil,
            queue: .main
        ) { _ in
            MainWindowController.shared.show()
        }

        NotificationCenter.default.addObserver(
            forName: .incantOpenPermissions,
            object: nil,
            queue: .main
        ) { _ in
            MainWindowController.shared.show(tab: .home)
        }

        // The dictation controller comes first now. Nothing else in this
        // method is allowed to sit between launching and a working hotkey.
        DebugLog.write("activating dictation controller")
        DictationController.shared.activate()

        DebugLog.write("installing menu bar")
        MenuBarController.shared.install()
        DebugLog.write("installing HUD")
        HUDController.shared.install()

        openForFirstRunIfNeeded()

        // Finds out whether Apple's speech model for this language is on the
        // Mac, and fetches it if not. A couple of seconds after launch and
        // never inside it, like everything else that could go wrong.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            SpeechModel.shared.start()
        }

        DebugLog.write("launch sequence complete")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show()
        return true
    }

    /// Closing the window leaves the app running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppSettings.shared.flushKeys()
    }

    // MARK: - First run

    private func openForFirstRunIfNeeded() {
        let settings = AppSettings.shared
        let missingPermission = Permissions.microphone != .granted || Permissions.accessibility != .granted
        // Nothing needs setting up, so the only reasons to open on launch are
        // a first run and a missing permission.
        guard !settings.hasSeenWelcome || missingPermission else { return }

        settings.hasSeenWelcome = true
        MainWindowController.shared.show(tab: .home)

        // Nudges macOS to show its own Accessibility prompt the first time.
        // Not during the welcome, which asks for it at its own step; the
        // system alert landing on top of step one was asking out of turn.
        if settings.setupDone && Permissions.accessibility != .granted {
            Permissions.promptForAccessibility()
        }
    }

    // MARK: - Menu bar menus

    /// Without a main menu, Command-C and friends do not work inside the app's
    /// own text fields.
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About Incant",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings\u{2026}", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide Incant",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(
            withTitle: "Quit Incant",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // Command 1 to 4 for the four tabs, the way a sidebar app is expected
        // to answer the keyboard.
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        for (index, tab) in MainTab.allCases.enumerated() {
            let item = NSMenuItem(title: tab.title, action: #selector(showTab(_:)), keyEquivalent: "\(index + 1)")
            item.target = self
            item.tag = index
            viewMenu.addItem(item)
        }
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "Close",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        let loreItem = NSMenuItem(title: "Incant Help", action: #selector(showHelp), keyEquivalent: "?")
        loreItem.target = self
        helpMenu.addItem(loreItem)
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    @objc private func showSettings() {
        MainWindowController.shared.show(tab: .settings)
    }

    @objc private func showTab(_ sender: NSMenuItem) {
        let tabs = MainTab.allCases
        guard tabs.indices.contains(sender.tag) else { return }
        MainWindowController.shared.show(tab: tabs[sender.tag])
    }

    @objc private func showHelp() {
        MainWindowController.shared.show(tab: .guide)
    }
}
