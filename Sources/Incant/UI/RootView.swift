import SwiftUI
import AppKit

enum MainTab: String, CaseIterable, Identifiable {
    case home
    case history
    case guide
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Dictate"
        case .history: return "History"
        case .guide: return "Help"
        case .settings: return "Settings"
        }
    }

    /// The Dictate tab draws the rune itself, so its symbol is never shown.
    var symbol: String {
        switch self {
        case .home: return "sparkle"
        case .history: return "clock.arrow.circlepath"
        case .guide: return "questionmark.circle"
        case .settings: return "gearshape"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "Hold your key, talk, and let go."
        case .history: return "Everything you have dictated, newest first."
        case .guide: return "Quick answers to common questions."
        case .settings: return "Your key, refining, and how Incant looks."
        }
    }
}

final class Navigation: ObservableObject {
    static let shared = Navigation()
    @Published var tab: MainTab = .home
    private init() {}
}

struct RootView: View {

    @ObservedObject private var nav = Navigation.shared
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Group {
            if settings.setupDone {
                HStack(spacing: 0) {
                    sidebar
                    content
                }
                .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: settings.setupDone)
        .frame(minWidth: 900, minHeight: 620)
        .background(Theme.background)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                RuneMark(size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Incant")
                        .font(.incantWordmark)
                        .foregroundColor(Theme.text)
                    Text("Speak, and it is written")
                        .font(.incantCaption)
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.lg)
            .accessibilityElement(children: .combine)

            VStack(spacing: Space.xxs) {
                ForEach(MainTab.allCases) { tab in
                    SidebarRow(tab: tab, selected: nav.tab == tab) {
                        nav.tab = tab
                    }
                }
            }
            .padding(.horizontal, Space.xs)

            Spacer(minLength: 0)

            footer
                .padding(Space.md)
        }
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Theme.stroke)
                .frame(width: 1)
        }
    }

    /// One quiet line. While idle and healthy it is a reminder of the key, and
    /// it only switches to a status when there is something to know.
    private var footer: some View {
        HStack(spacing: Space.xs) {
            Circle()
                .fill(footerColor)
                .frame(width: 6, height: 6)
            Text(footerText)
                .font(.incantCaption)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var footerText: String {
        controller.isReady ? "Hold \(settings.hotkeyBinding.label) to talk" : controller.statusText
    }

    private var footerColor: Color {
        switch controller.phase {
        case .failed: return Theme.bad
        case .idle: return controller.isReady ? Theme.good : Theme.warn
        default: return Theme.accent
        }
    }

    // MARK: - Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(nav.tab.title)
                    .font(.incantTitle)
                    .foregroundColor(Theme.text)
                Text(nav.tab.subtitle)
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pageColumn()
            .padding(.top, Space.xl)
            .padding(.bottom, Space.md)

            Group {
                switch nav.tab {
                case .home: HomeView()
                case .history: HistoryView()
                case .guide: GuideView()
                case .settings: SettingsView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
    }
}

/// One row of the sidebar. Its own view so each row can track the pointer:
/// rows used to sit completely still until clicked.
private struct SidebarRow: View {
    let tab: MainTab
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        let iconColor = selected ? Theme.accentInk : (hovering ? Theme.text : Theme.textSecondary)

        Button(action: action) {
            HStack(spacing: Space.xs) {
                Group {
                    if tab == .home {
                        RuneGlyph(color: iconColor)
                            .frame(height: 13)
                    } else {
                        Image(systemName: tab.symbol)
                            .font(.incantSymbol)
                            .foregroundColor(iconColor)
                    }
                }
                .frame(width: 18)
                Text(tab.title)
                    .font(selected ? .incantHeadline : .incantBody)
                    .foregroundColor(selected || hovering ? Theme.text : Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.xs)
            .frame(minHeight: Theme.controlHeight + 2)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(selected ? Theme.selection : (hovering ? Theme.fill : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
