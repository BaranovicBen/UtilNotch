import SwiftUI
import AppKit

// MARK: - Editor Controller

/// Bridges the format toolbar to the live `NSTextView`. Wraps the current
/// selection (or inserts at the caret) with markdown tokens.
@MainActor
final class MarkdownEditorController {
    weak var textView: NSTextView?

    /// Wrap the selection with `prefix`/`suffix`. Empty selection → insert both,
    /// caret between them.
    func wrap(prefix: String, suffix: String) {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        let ns = tv.string as NSString
        let selected = ns.substring(with: sel)
        let replacement = prefix + selected + suffix
        guard tv.shouldChangeText(in: sel, replacementString: replacement) else { return }
        tv.textStorage?.replaceCharacters(in: sel, with: replacement)
        tv.didChangeText()
        let pfxLen = (prefix as NSString).length
        let innerLen = (selected as NSString).length
        tv.setSelectedRange(NSRange(location: sel.location + pfxLen, length: innerLen))
        tv.window?.makeFirstResponder(tv)
    }

    /// Prepend `token` to the start of every line the selection touches (bullet, heading).
    func linePrefix(_ token: String) {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        let ns = tv.string as NSString
        let lineRange = ns.lineRange(for: sel)
        let block = ns.substring(with: lineRange)
        let hadTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if hadTrailingNewline { lines.removeLast() }
        let transformed = lines.map { $0.isEmpty ? $0 : token + $0 }.joined(separator: "\n")
            + (hadTrailingNewline ? "\n" : "")
        guard tv.shouldChangeText(in: lineRange, replacementString: transformed) else { return }
        tv.textStorage?.replaceCharacters(in: lineRange, with: transformed)
        tv.didChangeText()
        tv.window?.makeFirstResponder(tv)
    }
}

// MARK: - NSTextView Bridge

/// Plain-text markdown editor backed by `NSTextView` so the toolbar can act on
/// the real selection (SwiftUI `TextEditor` exposes none on macOS 14).
struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    let controller: MarkdownEditorController

    func makeNSView(context: Context) -> NSScrollView {
        let tv = NSTextView()
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.font = .systemFont(ofSize: 13)
        tv.textColor = NSColor.white.withAlphaComponent(0.85)
        tv.insertionPointColor = NSColor.white.withAlphaComponent(0.85)
        tv.backgroundColor = .clear
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.string = text
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        controller.textView = tv

        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text {
            tv.string = text
        }
        controller.textView = tv
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            text.wrappedValue = tv.string
        }
    }
}

// MARK: - Markdown Renderer

/// Lightweight markdown → AttributedString renderer for the note card preview.
/// Handles bold `**`, italic `*`/`_`, strikethrough `~~`, inline code `` ` ``,
/// underline `<u></u>`, bullet lines `- `/`* `, and heading lines `# `.
enum NoteMarkdown {
    static func attributed(from body: String) -> AttributedString {
        var out = AttributedString()
        let lines = body.components(separatedBy: "\n")
        for (index, rawLine) in lines.enumerated() {
            if rawLine.hasPrefix("# ") {
                var seg = inline(String(rawLine.dropFirst(2)))
                seg.inlinePresentationIntent = .stronglyEmphasized
                out += seg
            } else if rawLine.hasPrefix("- ") || rawLine.hasPrefix("* ") {
                out += AttributedString("•  ")
                out += inline(String(rawLine.dropFirst(2)))
            } else {
                out += inline(rawLine)
            }
            if index < lines.count - 1 { out += AttributedString("\n") }
        }
        return out
    }

    /// Inline token state machine for a single line.
    private static func inline(_ source: String) -> AttributedString {
        let chars = Array(source)
        var result = AttributedString()
        var i = 0
        var bold = false, italic = false, strike = false, code = false, underline = false
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            var piece = AttributedString(buffer)
            var intent: InlinePresentationIntent = []
            if bold { intent.insert(.stronglyEmphasized) }
            if italic { intent.insert(.emphasized) }
            if strike { intent.insert(.strikethrough) }
            if code { intent.insert(.code) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if underline { piece.underlineStyle = Text.LineStyle.single }
            result += piece
            buffer = ""
        }

        func matches(_ token: [Character]) -> Bool {
            guard i + token.count <= chars.count else { return false }
            return Array(chars[i..<i + token.count]) == token
        }

        while i < chars.count {
            if matches(Array("<u>"))  { flush(); underline = true;  i += 3; continue }
            if matches(Array("</u>")) { flush(); underline = false; i += 4; continue }
            if matches(Array("**"))   { flush(); bold.toggle();     i += 2; continue }
            if matches(Array("~~"))   { flush(); strike.toggle();   i += 2; continue }
            let c = chars[i]
            if c == "`"              { flush(); code.toggle();      i += 1; continue }
            if c == "*" || c == "_"  { flush(); italic.toggle();    i += 1; continue }
            buffer.append(c)
            i += 1
        }
        flush()
        return result
    }
}
