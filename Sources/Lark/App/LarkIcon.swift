import AppKit
import SwiftUI
import Combine

/// Lark's mark: a bird in flight drawn as two soft wings. `flap` moves the wings
/// (-1 = down stroke, 0 = glide, 1 = up stroke) so the icon can come alive while reading.
extension LarkGlyph {

    static let goldColors: [NSColor] = [NSColor(red: 1, green: 1, blue: 1, alpha: 1),
                                        NSColor(red: 0.90, green: 0.91, blue: 0.95, alpha: 1),
                                        NSColor(red: 0.78, green: 0.78, blue: 0.84, alpha: 1)]

    /// Black-on-clear template image for the menu bar (macOS tints it to match the bar).
    static func menuBarImage(flap: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(path(in: CGRect(x: 0, y: -3, width: 22, height: 21), flap: flap))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// SwiftUI version of the mark, animatable.
struct LarkShape: Shape {
    var quillWeight: CGFloat = 0.022
    var flap: CGFloat = 0
    var animatableData: CGFloat {
        get { flap }
        set { flap = newValue }
    }
    /// LarkGlyph draws with y pointing up (Core Graphics); SwiftUI's y points down, so flip it.
    func path(in rect: CGRect) -> Path {
        let flip = CGAffineTransform(translationX: 0, y: rect.minY * 2 + rect.height).scaledBy(x: 1, y: -1)
        return Path(LarkGlyph.path(in: rect, flap: flap, quillWeight: quillWeight)).applying(flip)
    }
}

/// The app tile used in the sidebar and About: dark glass square with the white bird and a small dawn dot.
struct LarkMark: View {
    var size: CGFloat = 26
    var flap: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.10), Color(white: 0.015)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(Palette.gold.opacity(0.25), lineWidth: 0.6))
            LarkShape(flap: flap)
                .fill(LinearGradient(colors: LarkGlyph.goldColors.map { Color(nsColor: $0) },
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * 0.82, height: size * 0.82)
        }
        .frame(width: size, height: size)
    }
}

/// Drives the wing beat everywhere (menu bar, Dock, sidebar) while something is being read.
@MainActor
final class IconAnimator: ObservableObject {
    static let shared = IconAnimator()
    @Published private(set) var flap: CGFloat = 0
    private var timer: Timer?
    private var phase: Double = 0
    private var tick = 0
    private var bag = Set<AnyCancellable>()

    func start(observing player: SpeechPlayer) {
        player.$state
            .removeDuplicates()
            .sink { [weak self] s in self?.setActive(s == .playing) }
            .store(in: &bag)
        Settings.shared.$accent.sink { _ in DispatchQueue.main.async { AppIcon.update(flap: 0) } }.store(in: &bag)
        AppIcon.update(flap: 0)
    }

    private func setActive(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else {
            flap = 0
            AppIcon.update(flap: 0)
            return
        }
        // A gentle beat: a few flaps, then a glide, repeating. ~12 fps is plenty for an icon.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.phase += 1.0 / 12
                // A few wing beats, then a glide.
                let cycle = self.phase.truncatingRemainder(dividingBy: 3.0)
                self.flap = cycle < 1.6 ? CGFloat(sin(cycle * .pi * 2 / 0.8)) : 0
                self.tick += 1
                if self.tick % 4 == 0 { AppIcon.update(flap: (self.flap * 2).rounded() / 2) }
            }
        }
    }
}

/// The Dock / Finder icon.
@MainActor
enum AppIcon {
    private static var lastFlap: CGFloat = .nan

    static func update(flap: CGFloat) {
        guard flap != lastFlap else { return }
        lastFlap = flap
        NSApp.applicationIconImage = render(size: 256, flap: flap, accent: NSColor(Accent.color(Settings.shared.accent)))
    }

    nonisolated static func render(size: CGFloat, flap: CGFloat, accent: NSColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let inset = size * 0.098
            let tile = r.insetBy(dx: inset, dy: inset)
            let rounded = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)

            NSGraphicsContext.current?.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowBlurRadius = size * 0.028
            sh.shadowOffset = NSSize(width: 0, height: -size * 0.01)
            sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
            sh.set()
            NSGradient(colors: [NSColor(white: 0.10, alpha: 1), NSColor(white: 0.015, alpha: 1)])!.draw(in: rounded, angle: -90)
            NSGraphicsContext.current?.restoreGraphicsState()

            // Hairline edge.
            NSColor(red: 0.85, green: 0.70, blue: 0.42, alpha: 0.22).setStroke()
            rounded.lineWidth = max(1, size * 0.004)
            rounded.stroke()

            let birdRect = CGRect(x: tile.minX + tile.width * 0.08, y: tile.minY + tile.height * 0.07,
                                  width: tile.width * 0.84, height: tile.width * 0.84)
            ctx.saveGState()
            ctx.addPath(LarkGlyph.path(in: birdRect, flap: flap))
            ctx.clip()
            let gold = CGGradient(colorsSpace: nil, colors: LarkGlyph.goldColors.map(\.cgColor) as CFArray, locations: [0, 0.55, 1])!
            ctx.drawLinearGradient(gold, start: CGPoint(x: birdRect.minX, y: birdRect.maxY), end: CGPoint(x: birdRect.maxX, y: birdRect.minY), options: [])
            ctx.restoreGState()
            return true
        }
    }

    /// Writes the static icon PNG used for the Finder icon (called by the build script).
    nonisolated static func writePNG(to path: String) {
        let img = render(size: 1024, flap: 0, accent: .white)
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
