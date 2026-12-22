import Foundation
import Combine

final class PanelLayout: ObservableObject {
    enum Mode { case orb, entry, settings }
    static let orb = NSSize(width: 64, height: 64)
    static let bar = NSSize(width: 368, height: 42)
    // Leave space for a soft, custom shadow on all four sides of the bar.
    static let compact = NSSize(width: bar.width + 16, height: bar.height + 16)
    static let full = NSSize(width: 480, height: 458)
    @Published private(set) var mode: Mode = .orb
    @Published private(set) var focusRequest = 0
    var expanded: Bool { mode == .settings }
    @Published var pinned = UserDefaults.standard.object(forKey: "keepVisible") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pinned, forKey: "keepVisible")
            changeLevel?(pinned)
        }
    }
    var resize: ((Mode) -> Void)?
    var changeLevel: ((Bool) -> Void)?

    func toggle() { show(expanded ? .orb : .settings) }

    func enterReply() {
        show(.entry)
        focusRequest += 1
    }

    func show(_ next: Mode) {
        guard mode != next else { return }
        mode = next
        resize?(next)
    }

    static func frame(for mode: Mode, anchoredAt anchor: NSRect, in bounds: NSRect) -> NSRect {
        let size: NSSize
        switch mode {
        case .orb: size = orb
        case .entry: size = compact
        case .settings: size = full
        }
        let left = anchor.midX > bounds.midX ? anchor.maxX - size.width : anchor.minX
        let bottom = anchor.midY > bounds.midY ? anchor.maxY - size.height : anchor.minY
        return NSRect(x: max(bounds.minX, min(left, bounds.maxX - size.width)),
                      y: max(bounds.minY, min(bottom, bounds.maxY - size.height)),
                      width: size.width, height: size.height)
    }
}
