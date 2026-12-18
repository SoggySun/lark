import SwiftUI
#if canImport(AppKit)
import AppKit
typealias PlatformView = NSView
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformView = UIView
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif
import CoreText
import Combine

/// The passage being read, lit word by word in time with the voice.
///
/// Ported from Encore's lyrics view: everything is animated by Core Animation (full refresh rate,
/// no per-frame work on the main thread). Each word is revealed by a soft gradient that sweeps
/// across it, its letters lift a touch as they light and settle back, and a faint glow follows
/// the word being spoken. Timings come from the voice (ElevenLabs reports them exactly; Mac
/// voices are estimated and corrected word by word).
/// Where the view finds the player (the Mac and iPhone apps each have their own state object).
enum KaraokeSource {
    #if os(macOS)
    @MainActor static var player: () -> SpeechPlayer = { AppState.shared.player }
    #else
    @MainActor static var player: () -> SpeechPlayer = { fatalError("KaraokeSource.player not set") }
    #endif
}

struct KaraokePassage {
    let text: String
    let fontSize: CGFloat
    let lineSpacing: CGFloat

    private func size(_ proposal: ProposedViewSize) -> CGSize {
        let width = proposal.width ?? 600
        return CGSize(width: width,
                      height: KaraokePassageView.measure(text: text, fontSize: fontSize, lineSpacing: lineSpacing, width: width).height)
    }
}

#if os(macOS)
extension KaraokePassage: NSViewRepresentable {
    func makeNSView(context: Context) -> KaraokePassageView { KaraokePassageView() }
    func updateNSView(_ v: KaraokePassageView, context: Context) {
        v.configure(text: text, fontSize: fontSize, lineSpacing: lineSpacing)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KaraokePassageView, context: Context) -> CGSize? { size(proposal) }
}
#else
extension KaraokePassage: UIViewRepresentable {
    func makeUIView(context: Context) -> KaraokePassageView { KaraokePassageView() }
    func updateUIView(_ v: KaraokePassageView, context: Context) {
        v.configure(text: text, fontSize: fontSize, lineSpacing: lineSpacing)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KaraokePassageView, context: Context) -> CGSize? { size(proposal) }
}
#endif

final class KaraokePassageView: PlatformView {
    private let dim = CALayer()
    private let glowHost = CALayer()
    private let litHost = CALayer()

    private var text = ""
    private var fontSize: CGFloat = 18
    private var lineSpacing: CGFloat = 8
    private var builtWidth: CGFloat = 0
    private var image: CGImage?
    private var rects: [CGRect?] = []
    private var layoutSize: CGSize = .zero
    private var scale: CGFloat = 2
    private var timings: [WordTiming] = []
    private var letters: [Letter] = []
    private var words: [Word] = []
    private var subs = Set<AnyCancellable>()

    private struct Letter {
        var layer: CALayer; var mask: CALayer
        var xInWord: CGFloat; var wordWidth: CGFloat
        var sweepStart: Double; var sweepDur: Double
        var hit: Double
    }
    private struct Word { var layer: CALayer; var start: Double; var decay: Double }

    /// The highlight runs a hair ahead of the voice so it feels in step rather than behind.
    private let lead = 0.06

    #if os(macOS)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); setUp() }
    required init?(coder: NSCoder) { fatalError() }
    private var root: CALayer { layer! }
    private var screenScale: CGFloat { window?.backingScaleFactor ?? 2 }
    #else
    override init(frame: CGRect) { super.init(frame: frame); setUp() }
    required init?(coder: NSCoder) { fatalError() }
    private var root: CALayer { layer }
    private var screenScale: CGFloat { traitCollection.displayScale }
    #endif

