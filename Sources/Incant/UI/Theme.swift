import AppKit
import SwiftUI

/// One place for every colour, size and gap in the app, drawn from the icon.
///
/// Two palettes from the icon's own colourways. Dark is the ember icon opened
/// up: night violet surfaces, parchment text, rune gold as the one accent.
/// Light is the parchment icon: warm paper surfaces and night ink text. Every
/// token below resolves to one or the other at draw time, so the whole app
/// follows Settings > Appearance, or macOS itself when that is set to System.
///
/// Gold is a light colour in both modes. Anything drawn ON gold uses
/// `onAccent`, the night ink, never white: white on gold measures 1.8 to 1.
/// Anything drawn IN gold on a surface uses `accentInk`, which deepens to
/// amber in light mode, because pale gold on paper is unreadable.
///
/// Every text colour here passes WCAG AA (4.5 to 1) on every surface in
/// both modes. The lowest pairing is 4.6.
enum Theme {

    // MARK: Surfaces

    static let background = Color.dynamic(light: 0xF6F1E7, dark: 0x16112A)
    static let sidebar = Color.dynamic(light: 0xEEE6D6, dark: 0x100C1F)
    static let card = Color.dynamic(light: 0xFFFDF9, dark: 0x1E1733)
    static let cardRaised = Color.dynamic(light: 0xF9F2E4, dark: 0x2A2147)
    static let field = Color.dynamic(light: 0xF4EEE2, dark: 0x120E22)

