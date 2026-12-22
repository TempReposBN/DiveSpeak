import AppKit
import SwiftUI

/// Plain text, including pasted newlines. Keep Return compatible with the
/// Skydive instructions and let input methods finish composition first.
struct ReplyEditor: NSViewRepresentable {
    @Binding var text: String
    var submit: () -> Void
    var stop: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ReplyEditor
        init(_ editor: ReplyEditor) { parent = editor }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if view.hasMarkedText() { return false }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.stop()
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if !modifiers.intersection([.shift, .option]).isEmpty { return false }
            parent.submit()
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        let view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 16)
        view.textColor = .labelColor
        view.insertionPointColor = .systemPurple
        view.textContainerInset = NSSize(width: 13, height: 11)
        view.textContainer?.lineFragmentPadding = 0
        view.setAccessibilityLabel("Spoken reply")
        view.setAccessibilityHelp("Return to speak. Shift-Return for a new line.")
        view.string = text
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            view.scrollRangeToVisible(view.selectedRange())
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        if text.isEmpty { view.undoManager?.removeAllActions(withTarget: view) }
        view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }
}