    private func setUp() {
        #if os(macOS)
        wantsLayer = true
        layer = CALayer()
        #endif
        for l in [dim, glowHost, litHost] {
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
            root.addSublayer(l)
        }
        MainActor.assumeIsolated {
            let p = KaraokeSource.player()
            p.$timings.receive(on: RunLoop.main).sink { [weak self] _ in
                self?.adoptTimings()
            }.store(in: &subs)
            p.$clockEpoch.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.resync() }
            }.store(in: &subs)
        }
    }

    // MARK: Text layout

    static func font(_ size: CGFloat) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size)
        #if os(macOS)
        if let serif = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: serif, size: size) { return f }
        #else
        if let rounded = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: rounded, size: size) }
        #endif
        return base
    }

    static func attributed(_ text: String, fontSize: CGFloat, lineSpacing: CGFloat, color: PlatformColor) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        para.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: font(fontSize), .foregroundColor: color, .paragraphStyle: para,
        ])
    }

    static func measure(text: String, fontSize: CGFloat, lineSpacing: CGFloat, width: CGFloat) -> CGSize {
        let fs = CTFramesetterCreateWithAttributedString(attributed(text, fontSize: fontSize, lineSpacing: lineSpacing, color: PlatformColor.white))
        let s = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(location: 0, length: 0), nil,
                                                             CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        return CGSize(width: width, height: ceil(s.height) + 4)
    }

    func configure(text: String, fontSize: CGFloat, lineSpacing: CGFloat) {
        let changed = text != self.text || fontSize != self.fontSize || lineSpacing != self.lineSpacing
        self.text = text; self.fontSize = fontSize; self.lineSpacing = lineSpacing
        if changed { adoptTimings(rebuildIfSame: false) }
        if changed || abs(builtWidth - bounds.width) > 0.5 { rebuild() }
    }

    /// Takes the player's word timings, but only if they belong to the text this view shows.
    /// (When the reading moves on, the next passage's timings can arrive a moment before this view
    /// is swapped out; using them here would point at words that aren't in this text.)
    private func adoptTimings(rebuildIfSame: Bool = true) {
        let (t, owner) = MainActor.assumeIsolated { (KaraokeSource.player().timings, KaraokeSource.player().timedText) }
        let usable = owner == text ? t : []
        guard usable != timings else { return }
        timings = usable
        if rebuildIfSame { rebuildWords() }
    }

    private func relayout() { if abs(builtWidth - bounds.width) > 0.5 { rebuild() } }
    private func attached() { if window != nil { rebuild() } }

    #if os(macOS)
    override func layout() { super.layout(); relayout() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attached() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); rebuild() }
    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    #else
    override func layoutSubviews() { super.layoutSubviews(); relayout() }
    override func didMoveToWindow() { super.didMoveToWindow(); attached() }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) { super.traitCollectionDidChange(previous); rebuild() }
    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }
    #endif

    /// Renders the text once into an image; letters are windows onto that image.
    private func rebuild() {
        guard !text.isEmpty, bounds.width > 10, window != nil else { return }
        builtWidth = bounds.width
        let scale = screenScale
        let size = Self.measure(text: text, fontSize: fontSize, lineSpacing: lineSpacing, width: bounds.width)
        let ink = isDark ? PlatformColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 1) : PlatformColor(white: 0.08, alpha: 1)
        let attr = Self.attributed(text, fontSize: fontSize, lineSpacing: lineSpacing, color: ink)
        let fs = CTFramesetterCreateWithAttributedString(attr)
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), CGPath(rect: CGRect(origin: .zero, size: size), transform: nil), nil)

        let pw = Int(ceil(size.width * scale)), ph = Int(ceil(size.height * scale))
        guard pw > 0, ph > 0, let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        CTFrameDraw(frame, ctx)
        guard let image = ctx.makeImage() else { return }

        // Rectangle of every character, from Core Text.
        let chars = Array(text)
        var utf16: [Int] = []; var o = 0
        for ch in chars { utf16.append(o); o += ch.utf16.count }
        utf16.append(o)
        let ctLines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: ctLines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var rects = [CGRect?](repeating: nil, count: chars.count)
        for (li, ctLine) in ctLines.enumerated() {
            let r = CTLineGetStringRange(ctLine)
            var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
            _ = CTLineGetTypographicBounds(ctLine, &asc, &desc, &lead)
            let top = size.height - origins[li].y - asc
            for ci in 0..<chars.count {
                let off = utf16[ci]
                guard off >= r.location, off < r.location + r.length else { continue }
                let x0 = origins[li].x + CTLineGetOffsetForStringIndex(ctLine, off, nil)
                let x1 = origins[li].x + CTLineGetOffsetForStringIndex(ctLine, utf16[ci + 1], nil)
                rects[ci] = CGRect(x: x0, y: top - 3, width: max(x1 - x0, 0.5), height: asc + desc + 6)
            }
        }

        CATransaction.begin(); CATransaction.setDisableActions(true)
        dim.frame = CGRect(origin: .zero, size: size)
        dim.contents = image
        dim.contentsScale = scale
        glowHost.frame = dim.frame
        litHost.frame = dim.frame
        CATransaction.commit()

        self.image = image
        self.rects = rects
        self.layoutSize = size
        self.scale = scale
        rebuildWords()
    }

    private func clearWords() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glowHost.sublayers?.forEach { $0.removeFromSuperlayer() }
        litHost.sublayers?.forEach { $0.removeFromSuperlayer() }
        letters = []; words = []
        CATransaction.commit()
    }

    /// One lit copy per letter (masked by a moving soft edge) and one glow layer per word.
    private func rebuildWords() {
        clearWords()
        guard let image, layoutSize.width > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Without timings yet (audio still loading), show the passage plainly.
        dim.opacity = timings.isEmpty ? 1 : 0.42
        let size = layoutSize
        func contentsRect(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height)
        }
        // A warm gold glow on the word being spoken.
        let glowColor = (isDark ? PlatformColor(red: 1.0, green: 0.85, blue: 0.55, alpha: 1) : PlatformColor(red: 0.55, green: 0.40, blue: 0.15, alpha: 1)).cgColor
        for w in timings {
            // Never trust a range blindly: skip anything outside this text.
            guard w.lower >= 0, w.lower < w.upper, w.lower < rects.count else { continue }
            let idx = Array(w.lower..<min(w.upper, rects.count))
            let wordRects = idx.compactMap { rects[$0] }
            guard let first = wordRects.first else { continue }
            let wr = wordRects.dropFirst().reduce(first) { $0.union($1) }
            let width = max(wr.width, 1)
            let dur = max(w.end - w.start, 0.05)
            let sweepStart = w.start - 0.1 * dur, sweepDur = 1.6 * dur

            let g = CALayer()
            g.contents = image; g.contentsScale = scale
            g.contentsRect = contentsRect(wr)
            g.frame = wr
            g.opacity = 0
            g.shadowColor = glowColor
            g.shadowOffset = .zero
            g.shadowRadius = 6 * fontSize / 30 + 2
            g.shadowOpacity = 1
            g.actions = ["opacity": NSNull()]
            glowHost.addSublayer(g)
            words.append(Word(layer: g, start: w.start, decay: max(1.2 * dur, 0.9)))

            // Soft-edged lines can split a word across two lines; each letter keeps its own mask.
            for k in idx {
                guard let r = rects[k] else { continue }
                let l = CALayer()
                l.contents = image; l.contentsScale = scale
                l.contentsRect = contentsRect(r)
                l.frame = r
                l.actions = ["transform": NSNull(), "position": NSNull()]
                let m = CAGradientLayer()
                m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
                m.colors = [PlatformColor.black.cgColor, PlatformColor.black.cgColor, PlatformColor.clear.cgColor, PlatformColor.clear.cgColor]
                let span = 4 * width
                m.locations = [0, NSNumber(value: Double((2 * width - 0.05 * width) / span)),
                               NSNumber(value: Double((2 * width + 0.05 * width) / span)), 1]
                m.bounds = CGRect(x: 0, y: 0, width: span, height: r.height)
                m.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                m.actions = ["position": NSNull()]
                l.mask = m
                litHost.addSublayer(l)
                let xIn = r.minX - wr.minX
                let centre = (xIn + r.width / 2) / width
                let hit = sweepStart + sweepDur * Double((centre + 0.15) / 1.6)
                letters.append(Letter(layer: l, mask: m, xInWord: xIn, wordWidth: width,
                                      sweepStart: sweepStart, sweepDur: sweepDur, hit: hit))
            }
        }
        CATransaction.commit()
        resync()
    }

    // MARK: Timeline

    private func ease(_ x: Double) -> Double { let t = max(0, min(1, x)); return t * t * (3 - 2 * t) }
    private func edge(_ L: Letter, at t: Double) -> CGFloat {
        let p = CGFloat(max(0, min(1, (t - L.sweepStart) / max(L.sweepDur, 0.01))))
        return L.wordWidth * (-0.15 + 1.6 * p)
    }
    private var crest: CGFloat { fontSize * 0.06 }
    private var settle: CGFloat { 0 }

    private func lift(_ L: Letter, at t: Double) -> CGFloat {
        guard t >= L.hit else { return 0 }
        let x = (t - L.hit) / 0.7
        if x >= 1 { return -settle }
        let up = x < 0.35 ? ease(x / 0.35) : 1 - ease((x - 0.35) / 0.65)
        return -crest * CGFloat(up)
    }

    private func glow(_ W: Word, at t: Double) -> Float {
        if t < W.start { return 0 }
        return Float((isDark ? 0.45 : 0.18) * (1 - ease((t - W.start) / W.decay)))
    }

    /// Re-anchors every Core Animation timeline to the voice's current position.
    func resync() {
        guard window != nil, !letters.isEmpty else { return }
        let (clockNow, playing, rate) = MainActor.assumeIsolated { KaraokeSource.player().clock() }
        let now = clockNow + lead
        let mediaNow = CACurrentMediaTime()
        func media(_ t: Double) -> CFTimeInterval { mediaNow + (t - now) / rate }
        let peak: Float = isDark ? 0.45 : 0.18

        CATransaction.begin(); CATransaction.setDisableActions(true)
        for L in letters {
            L.layer.removeAllAnimations(); L.mask.removeAllAnimations()
            L.mask.position = CGPoint(x: edge(L, at: now) - L.xInWord, y: L.layer.bounds.midY)
            L.layer.transform = CATransform3DMakeTranslation(0, lift(L, at: now), 0)
            guard playing else { continue }
            if now < L.sweepStart + L.sweepDur {
                let a = CABasicAnimation(keyPath: "position.x")
                a.fromValue = -0.15 * L.wordWidth - L.xInWord
                a.toValue = 1.45 * L.wordWidth - L.xInWord
                a.beginTime = media(L.sweepStart); a.duration = L.sweepDur / rate
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                a.fillMode = .both; a.isRemovedOnCompletion = false
                L.mask.add(a, forKey: "sweep")
            }
            if now < L.hit + 0.7 {
                let up = CAKeyframeAnimation(keyPath: "transform.translation.y")
                up.values = [0, -crest, -settle]
                up.keyTimes = [0, 0.35, 1]
                up.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
                up.beginTime = media(L.hit); up.duration = 0.7 / rate
                up.fillMode = .both; up.isRemovedOnCompletion = false
                L.layer.add(up, forKey: "lift")
            }
        }
        for W in words {
            W.layer.removeAllAnimations()
            W.layer.opacity = glow(W, at: now)
            guard playing, now < W.start + W.decay else { continue }
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = [0, peak, 0]
            a.keyTimes = [0, NSNumber(value: min(0.08, W.decay * 0.1) / (W.decay + 0.08)), 1]
            a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            a.beginTime = media(W.start - 0.08); a.duration = (W.decay + 0.08) / rate
            a.fillMode = .both; a.isRemovedOnCompletion = false
            W.layer.add(a, forKey: "glow")
        }
        CATransaction.commit()
    }
}
