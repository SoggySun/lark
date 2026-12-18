import SwiftUI

/// Jet black with a soft mauve glow and orchid accents.
enum Pal {
    /// A colour that follows light and dark mode.
    static func adaptive(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
    }
    static let paper = adaptive(light: Color(red: 1, green: 1, blue: 1), dark: Color(red: 0, green: 0, blue: 0))        // white / AMOLED black
    static let raised = adaptive(light: Color(red: 0.95, green: 0.95, blue: 0.97), dark: Color(red: 0.07, green: 0.065, blue: 0.07))
    static let ink = adaptive(light: Color(red: 0.05, green: 0.05, blue: 0.07), dark: Color.white)
    static let accent = adaptive(light: Color(red: 0.62, green: 0.28, blue: 0.68), dark: Color(red: 0.89, green: 0.66, blue: 0.91))     // orchid
    static let mauve = adaptive(light: Color(red: 0.86, green: 0.76, blue: 0.88), dark: Color(red: 0.62, green: 0.42, blue: 0.60))       // card fill
    static let glow = adaptive(light: Color(red: 0.2, green: 0.2, blue: 0.25), dark: Color(red: 0.96, green: 0.97, blue: 1.0))
    static let accentGradient = LinearGradient(
        colors: [ink, accent],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// A white pill, 46 pt tall, bold dark label: the main action. Presses in slightly.
struct PlayPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .labelStyle(PillLabelStyle())
            .foregroundStyle(Pal.paper)
            .padding(.horizontal, 22)
            .frame(height: 46)
            .background(Capsule().fill(Pal.ink))
            .overlay(Capsule().strokeBorder(Pal.ink.opacity(0.4), lineWidth: 0.5))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, new in new }
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon.font(.body.weight(.bold)); configuration.title }
    }
}

/// The lark mark: a disc with a rising wing and head cut out of it (fill with even-odd).
/// Canto's mark: lines of text with one lit pill, the word being spoken.
struct LarkShape: Shape {
    var flap: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 256
        var path = Path()
        for (x, y, w, h) in [(40, 46, 150, 36), (40, 110, 84, 36), (138, 102, 78, 52), (40, 174, 120, 36)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            path.addRoundedRect(in: CGRect(x: rect.minX + x * s, y: rect.minY + y * s, width: w * s, height: h * s),
                                cornerSize: CGSize(width: h * s / 2, height: h * s / 2))
        }
        return path
    }
}

struct LarkMark: View {
    var body: some View {
        LarkShape().fill(Pal.accentGradient, style: FillStyle(eoFill: true)).aspectRatio(1, contentMode: .fit)
    }
}

/// A book cover: the real one when the EPUB has it, otherwise a quiet sand-on-obsidian tile.
struct CoverView: View {
    let book: Book
    @ObservedObject private var store = BookStore.shared
    var glow = true
    var body: some View {
        Group {
            if let img = store.cover(book) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Pal.raised, Pal.paper], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 10) {
                        LarkMark().frame(width: 34)
                        Text(book.title).font(.system(.footnote, design: .rounded).weight(.semibold))
                            .foregroundStyle(Pal.ink).multilineTextAlignment(.center).lineLimit(4).padding(.horizontal, 10)
                    }
                }
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .modifier(CoverEdge(on: glow))
    }
}

extension View {
    /// Page background shared by every screen.
    func larkPage() -> some View {
        background(Pal.paper.ignoresSafeArea()).scrollContentBackground(.hidden)
    }
}

/// A card background that extends the book's cover: the cover, blurred and darkened (or the glow, if it has none).
struct CoverBackdrop: View {
    let book: Book
    @ObservedObject private var store = BookStore.shared
    var body: some View {
        ZStack {
            if let img = store.cover(book) {
                Image(uiImage: img).resizable().scaledToFill().blur(radius: 30).overlay(Color.black.opacity(0.45))
            } else {
                LinearGradient(colors: [Pal.mauve.opacity(0.75), Pal.raised], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

extension View {
    /// A thin white edge with a wide, soft white halo around it (diffused, not a hard shadow).
    func neutronEdge(_ radius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Pal.glow.opacity(0.22), lineWidth: 1))
            .shadow(color: Pal.glow.opacity(0.09), radius: 14)
            .shadow(color: Pal.glow.opacity(0.05), radius: 34)
    }
}

/// Book covers glow on their own, but not when they sit inside a card that already glows.
struct CoverEdge: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Pal.ink.opacity(0.12))) } else { content.overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Pal.ink.opacity(0.12))) }
    }
}

extension View {
    /// Apple Books puts its big serif title in the top bar, level with the buttons, instead of below it.
    func bookTitle(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(title).font(.system(size: 34, weight: .bold, design: .serif)).foregroundStyle(Pal.ink).fixedSize()
                }.sharedBackgroundVisibility(.hidden)
            }
    }
}
