import AppKit
import Combine
import SwiftUI

/// The floating pill that appears at the bottom centre of the screen while
/// you dictate. It is a non-activating panel, so the app you are typing in
/// never loses focus.
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class HUDController {

    static let shared = HUDController()

    private var panel: HUDPanel?
    private var cancellables = Set<AnyCancellable>()

    /// The window is larger than the pill it holds. The spare room is where
    /// the pill's shadow and its spring entrance are drawn; a window cut to
    /// the pill would clip both.
    private static let size = NSSize(width: 500, height: 120)
    static let pillSize = CGSize(width: 420, height: 64)

    private init() {}

    func install() {
        buildPanel()

        DictationController.shared.phasePublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                if phase == .idle {
                    self?.hide()
                } else {
                    self?.show()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Panel

    private func buildPanel() {
        guard panel == nil else { return }

        let created = HUDPanel(
            contentRect: NSRect(origin: .zero, size: HUDController.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        created.isFloatingPanel = true
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        created.isOpaque = false
        created.backgroundColor = .clear
        // The pill draws its own shadow. A window shadow is computed from the
        // window's shape and goes stale while the pill springs in.
        created.hasShadow = false
        created.ignoresMouseEvents = true
        created.hidesOnDeactivate = false
        created.animationBehavior = .none

        let host = NSHostingView(
            rootView: HUDView().environmentObject(DictationController.shared)
        )
        host.frame = NSRect(origin: .zero, size: HUDController.size)
        host.autoresizingMask = [.width, .height]
        created.contentView = host

        panel = created
    }

    /// The window only comes and goes. The entrance and exit themselves are
    /// animated by the pill, in SwiftUI, where a spring is one line.
    private func show() {
        guard let panel else { return }
        reposition()
        panel.orderFrontRegardless()
    }

    private func hide() {
        guard let panel else { return }
        // Long enough for the pill to finish fading before the window goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard DictationController.shared.phase == .idle else { return }
            panel.orderOut(nil)
        }
    }

    /// Bottom centre of whichever screen the pointer is on, clear of the Dock.
    private func reposition() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        let origin = NSPoint(
            x: visible.midX - HUDController.size.width / 2,
            y: visible.minY + 20
        )
        panel.setFrame(NSRect(origin: origin, size: HUDController.size), display: false)
    }
}

// MARK: - Content

struct HUDView: View {

    @EnvironmentObject private var controller: DictationController

    /// What the pill last showed while it was up. On the way out the
    /// controller has already gone back to Ready, and without this the pill
    /// would flash "Ready" as it fades.
    @State private var shownPhase: DictationController.Phase = .listening
    @State private var shownStatus = ""

    var body: some View {
        let visible = controller.phase != .idle

        pill
            .scaleEffect(visible ? 1 : 0.9)
            .offset(y: visible ? 0 : 12)
            .opacity(visible ? 1 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.72), value: visible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { remember() }
            .onChange(of: controller.phase) { _ in remember() }
            .onChange(of: controller.statusText) { _ in remember() }
    }

    private var displayPhase: DictationController.Phase {
        controller.phase == .idle ? shownPhase : controller.phase
    }

    private var displayStatus: String {
        controller.phase == .idle ? shownStatus : controller.statusText
    }

    private func remember() {
        guard controller.phase != .idle else { return }
        shownPhase = controller.phase
        shownStatus = controller.statusText
    }

    private var pill: some View {
        HStack(spacing: Space.sm) {
            badge

            VStack(alignment: .leading, spacing: 2) {
                Text(displayStatus)
                    .font(.incantHeadline)
                    .foregroundColor(Theme.text)
                    .lineLimit(1)

                HUDSecondLine(
                    phase: displayPhase,
                    starting: displayStatus == DictationController.startingText,
                    errorMessage: controller.lastErrorMessage
                )
            }

            Spacer(minLength: Space.xs)

            if displayPhase == .listening {
                LiveWaveform(idle: false)
                    .frame(width: 72, height: 22)
            }
        }
        .padding(.leading, Space.sm)
        .padding(.trailing, Space.lg)
        .frame(width: HUDController.pillSize.width, height: HUDController.pillSize.height)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow)
                // The app's own background over the blur, so the pill reads
                // as Incant in either appearance, not as a stock grey HUD.
                Theme.background.opacity(0.7)
            }
        )
        .clipShape(Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Theme.accent.opacity(displayPhase == .listening ? 0.45 : 0.2), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.3), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(displayStatus)
    }

    /// A round copy of the app icon. The rune glows with your voice while
    /// you speak, and the badge swaps to a symbol for each stage after that.
    private var badge: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Theme.iconTileTop, Theme.iconTile],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            Circle()
                .strokeBorder(badgeTint.opacity(0.4), lineWidth: 1)

            if displayPhase == .listening {
                HUDVoiceGlyph()
            } else {
                Image(systemName: badgeSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(badgeTint)
            }
        }
        .frame(width: 40, height: 40)
    }

    /// The badge is the icon's night violet in both appearances, so its
    /// symbols use the dark palette's signal colours, never the light ones.
    private var badgeTint: Color {
        switch displayPhase {
        case .failed: return Color(hex: 0xEF6F84)
        case .done: return Color(hex: 0x6FD3A8)
        case .cancelled: return Color(hex: 0x948AAD)
        default: return Theme.accent
        }
    }

    private var badgeSymbol: String {
        switch displayPhase {
        case .listening, .idle: return "sparkle"
        case .transcribing: return "waveform"
        case .polishing: return "sparkles"
        case .pasting: return "keyboard"
        case .done: return "checkmark"
        case .cancelled: return "xmark"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}

/// The rune inside the badge. Its ember glow swells with the live level, so
/// the pill visibly answers your voice. Watches the meter itself, so the rest
/// of the pill is left alone while you talk.
private struct HUDVoiceGlyph: View {
    @ObservedObject private var meter = LevelMeter.shared

    init() {}

    var body: some View {
        let level = CGFloat(meter.levels.last ?? 0)
        RuneGlyph(color: Theme.accent)
            .frame(height: 22)
            .shadow(color: Theme.accentDeep.opacity(0.55 + 0.45 * level), radius: 3 + 9 * level)
            .scaleEffect(1 + 0.08 * level)
            .animation(.easeOut(duration: 0.1), value: level)
    }
}

/// The line under the status. While you talk it is your own words, arriving
/// as you say them. After that it is a progress bar, then the words that
/// were pasted, or the reason nothing was.
private struct HUDSecondLine: View {
    var phase: DictationController.Phase
    var starting: Bool
    var errorMessage: String?
    @ObservedObject private var transcript = LiveTranscript.shared

    init(phase: DictationController.Phase, starting: Bool, errorMessage: String?) {
        self.phase = phase
        self.starting = starting
        self.errorMessage = errorMessage
    }

    var body: some View {
        switch phase {
        case .listening:
            if starting {
                line("Wait for the sound", color: Theme.textTertiary, keepEnd: false)
            } else if transcript.text.isEmpty {
                line("Speak now", color: Theme.textTertiary, keepEnd: false)
            } else {
                // Cut from the front, so the newest words are always the
                // ones in view.
                line(transcript.text, color: Theme.textSecondary, keepEnd: true)
            }
        case .transcribing, .polishing, .pasting:
            ProgressTrack()
                .frame(height: 4)
                .padding(.vertical, Space.xxs)
        case .done:
            if !transcript.text.isEmpty {
                line(transcript.text, color: Theme.textSecondary, keepEnd: false)
            }
        case .failed:
            if let errorMessage {
                line(errorMessage, color: Theme.textSecondary, keepEnd: false)
            }
        case .cancelled, .idle:
            EmptyView()
        }
    }

    private func line(_ text: String, color: Color, keepEnd: Bool) -> some View {
        Text(text)
            .font(.incantCallout)
            .foregroundColor(color)
            .lineLimit(1)
            .truncationMode(keepEnd ? .head : .tail)
    }
}

/// A slim indeterminate bar. Cheaper and calmer than a spinner.
private struct ProgressTrack: View {
    @State private var shift: CGFloat = -0.4

    init() {}

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fillStrong)
                Capsule()
                    .fill(Theme.levelGradient)
                    .frame(width: geo.size.width * 0.38)
                    .offset(x: shift * geo.size.width)
            }
            .clipShape(Capsule())
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: false)) {
                shift = 1.0
            }
        }
    }
}
