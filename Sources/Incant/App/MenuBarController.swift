import AppKit
import Combine

/// The menu bar item. Holds the one toggle that gets flipped most often.
final class MenuBarController: NSObject {

    static let shared = MenuBarController()

    private var statusItem: NSStatusItem?
    private var statusLine: NSMenuItem?
    private var cleanupToggle: NSMenuItem?
    private var cancellables = Set<AnyCancellable>()
    private var hintItem: NSMenuItem?

    /// The ember glow from the app icon, for the rune while you are talking.
    /// Ember rather than gold because gold washes out on a light menu bar.
    private static let activeTint = NSColor(srgbRed: 0.941, green: 0.541, blue: 0.141, alpha: 1)

    func install() {
        // A fixed width, because the rune is much narrower than the symbols it
        // trades places with, and a resizing item shoves its neighbours about.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarController.rune
        item.button?.toolTip = "Incant"
        item.menu = buildMenu()
        statusItem = item

        DictationController.shared.phasePublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.apply(phase) }
            .store(in: &cancellables)

        DictationController.shared.statusTextPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] text in self?.statusLine?.title = text }
            .store(in: &cancellables)

        AppSettings.shared.$cleanupEnabled
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                self?.cleanupToggle?.state = enabled ? .on : .off
            }
            .store(in: &cancellables)

        AppSettings.shared.$hotkeyBinding
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] binding in
                self?.hintItem?.title = "Hold \(binding.label) to talk"
            }
            .store(in: &cancellables)
    }

    // MARK: - Menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let status = NSMenuItem(title: DictationController.shared.statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        statusLine = status

        let hint = NSMenuItem(
            title: "Hold \(AppSettings.shared.hotkeyBinding.label) to talk",
            action: nil,
            keyEquivalent: ""
        )
        hint.isEnabled = false
        menu.addItem(hint)
        hintItem = hint

        menu.addItem(.separator())

        let cleanup = NSMenuItem(title: "Refine my words", action: #selector(toggleCleanup), keyEquivalent: "")
        cleanup.target = self
        cleanup.state = AppSettings.shared.cleanupEnabled ? .on : .off
        menu.addItem(cleanup)
        cleanupToggle = cleanup

        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open Incant", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let history = NSMenuItem(title: "History", action: #selector(openHistory), keyEquivalent: "")
        history.target = self
        menu.addItem(history)

        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Incant", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        return menu
    }

    // MARK: - Reactions

    private func apply(_ phase: DictationController.Phase) {
        guard let button = statusItem?.button else { return }

        switch phase {
        case .listening:
            button.image = MenuBarController.rune
            button.contentTintColor = MenuBarController.activeTint
        case .transcribing, .polishing, .pasting:
            button.image = MenuBarController.symbol("sparkles")
            button.contentTintColor = MenuBarController.activeTint
        case .failed:
            button.image = MenuBarController.rune
            button.contentTintColor = NSColor.systemRed
        case .done:
            button.image = MenuBarController.symbol("checkmark")
            button.contentTintColor = NSColor.systemGreen
        case .cancelled, .idle:
            button.image = MenuBarController.rune
            button.contentTintColor = nil
        }
    }

    /// Drawn once. The rune never changes shape, only colour.
    private static let rune = RuneImage.template(height: 15)

    private static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Incant")
        image?.isTemplate = true
        return image
    }

    // MARK: - Actions

    @objc private func toggleCleanup() {
        AppSettings.shared.cleanupEnabled.toggle()
    }

    @objc private func openApp() {
        MainWindowController.shared.show(tab: .home)
    }

    @objc private func openHistory() {
        MainWindowController.shared.show(tab: .history)
    }

    @objc private func openSettings() {
        MainWindowController.shared.show(tab: .settings)
    }
}