    static let stroke = Color.dynamic(light: 0x1E1733, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let strokeStrong = Color.dynamic(light: 0x1E1733, lightAlpha: 0.18, dark: 0xFFFFFF, darkAlpha: 0.15)

    /// A quiet tint for chips, ghost buttons and key caps.
    static let fill = Color.dynamic(light: 0x1E1733, lightAlpha: 0.05, dark: 0xFFFFFF, darkAlpha: 0.06)
    /// The same tint, pressed or hovered.
    static let fillStrong = Color.dynamic(light: 0x1E1733, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.12)
    /// The selected sidebar row and chosen chips.
    static let selection = Color.dynamic(light: 0xF3B65A, lightAlpha: 0.24, dark: 0xF3B65A, darkAlpha: 0.12)

    // MARK: Text

    static let text = Color.dynamic(light: 0x1E1733, dark: 0xF4ECDC)
    static let textSecondary = Color.dynamic(light: 0x4A4163, dark: 0xB6ABCB)
    static let textTertiary = Color.dynamic(light: 0x675E80, dark: 0x948AAD)

    // MARK: The rune

    /// Candle flame, the light end of the gradient.
    static let accentWarm = Color(hex: 0xFFD68A)
    /// Rune gold. For fills: buttons, switches, the selected segment.
    static let accent = Color(hex: 0xF3B65A)
    /// Ember, the glow behind the rune and the deep end of the gradient.
    static let accentDeep = Color(hex: 0xF08A24)
    /// The accent as a foreground on a surface: icons, chevrons, the selected
    /// tab. Gold in dark mode, amber in light mode.
    static let accentInk = Color.dynamic(light: 0x8A4F08, dark: 0xF3B65A)
    /// Ink for anything drawn on a gold fill.
    static let onAccent = Color(hex: 0x1E1733)

    // MARK: Signals

    static let good = Color.dynamic(light: 0x16704A, dark: 0x6FD3A8)
    static let warn = Color.dynamic(light: 0x8A5D00, dark: 0xF5D36B)
    static let bad = Color.dynamic(light: 0xB42E47, dark: 0xEF6F84)

    // MARK: The icon

    /// The brand mark looks the same in both modes, the way an app icon does
    /// in a light Finder window. These never change with the appearance.
    static let iconTileTop = Color(hex: 0x3A3352)
    static let iconTile = Color(hex: 0x1E1733)

    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accentWarm, accent, accentDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var levelGradient: LinearGradient {
        LinearGradient(
            colors: [accentWarm, accent, accentDeep],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    /// AppKit colour for the window behind the SwiftUI content. Same values as
    /// `background`, so a resize never shows a mismatched edge.
    static let windowBackground = NSColor.dynamic(light: 0xF6F1E7, dark: 0x16112A)

    // MARK: Shape

    /// Cards and panels.
    static let corner: CGFloat = 12
    /// Buttons, fields, chips.
    static let controlCorner: CGFloat = 8

    // MARK: Size

    /// Buttons and text fields share one height, so a field beside a button
    /// lines up top and bottom.
    static let controlHeight: CGFloat = 28
    /// The widest a page of cards grows. Past this the window adds margin
    /// instead, so a switch never drifts far from its label.
    static let contentWidth: CGFloat = 720
}

extension View {
    /// The page column every tab sits in: capped width, standard gutters,
    /// centred once the window is wider than the column.
    func pageColumn() -> some View {
        self
            .frame(maxWidth: Theme.contentWidth, alignment: .leading)
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity)
    }
}

/// The spacing scale. Every gap and inset in the app is one of these, on a
/// four point grid, so nothing sits a point or two off its neighbour.
///
///   xxs 4   a label and the line under it
///   xs  8   items in a row, list rows
///   sm  12  groups inside a card, card header to content
///   md  16  card padding, gaps between cards
///   lg  24  page gutters
///   xl  36  top of the window, clearing the traffic lights
enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 36
}

/// The type scale. Five sizes, built around 13 point body text, which is the
/// macOS standard. Every label in the app uses one of these.
extension Font {
    /// The one big line on the welcome screens. Serif, the same face as the
    /// page titles, so the name reads like something written down.
    static let incantDisplay = Font.system(size: 30, weight: .semibold, design: .serif)
    /// Page titles.
    static let incantTitle = Font.system(size: 22, weight: .semibold, design: .serif)
    /// The app's name in the sidebar.
    static let incantWordmark = Font.system(size: 16, weight: .semibold, design: .serif)
    /// The hero line on the Dictate tab.
    static let incantLead = Font.system(size: 15, weight: .medium)
    /// Card titles, row titles, questions.
    static let incantHeadline = Font.system(size: 13, weight: .semibold)
    /// Main text, toggle labels, answers.
    static let incantBody = Font.system(size: 13)
    /// Descriptions under titles, field help.
    static let incantCallout = Font.system(size: 12)
    /// Badges, timestamps, footnotes.
    static let incantCaption = Font.system(size: 11)
    static let incantCaptionStrong = Font.system(size: 11, weight: .semibold)
    /// Prompt editor, URLs, model names, keys.
    static let incantMono = Font.system(size: 12, design: .monospaced)
    /// Key caps and the shortcut display.
    static let incantKey = Font.system(size: 13, weight: .semibold, design: .rounded)
    /// Button labels.
    static let incantButton = Font.system(size: 12, weight: .semibold)
    /// Status pills and the small symbols beside labels.
    static let incantStatus = Font.system(size: 12, weight: .medium)
    static let incantSymbol = Font.system(size: 12, weight: .semibold)
    /// Numbers on the stat tiles.
    static let incantStat = Font.system(size: 20, weight: .semibold, design: .rounded)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }

    /// A colour that picks its light or dark value when it is drawn, so it
    /// follows the window's appearance without any view re-reading settings.
    static func dynamic(
        light: UInt32,
        lightAlpha: CGFloat = 1,
        dark: UInt32,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(nsColor: NSColor.dynamic(light: light, lightAlpha: lightAlpha, dark: dark, darkAlpha: darkAlpha))
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    static func dynamic(
        light: UInt32,
        lightAlpha: CGFloat = 1,
        dark: UInt32,
        darkAlpha: CGFloat = 1
    ) -> NSColor {
        let lightColor = NSColor(hex: light, alpha: lightAlpha)
        let darkColor = NSColor(hex: dark, alpha: darkAlpha)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        }
    }
}

// MARK: - The rune

