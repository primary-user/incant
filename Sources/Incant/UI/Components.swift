import SwiftUI
import AppKit

// Shared building blocks. Every size and gap here comes from Theme, Space and
// the Font scale, so a card on one tab is built exactly like a card on the
// next. If something needs a new size, add it to the scale rather than here.

// MARK: - Blur

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}

// MARK: - Cards

struct CardModifier: ViewModifier {
    var padding: CGFloat
    var fill: Color

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle(padding: CGFloat = Space.md, fill: Color = Theme.card) -> some View {
        modifier(CardModifier(padding: padding, fill: fill))
    }
}

/// A titled card. The header is always icon, title, one line of help, and an
/// optional control on the right, so every card reads the same way.
struct SectionCard<Accessory: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String?
    let accessory: Accessory
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .center, spacing: Space.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.accentInk)
                        .frame(width: 18)
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .font(.incantHeadline)
                        .foregroundColor(Theme.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.incantCallout)
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.sm)
                accessory
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

extension SectionCard where Accessory == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            accessory: { EmptyView() },
            content: content
        )
    }
}

/// The hairline between groups inside a card.
struct CardDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.stroke)
            .frame(height: 1)
    }
}

/// A setting's name with one line of help under it.
struct FieldLabel: View {
    var title: String
    var detail: String?

    init(_ title: String, _ detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(title)
                .font(.incantHeadline)
                .foregroundColor(Theme.text)
            if let detail {
                Text(detail)
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Label on the left, switch on the right edge. The macOS settings layout,
/// so the switches line up in a column instead of trailing their labels.
struct SwitchRow: View {
    var title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            FieldLabel(title, detail)
            Spacer(minLength: Space.sm)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.accent)
        }
    }
}

// MARK: - Buttons

/// A button style cannot hold state, so this small wrapper watches the
/// pointer for it. Every button brightens a little under the pointer, which
/// is how you can tell what is clickable before you click.
private struct HoverTracking<Content: View>: View {
    @State private var hovering = false
    private let content: (Bool) -> Content

    init(@ViewBuilder content: @escaping (Bool) -> Content) {
        self.content = content
    }

    var body: some View {
        content(hovering)
            .onHover { hovering = $0 }
    }
}

struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let enabled = isEnabled
        return HoverTracking { hovering in
            configuration.label
                .font(.incantButton)
                // Night ink, not white. White on the gold measures 1.8 to 1.
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Space.sm)
                .frame(minHeight: Theme.controlHeight)
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .fill(Theme.accentGradient)
                        .brightness(hovering && enabled ? 0.06 : 0)
                        .opacity(configuration.isPressed ? 0.75 : 1)
                )
                .opacity(enabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous))
        }
    }
}

struct GhostButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let enabled = isEnabled
        let isDestructive = destructive
        return HoverTracking { hovering in
            configuration.label
                .font(.incantButton)
                .foregroundColor(isDestructive ? Theme.bad : (hovering && enabled ? Theme.text : Theme.textSecondary))
                .padding(.horizontal, Space.sm)
                .frame(minHeight: Theme.controlHeight)
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .fill(configuration.isPressed || (hovering && enabled) ? Theme.fillStrong : Theme.fill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .strokeBorder(isDestructive ? Theme.bad.opacity(0.45) : Theme.stroke, lineWidth: 1)
                )
                // A disabled button used to look exactly like an enabled one.
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous))
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let enabled = isEnabled
        return HoverTracking { hovering in
            configuration.label
                .font(.incantSymbol)
                .foregroundColor(hovering && enabled ? Theme.text : Theme.textSecondary)
                .frame(width: Theme.controlHeight, height: Theme.controlHeight)
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .fill(configuration.isPressed || (hovering && enabled) ? Theme.fillStrong : Theme.fill)
                )
                .opacity(enabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous))
        }
    }
}

// MARK: - Inputs

