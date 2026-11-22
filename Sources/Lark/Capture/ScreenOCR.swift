import AppKit
import ScreenCaptureKit
import Vision

/// Last resort for apps that don't expose their text: screenshot the window and read it with Apple's OCR.
enum ScreenOCR {

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    static func requestPermission() { _ = CGRequestScreenCaptureAccess() }

    static func paragraphs(forAppPID pid: pid_t) async throws -> [String] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows
            .filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 200 })
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else { return [] }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return try recognize(image)
    }

    private static func recognize(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? [])
            .compactMap { obs -> (text: String, box: CGRect)? in
                guard let t = obs.topCandidates(1).first?.string else { return nil }
                return (t, obs.boundingBox)
            }
            // Vision's origin is bottom-left: sort top to bottom, then left to right.
            .sorted { a, b in
                abs(a.box.midY - b.box.midY) < 0.005 ? a.box.minX < b.box.minX : a.box.midY > b.box.midY
            }

        var paragraphs: [String] = []
        var current = ""
        var lastBox: CGRect?
        for line in lines {
            if let last = lastBox {
                let gap = last.minY - line.box.maxY
                if gap > last.height * 0.9 {
                    paragraphs.append(current); current = ""
                }
            }
            current += current.isEmpty ? line.text : " " + line.text
            lastBox = line.box
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.map { $0.collapsingWhitespace }.filter { !$0.isBlank }
    }
}
