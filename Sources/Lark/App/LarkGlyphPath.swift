import CoreGraphics

/// Canto's mark as a path, shared by the Mac and iPhone apps: lines of text with one lit pill (the word being spoken).
enum LarkGlyph {

    /// `flap` (-1…1) slides the lit pill along its line, so the icon can come alive while reading.
    static func path(in r: CGRect, flap: CGFloat, quillWeight: CGFloat = 0) -> CGPath {
        let f = max(-1, min(1, flap))
        let s = min(r.width, r.height) / 256
        let ox = r.midX - 128 * s, oy = r.midY - 128 * s
        let path = CGMutablePath()
        // x, y (down), width, height in a 256-unit square
        let bars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(40, 46, 150, 36), (40, 110, 84, 36), (138 + 8 * f, 102, 78, 52), (40, 174, 120, 36)]
        for (x, y, w, h) in bars {
            let rect = CGRect(x: ox + x * s, y: oy + (256 - y - h) * s, width: w * s, height: h * s)
            path.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
        }
        return path
    }
}