/// Coordinates of the Ansuz rune as drawn in the icon artwork, in the icon's
/// own 1024 point space, so the glyph here can never drift from the art.
/// The bounding box includes half the stroke width on every side.
struct RuneGeometry {
    static let minX: CGFloat = 436.56
    static let minY: CGFloat = 274.5
    static let width: CGFloat = 196.8
    static let height: CGFloat = 471.5
    static let strokeWidth: CGFloat = 41
    static let dotRadius: CGFloat = 27.88

    static var aspect: CGFloat { width / height }

    let scale: CGFloat
    let origin: CGPoint

    init(fitting size: CGSize) {
        let fit = min(size.width / RuneGeometry.width, size.height / RuneGeometry.height)
        scale = fit
        origin = CGPoint(
            x: (size.width - RuneGeometry.width * fit) / 2,
            y: (size.height - RuneGeometry.height * fit) / 2
        )
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(
            x: origin.x + (x - RuneGeometry.minX) * scale,
            y: origin.y + (y - RuneGeometry.minY) * scale
        )
    }

    /// The three strokes: the stave, and the two branches falling from it.
    static let strokes: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 457.06, y: 295), CGPoint(x: 457.06, y: 724.68)),
        (CGPoint(x: 457.06, y: 295), CGPoint(x: 612.86, y: 405.7)),
        (CGPoint(x: 457.06, y: 418), CGPoint(x: 612.86, y: 528.7))
    ]

    static let dot = CGPoint(x: 577.04, y: 718.12)
}

/// The Ansuz rune, the Norse rune for speech. Vector strokes, any colour, any
/// size, with the stroke weight scaling so it always matches the icon.
struct RuneGlyph: View {
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let g = RuneGeometry(fitting: geo.size)
            ZStack {
                Path { path in
                    for (from, to) in RuneGeometry.strokes {
                        path.move(to: g.point(from.x, from.y))
                        path.addLine(to: g.point(to.x, to.y))
                    }
                }
                .stroke(
                    color,
                    style: StrokeStyle(
                        lineWidth: RuneGeometry.strokeWidth * g.scale,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

                Circle()
                    .fill(color)
                    .frame(
                        width: RuneGeometry.dotRadius * 2 * g.scale,
                        height: RuneGeometry.dotRadius * 2 * g.scale
                    )
                    .position(g.point(RuneGeometry.dot.x, RuneGeometry.dot.y))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(RuneGeometry.aspect, contentMode: .fit)
    }
}

/// The app icon in miniature: night tile, faint ring, glowing gold rune.
/// Used wherever the interface signs its name.
struct RuneMark: View {
    var size: CGFloat
    var glowing: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.iconTileTop, Theme.iconTile],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            Circle()
                .strokeBorder(Theme.accent.opacity(0.16), lineWidth: max(0.75, size * 0.006))
                .padding(size * 0.1)
            RuneGlyph(color: Theme.accent)
                .frame(height: size * 0.55)
                .shadow(
                    color: Theme.accentDeep.opacity(glowing ? 0.95 : 0.6),
                    radius: glowing ? size * 0.14 : size * 0.07
                )
        }
        .frame(width: size, height: size)
    }
}

/// The rune as a template image for AppKit, chiefly the menu bar, where
/// macOS tints it to match the bar and dark or light mode.
enum RuneImage {
    static func template(height: CGFloat = 15) -> NSImage {
        let scale = height / RuneGeometry.height
        let size = NSSize(width: RuneGeometry.width * scale, height: height)

        let image = NSImage(size: size, flipped: true) { _ in
            func point(_ p: CGPoint) -> NSPoint {
                NSPoint(
                    x: (p.x - RuneGeometry.minX) * scale,
                    y: (p.y - RuneGeometry.minY) * scale
                )
            }

            let path = NSBezierPath()
            for (from, to) in RuneGeometry.strokes {
                path.move(to: point(from))
                path.line(to: point(to))
            }
            path.lineWidth = RuneGeometry.strokeWidth * scale
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            path.stroke()

            let r = RuneGeometry.dotRadius * scale
            let c = point(RuneGeometry.dot)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Incant"
        return image
    }
}