private struct FieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Space.sm)
            .frame(minHeight: Theme.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(Theme.field)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }
}

struct PlainField: View {
    var placeholder: String
    @Binding var text: String
    var monospaced = false

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .incantMono : .incantBody)
            .foregroundColor(Theme.text)
            .modifier(FieldChrome())
    }
}

/// Secret field with a reveal button, used for the AI service key.
struct KeyField: View {
    var placeholder: String
    @Binding var text: String
    @State private var revealed = false

    init(placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        self._text = text
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            Group {
                if revealed {
                    TextField(placeholder, text: $text)
                } else {
                    SecureField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(.incantMono)
            .foregroundColor(Theme.text)

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help(revealed ? "Hide" : "Show")
            .accessibilityLabel(revealed ? "Hide the key" : "Show the key")
        }
        .modifier(FieldChrome())
    }
}

// MARK: - Bits and pieces

struct KeyCap: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.incantKey)
            .foregroundColor(Theme.text)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xxs)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(Theme.fillStrong)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .strokeBorder(Theme.strokeStrong, lineWidth: 1)
            )
    }
}

struct StatusPill: View {
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: Space.xs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.incantStatus)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xxs)
        .background(Capsule().fill(Theme.fill))
        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

struct MetaBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.incantCaption)
            .foregroundColor(Theme.textTertiary)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, 2)
            .background(Capsule().fill(Theme.fill))
    }
}

/// The gold badge for an entry Incant refined.
struct AccentBadge: View {
    var text: String
    var systemImage: String

    var body: some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .bold))
            Text(text)
                .font(.incantCaptionStrong)
        }
        .foregroundColor(Theme.accentInk)
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 2)
        .background(Capsule().fill(Theme.selection))
    }
}

/// Live level bars. Driven by the recorder, so it moves with your actual voice.
struct WaveformView: View {
    var levels: [Float]
    var idle: Bool

    var body: some View {
        GeometryReader { geo in
            let count = max(levels.count, 1)
            let spacing: CGFloat = 2.5
            let barWidth = max(1.5, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))

            HStack(alignment: .center, spacing: spacing) {
                ForEach(levels.indices, id: \.self) { index in
                    Capsule()
                        .fill(idle ? AnyShapeStyle(Theme.fillStrong) : AnyShapeStyle(Theme.levelGradient))
                        .frame(
                            width: barWidth,
                            height: max(3, CGFloat(levels[index]) * geo.size.height)
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
}

/// The waveform wired to the live level. This is the only view that watches
/// the meter, so talking does not rebuild the rest of the window.
struct LiveWaveform: View {
    var idle: Bool
    @ObservedObject private var meter = LevelMeter.shared

    init(idle: Bool) {
        self.idle = idle
    }

    var body: some View {
        WaveformView(levels: meter.levels, idle: idle)
            .animation(.linear(duration: 0.06), value: meter.levels)
            .accessibilityHidden(true)
    }
}

/// The icon tile with a glow that breathes with your voice. Like the
/// waveform it watches the meter itself, so nothing around it redraws.
struct VoiceRune: View {
    var size: CGFloat
    var listening: Bool
    @ObservedObject private var meter = LevelMeter.shared

    init(size: CGFloat, listening: Bool) {
        self.size = size
        self.listening = listening
    }

    var body: some View {
        let level = listening ? CGFloat(meter.levels.last ?? 0) : 0
        RuneMark(size: size, glowing: listening)
            .shadow(
                color: Theme.accentDeep.opacity(listening ? 0.35 + 0.45 * level : 0.18),
                radius: listening ? size * (0.12 + 0.3 * level) : size * 0.1
            )
            .scaleEffect(listening ? 1 + 0.04 * level : 1)
            .animation(.easeOut(duration: 0.12), value: level)
            .animation(.easeOut(duration: 0.25), value: listening)
            .accessibilityHidden(true)
    }
}
