import SwiftUI
import AppKit

// MARK: - Accent (used sparingly: progress, the current-passage mark, primary buttons)

enum Accent {
    static let all: [(name: String, color: Color)] = [
        ("Gold", Color(red: 0.84, green: 0.69, blue: 0.42)),     // champagne gold
        ("Iris", Color(red: 0.58, green: 0.56, blue: 0.98)),     // soft periwinkle
        ("Lagoon", Color(red: 0.30, green: 0.74, blue: 0.76)),   // clear teal
        ("Sakura", Color(red: 0.94, green: 0.57, blue: 0.69)),   // cherry-blossom pink
        ("Fern", Color(red: 0.46, green: 0.77, blue: 0.54)),     // fresh green
        ("Ember", Color(red: 0.96, green: 0.56, blue: 0.38)),    // warm coral
        ("Moon", Color(red: 0.76, green: 0.78, blue: 0.84)),     // silver
    ]

    static func color(_ name: String) -> Color {
        all.first { $0.name == name }?.color ?? all[0].color
    }
}

// MARK: - Layout

/// One spacing scale for every page, so they all line up.
enum Spacing {
    static let gutter: CGFloat = 40      // left / right page margin
    static let top: CGFloat = 34         // first line of content below the top bar
    static let bottom: CGFloat = 48
    static let section: CGFloat = 28     // between sections
    static let group: CGFloat = 14       // within a section
}

// MARK: - Palette

enum Palette {
    /// The reading surface: warm off-white in light mode, soft near-black in dark mode.
    static let paper = dynamic(light: NSColor(red: 0.985, green: 0.978, blue: 0.965, alpha: 1),
                               dark: NSColor(red: 0.043, green: 0.041, blue: 0.039, alpha: 1))
    /// Reading text: warm ivory on black, deep brown-black on paper.
    static let ink = dynamic(light: NSColor(red: 0.10, green: 0.09, blue: 0.08, alpha: 1),
                             dark: NSColor(red: 0.93, green: 0.90, blue: 0.84, alpha: 1))
    static let gold = Color(red: 0.84, green: 0.69, blue: 0.42)
    /// The library sidebar: a step lighter (dark) or darker (light) than the page, same family.
    static let sidebar = dynamic(light: NSColor(red: 0.955, green: 0.946, blue: 0.93, alpha: 1),
                                 dark: NSColor(red: 0.075, green: 0.071, blue: 0.066, alpha: 1))
    static let hairline = dynamic(light: NSColor.black.withAlphaComponent(0.08),
                                  dark: NSColor(red: 1, green: 0.92, blue: 0.75, alpha: 0.08))
    static let wash = dynamic(light: NSColor.black.withAlphaComponent(0.035),
                              dark: NSColor.white.withAlphaComponent(0.05))

    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension Font {
    /// The book face used for reading.
    static func reading(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

// MARK: - Small components

/// Plain icon button for transport controls. `solid` draws a filled circle (the play button).
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 14
    var solid = false
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: solid ? .bold : .medium))
                .foregroundStyle(solid ? AnyShapeStyle(Palette.paper) : AnyShapeStyle(hover ? Color.primary : Color.primary.opacity(0.7)))
                .frame(width: solid ? 34 : 28, height: solid ? 34 : 28)
                .background {
                    if solid { Circle().fill(Color.primary.opacity(hover ? 0.85 : 1)) }
                    else if hover { Circle().fill(Palette.wash) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .onHover { hover = $0 }
        .help(help)
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(duration: 0.18, bounce: 0.3), value: configuration.isPressed)
    }
}

/// Text button that stays quiet until hovered.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietBody(configuration: configuration) }
    private struct QuietBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hover ? Color.primary : Color.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Palette.wash : .clear))
                .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Small key-cap label like ⌥⌘R.
struct KeyCap: View {
    let keys: String
    var body: some View {
        Text(keys)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

/// Three little bars that move while audio plays.
struct PlayingBars: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3) { i in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 2, height: 3 + 6 * abs(sin(t * 3.4 + Double(i) * 1.3)))
                }
            }
            .frame(width: 10, height: 10, alignment: .bottom)
        }
    }
}

extension View {
    /// Shows the pointing-hand cursor while hovering.
    func pointingHandCursor() -> some View {
        onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}

// MARK: - Lark buttons

/// Lark's own buttons, replacing the stock macOS ones.
/// - primary: filled with the accent colour, for the one main action on a page
/// - secondary: soft fill with a fine outline, for everything else
/// - destructive: like secondary, in red
struct LarkButton: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind: Kind = .secondary
    var large = false

    func makeBody(configuration: Configuration) -> some View { LarkButtonBody(configuration: configuration, kind: kind, large: large) }

    private struct LarkButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let large: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: large ? 11 : 9, style: .continuous)
            configuration.label
                .font(.system(size: large ? 13.5 : 12.5, weight: kind == .primary ? .semibold : .medium))
                .labelStyle(LarkLabelStyle())
                .foregroundStyle(kind == .primary ? Color.black.opacity(0.86) : (kind == .destructive ? Color.red : Color.primary))
                .padding(.horizontal, large ? 18 : 13)
                .frame(height: large ? 36 : 30)
                .background {
                    switch kind {
                    case .primary:
                        shape.fill(Color.accentColor)
                            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom)))
                    case .secondary, .destructive:
                        shape.fill(Palette.wash.opacity(hover ? 2.4 : 1.6))
                    }
                }
                .overlay(shape.strokeBorder(kind == .primary ? Color.white.opacity(0.12) : Palette.hairline.opacity(1.6), lineWidth: 1))
                .brightness(kind == .primary && hover ? 0.06 : 0)
                .shadow(color: kind == .primary ? Color.accentColor.opacity(hover ? 0.35 : 0.2) : .clear, radius: 6, y: 2)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
                .animation(.spring(duration: 0.18, bounce: 0.3), value: configuration.isPressed)
        }
    }
}

private struct LarkLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 11, weight: .bold))
            configuration.title
        }
    }
}

extension ButtonStyle where Self == LarkButton {
    static var larkPrimary: LarkButton { LarkButton(kind: .primary) }
    static var larkPrimaryLarge: LarkButton { LarkButton(kind: .primary, large: true) }
    static var lark: LarkButton { LarkButton(kind: .secondary) }
    static var larkDestructive: LarkButton { LarkButton(kind: .destructive) }
}

/// A sliding pill selector (same look as the main tabs), replacing segmented controls.
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button {
                    withAnimation(.spring(duration: 0.28, bounce: 0.2)) { selection = value }
                } label: {
                    Text(title)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background {
                            if on { Capsule().fill(Color.primary.opacity(0.13)).matchedGeometryEffect(id: "pill", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.wash))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .fixedSize()
    }
}
