import AppKit
import ApplicationServices

/// Pulls text out of whatever app you were using: the selection first, otherwise the whole window.
@MainActor
enum TextCapture {

    // MARK: Permissions

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: Selection

    /// The selected text in the target app, via Accessibility, falling back to a quiet ⌘C.
    static func selectedText(in app: NSRunningApplication?) async -> String? {
        if let app, let text = axSelectedText(pid: app.processIdentifier), !text.isBlank {
            return text
        }
        return await copySelectionViaPasteboard()
    }

    private static func axSelectedText(pid: pid_t) -> String? {
        let appEl = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focusedEl = focused, CFGetTypeID(focusedEl) == AXUIElementGetTypeID()
        else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focusedEl as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success
        else { return nil }
        return selected as? String
    }

    /// Presses ⌘C, reads the clipboard, then puts the old clipboard back.
    private static func copySelectionViaPasteboard() async -> String? {
        guard hasAccessibility else { return nil }
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item -> [NSPasteboard.PasteboardType: Data] in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        } ?? []
        let before = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true) // 'c'
        let up = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 40_000_000)
            if pb.changeCount != before { break }
        }
        guard pb.changeCount != before else { return nil }
        let text = pb.string(forType: .string)

        pb.clearContents()
        let restored = saved.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (t, v) in dict { item.setData(v, forType: t) }
            return item
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
        return text
    }

    // MARK: Whole window (smart mode)

    struct WindowPage {
        var paragraphs: [String]
        var title: String?
        var nextURL: URL?
    }

    /// The rendered text of the app's front window, its title, and (for web pages) the "next chapter" link.
    static func windowPage(in app: NSRunningApplication) -> WindowPage {
        var links: [(text: String, url: URL)] = []
        let paragraphs = windowParagraphs(in: app, links: &links)
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var title: String?
        var win: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &win) == .success, let w = win {
            title = attr(w as! AXUIElement, kAXTitleAttribute) as? String
        }
        let next = links.first { isNextLabel($0.text) }?.url
        return WindowPage(paragraphs: paragraphs, title: title, nextURL: next)
    }

    static func isNextLabel(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.range(of: #"^(next( chapter| page| episode)?|next ?[›»>]+|[›»]|>>|下一章|下一页|chapter \d+ ?[›»>]+)\s*[›»>]*$"#,
                       options: .regularExpression) != nil
    }

    /// Reads the visible text of the app's front window through Accessibility, as paragraphs.
    static func windowParagraphs(in app: NSRunningApplication) -> [String] {
        var links: [(text: String, url: URL)] = []
        return windowParagraphs(in: app, links: &links)
    }

    static func windowParagraphs(in app: NSRunningApplication, links: inout [(text: String, url: URL)]) -> [String] {
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        // Chromium and Electron apps only build their accessibility tree when asked.
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &win) == .success,
              let winEl = win, CFGetTypeID(winEl) == AXUIElementGetTypeID()
        else { return [] }

        // Prefer the web page itself if this is a browser.
        let root = findFirst(role: "AXWebArea", in: winEl as! AXUIElement, depth: 0) ?? (winEl as! AXUIElement)

        var paragraphs: [String] = []
        var visited = 0
        collect(root, into: &paragraphs, links: &links, visited: &visited, depth: 0)
        return paragraphs
            .map { $0.collapsingWhitespace }
            .filter { !$0.isBlank }
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func findFirst(role: String, in el: AXUIElement, depth: Int) -> AXUIElement? {
        if depth > 12 { return nil }
        if (attr(el, kAXRoleAttribute) as? String) == role { return el }
        for c in children(el) {
            if let found = findFirst(role: role, in: c, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Joins inline text pieces (links, bold, etc.) that share a parent into one paragraph.
    private static func collect(_ el: AXUIElement, into out: inout [String], links: inout [(text: String, url: URL)],
                                visited: inout Int, depth: Int) {
        visited += 1
        if visited > 8000 || depth > 60 { return }
        let role = attr(el, kAXRoleAttribute) as? String ?? ""
        let skipRoles: Set<String> = ["AXMenuBar", "AXMenu", "AXToolbar", "AXButton", "AXPopUpButton",
                                       "AXTextField", "AXComboBox", "AXScrollBar", "AXImage", "AXTabGroup"]
        if skipRoles.contains(role) {
            // Buttons can be links in disguise ("Next ›"); remember where they go.
            if role == "AXButton" { noteLink(el, into: &links) }
            return
        }
        if role == "AXLink" { noteLink(el, into: &links) }

        if role == "AXStaticText" || role == "AXTextArea" {
            if let v = attr(el, kAXValueAttribute) as? String, !v.isBlank { out.append(v) }
            return
        }

        var buffer = ""
        for c in children(el) {
            let cRole = attr(c, kAXRoleAttribute) as? String ?? ""
            if cRole == "AXStaticText" {
                if let v = attr(c, kAXValueAttribute) as? String { buffer += v }
            } else if cRole == "AXLink", children(c).count <= 2 {
                noteLink(c, into: &links)
                // Inline link inside a sentence: keep its text in the same paragraph.
                var linkText = ""
                for lc in children(c) { if let v = attr(lc, kAXValueAttribute) as? String { linkText += v } }
                buffer += linkText
            } else {
                if !buffer.isBlank { out.append(buffer); buffer = "" }
                collect(c, into: &out, links: &links, visited: &visited, depth: depth + 1)
            }
        }
        if !buffer.isBlank { out.append(buffer) }
    }
}

private func noteLink(_ el: AXUIElement, into links: inout [(text: String, url: URL)]) {
    func a(_ n: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, n as CFString, &v) == .success ? v : nil
    }
    guard let url = (a(kAXURLAttribute) as? URL) ?? (a(kAXURLAttribute) as? NSURL) as URL? else { return }
    var text = (a(kAXTitleAttribute) as? String) ?? (a(kAXDescriptionAttribute) as? String) ?? ""
    if text.isEmpty, let kids = a(kAXChildrenAttribute) as? [AXUIElement] {
        for k in kids {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(k, kAXValueAttribute as CFString, &v) == .success, let s = v as? String { text += s }
        }
    }
    links.append((text, url))
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var collapsingWhitespace: String {
        replacingOccurrences(of: "[ \\t\\u{00A0}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
