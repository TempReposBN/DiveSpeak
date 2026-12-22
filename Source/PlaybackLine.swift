import AppKit
import CoreText
import SwiftUI

/// A single line of spoken text. Offsets refer to the original UTF-16 string.
struct PlaybackLine: NSViewRepresentable {
    let text: String
    let highlight: NSRange?

    func makeNSView(context: Context) -> LineView { LineView() }

    func updateNSView(_ view: LineView, context: Context) {
        view.update(text, highlight)
    }

    final class LineView: NSView {
        private let font = NSFont.systemFont(ofSize: 16)
        private let inset: CGFloat = 3
        private var source = ""
        private var content: NSString = ""
        private var page = NSRange(location: 0, length: 0)
        private var line: CTLine?
        private var word: ClosedRange<CGFloat>?
        private var scroll: CGFloat = 0
        private var lastRange: NSRange?

        func update(_ text: String, _ range: NSRange?) {
            if source != text || content.length != text.utf16.count {
                source = text
                content = text as NSString
                line = nil
                scroll = 0
            } else if line != nil && range == lastRange {
                return
            }
            lastRange = range
            word = nil
            needsDisplay = true
            guard !text.isEmpty else { return }
            guard let range, range.location >= 0, range.length > 0,
                  range.location < content.length, range.length <= content.length - range.location else {
                if line == nil { layoutPage(around: 0) }
                return
            }

            let span = content.rangeOfComposedCharacterSequences(for: range)
            // Keep context on either side. Even book-length replies only need a
            // small run of glyphs shaped at a time, reused across many words.
            if line == nil || span.location < page.location ||
                (NSMaxRange(page) < content.length && NSMaxRange(span) > NSMaxRange(page) - 64) {
                layoutPage(around: span.location)
            }
            guard let line else { return }
            let start = CTLineGetOffsetForStringIndex(line, span.location - page.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, min(NSMaxRange(span) - page.location, page.length), nil)
            word = min(start, end)...max(start, end)
        }

        private func layoutPage(around index: Int) {
            // Preserve the viewport when changing pages within their overlap.
            let oldX: CGFloat? = line.flatMap { previous in
                NSLocationInRange(index, page)
                    ? CTLineGetOffsetForStringIndex(previous, index - page.location, nil) - scroll : nil
            }
            let start = max(0, index - 96)
            page = content.rangeOfComposedCharacterSequences(for:
                NSRange(location: start, length: min(768, content.length - start)))
            // Keep one space per line break, including both halves of CRLF.
            let single = content.substring(with: page)
                .replacingOccurrences(of: #"[\r\n\t\v\f\u0085\u2028\u2029]"#, with: " ", options: .regularExpression)
            let attributed = NSAttributedString(string: single, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ])
            let next = CTLineCreateWithAttributedString(attributed)
            line = next
            scroll = oldX.map { max(0, CTLineGetOffsetForStringIndex(next, index - page.location, nil) - $0) } ?? 0
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let line, let context = NSGraphicsContext.current?.cgContext,
                  bounds.width > 2 * inset else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: bounds)
            let width = bounds.width - 2 * inset
            let scale = window?.backingScaleFactor ?? 2
            func aligned(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
            if let word {
                // Move only when the current word leaves the viewport. Leave
                // a little preceding text and room for the next few words.
                if word.lowerBound < scroll || word.upperBound > scroll + width {
                    let room = max(0, width - (word.upperBound - word.lowerBound))
                    let rightEdge = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                    scroll = max(0, min(rightEdge - width, word.lowerBound - min(width * 0.22, room)))
                }
                let height = min(bounds.height, 22)
                let pill = NSRect(x: inset + word.lowerBound - aligned(scroll) - 2.5,
                                  y: aligned(bounds.midY - height / 2),
                                  width: word.upperBound - word.lowerBound + 5, height: height)
                let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                NSColor.systemBlue.withAlphaComponent(dark ? 0.36 : 0.18).setFill()
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            }
            NSColor.labelColor.setFill()
            context.textMatrix = .identity
            context.textPosition = NSPoint(x: inset - aligned(scroll),
                                           y: aligned(bounds.midY - (font.ascender + font.descender) / 2))
            CTLineDraw(line, context)
        }
    }
}
