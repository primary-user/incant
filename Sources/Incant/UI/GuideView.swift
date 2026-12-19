import SwiftUI

/// The Help tab. Kept to the questions that decide whether Incant works for
/// someone: how to use it, why text came out unrefined, where their words
/// go, and the two fixes that cover nearly every "it stopped working".
/// Anything a person can learn by looking at the app does not belong here.
struct GuideView: View {

    @ObservedObject private var settings = AppSettings.shared

    /// The first answer starts open, so the tab never looks like a wall of
    /// closed doors.
    @State private var open: Set<String> = ["use"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(sections) { section in
                    SectionCard(title: section.title, systemImage: section.symbol) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 {
                                    CardDivider()
                                }
                                HelpRow(
                                    entry: entry,
                                    isOpen: open.contains(entry.id),
                                    isFirst: index == 0,
                                    isLast: index == section.entries.count - 1
                                ) {
                                    toggle(entry.id)
                                }
                            }
                        }
                    }
                }

                footer
            }
            .pageColumn()
            .padding(.bottom, Space.lg)
        }
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text("Still stuck? Open Diagnostics at the bottom of the Dictate tab to see what Incant sees.")
                .font(.incantCallout)
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.md)
            Button("Show the welcome again") { settings.setupDone = false }
                .buttonStyle(.plain)
                .font(.incantCaption)
                .foregroundColor(Theme.accentInk)
            Text("Version \(appVersion)")
                .font(.incantCaption)
                .foregroundColor(Theme.textTertiary)
        }
        .padding(.horizontal, Space.xxs)
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            if open.contains(id) {
                open.remove(id)
            } else {
                open.insert(id)
            }
        }
    }

    // MARK: - Answers

    private var key: String { settings.hotkeyBinding.label }

    private var sections: [HelpSection] {
        [
            HelpSection(
                id: "using",
                title: "Using Incant",
                symbol: "keyboard",
                entries: [
                    HelpEntry(
                        id: "use",
                        question: "How do I dictate?",
                        answer: "Click where you want the words to go. Hold \(key), talk, and let go. Your words are pasted at the cursor, in any app. The panel at the bottom of the screen shows them as you speak. You can talk for up to fifteen minutes at a time. To throw a take away, press Escape while you are still holding the key."
                    ),
                    HelpEntry(
                        id: "faster",
                        question: "Can Incant start listening sooner?",
                        answer: "Yes. By default the mic opens when you press the key, which takes a moment, so wait for the sound before you talk. In Settings, set Start listening to 5 min after use or Always, and every press starts instantly, even catching the moment just before it. The trade off is the orange mic dot staying on while the mic is ready."
                    ),
                    HelpEntry(
                        id: "dock",
                        question: "Where does Incant live?",
                        answer: "In the menu bar. Look for the rune at the top right of your screen, and click it to open this window, History or Settings. Incant only shows in the Dock while this window is open, and closing the window leaves it running."
                    ),
                    HelpEntry(
                        id: "key",
                        question: "Can I use a different key?",
                        answer: "Yes. Open Settings and pick a suggested key, or press Record your own. Two modifier keys held together, like Control and Option, work best because neither does anything on its own. The fn key often does not work on external keyboards."
                    ),
                ]
            ),
            HelpSection(
                id: "refining",
                title: "Refining",
                symbol: "sparkles",
                entries: [
                    HelpEntry(
                        id: "what",
                        question: "What does Refine my words do?",
                        answer: "It removes ums and uhs, repeated words, and the start of a sentence you changed your mind about, then fixes the punctuation. It never adds ideas and never answers a question you dictated. History shows both versions. Switch to Original to see exactly what you said."
                    ),
                    HelpEntry(
                        id: "unrefined",
                        question: "Why wasn't my text refined?",
                        answer: "Usually one of three reasons. A short sentence with nothing to fix skips refining, because it is already right. Apple Intelligence may be turned off, and refining on this Mac needs it. Or the result changed your words so much that Incant pasted your original instead, to be safe."
                    ),
                    HelpEntry(
                        id: "dictionary",
                        question: "Incant keeps misspelling a name or word.",
                        answer: "Add it to your dictionary. In History, right click the dictation and choose Fix a misheard word, then type what Incant heard and what you meant. Or add words in Settings under Dictionary. From then on Incant spells it your way."
                    ),
                    HelpEntry(
                        id: "service",
                        question: "Can I use Gemini or another AI?",
                        answer: "Yes, and it is often more faithful to how you talk than Apple's model. In Settings, set Refine with to AI service, choose Gemini, and paste a key. Get a free key opens Google AI Studio, where a free key takes a minute to make. OpenAI, Groq, OpenRouter, DeepSeek and a local Ollama are in the same menu. With a service, the text to refine is sent to it, and your key stays in your Mac's Keychain."
                    ),
                ]
            ),
            HelpSection(
                id: "privacy",
                title: "Privacy",
                symbol: "lock.shield",
                entries: [
                    HelpEntry(
                        id: "leave",
                        question: "Does anything leave my Mac?",
                        answer: "No, unless you set up an AI service. Speech recognition and refining both run on this Mac, and your audio is never saved or sent anywhere. With an AI service, only the text to refine is sent to it. History stays on this Mac, and you choose in Settings how long it is kept, down to not at all. Check for updates asks GitHub whether a newer version exists, and only when you click it."
                    ),
                ]
            ),
            HelpSection(
                id: "trouble",
                title: "Troubleshooting",
                symbol: "wrench.and.screwdriver",
                entries: [
                    HelpEntry(
                        id: "update",
                        question: "The key stopped working after an update.",
                        answer: "macOS sometimes forgets the Accessibility permission when an app updates. Open System Settings > Privacy & Security > Accessibility, select Incant, remove it with the minus button, and add it again. Or open Diagnostics on the Dictate tab and press Reset and ask again."
                    ),
                    HelpEntry(
                        id: "newversion",
                        question: "How do I get a new version?",
                        answer: "Open Settings and press Check for updates. If a newer version is out, Get it opens the download page. Drag the new Incant over the old one in Applications."
                    ),
                    HelpEntry(
                        id: "nopaste",
                        question: "My words were not pasted.",
                        answer: "Incant pastes wherever the cursor is when you let go. If no text field was selected, or a password field was open, nothing lands. Unless you turned History off, your words are saved there, ready to copy."
                    ),
                ]
            ),
        ]
    }
}

// MARK: - Model

private struct HelpSection: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let entries: [HelpEntry]
}

private struct HelpEntry: Identifiable {
    let id: String
    let question: String
    let answer: String
}

// MARK: - Row

private struct HelpRow: View {
    let entry: HelpEntry
    let isOpen: Bool
    /// The card already pads its edges, so the first and last rows drop
    /// their outer padding. Otherwise the top and bottom gaps run double.
    let isFirst: Bool
    let isLast: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(entry.question)
                        .font(.incantHeadline)
                        .foregroundColor(isOpen || hovering ? Theme.text : Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Space.xs)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(isOpen ? Theme.accentInk : Theme.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.top, isFirst ? 0 : Space.sm)
                .padding(.bottom, isLast && !isOpen ? 0 : Space.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }

            if isOpen {
                Text(entry.answer)
                    .font(.incantBody)
                    .foregroundColor(Theme.textSecondary)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, isLast ? 0 : Space.sm)
                    .transition(.opacity)
            }
        }
    }
}
