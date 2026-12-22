import Foundation

/// One detector per conversation. Poll with monotonic time and only a real
/// message ID (never the ID of the view that displays all responses).
struct ReplyDetector {
    private struct Item {
        let id: String?
        let key: [Unicode.Scalar]

        init(_ text: String, id: String?) {
            self.id = id?.isEmpty == false ? id : nil
            let letters = CharacterSet.alphanumerics
            key = text.lowercased().unicodeScalars.filter { letters.contains($0) }
        }

        /// Allow a few OCR substitutions, or one small insertion/deletion.
        /// Keep very short answers distinct.
        func similar(to other: Item) -> Bool {
            if key == other.key { return true }
            let a = key, b = other.key
            let n = min(a.count, b.count)
            let limit = min(4, max(1, n / 30))
            guard n >= 6, abs(a.count - b.count) <= limit else { return false }
            if a.count == b.count {
                var changes = 0
                for (x, y) in zip(a, b) where x != y {
                    changes += 1
                    if changes > limit { return false }
                }
                return true
            }
            let head = zip(a, b).prefix { $0 == $1 }.count
            let tail = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
            return head + tail >= max(a.count, b.count) - limit
        }

        func matches(_ other: Item) -> Bool {
            if let id, let otherID = other.id { return id == otherID }
            if similar(to: other) { return true }
            // Same text extended after a pause, or clipped by scrolling.
            let (short, long) = key.count < other.key.count ? (key, other.key) : (other.key, key)
            guard short.count >= 3 else { return false }
            return long.starts(with: short) || long.reversed().starts(with: short.reversed())
        }
    }

    private var started = false
    private var recent: [Item] = []
    private var pending: Item?
    private var since: TimeInterval = 0
    private var last: TimeInterval = 0
    private var samples = 0

    mutating func reset() { self = ReplyDetector() }

    /// The first sample establishes a silent baseline. Pass nil initially only
    /// for a known empty conversation. A later gap cancels the stability timer.
    mutating func observe(_ text: String?, id: String? = nil, at time: TimeInterval) -> String? {
        let reply = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let item = Item(reply, id: id)
        if !started {
            started = true
            if !item.key.isEmpty { recent.append(item) }
            return nil
        }
        guard !item.key.isEmpty, !recent.contains(where: { $0.matches(item) }) else {
            pending = nil
            return nil
        }

        defer { last = time }
        if let previous = pending, time >= last, time - last <= 5,
           previous.id == item.id, previous.key.count == item.key.count,
           previous.similar(to: item) {
            samples += 1
            pending = item
            // Ignore a stray OCR substitution, but confirm the final reading.
            guard previous.key == item.key else { return nil }
        } else {
            pending = item
            since = time
            samples = 1
            return nil
        }

        let complete = !reply.hasSuffix("...") && reply.last.map { ".!?。！？".contains($0) } == true
        let deadline = since + (complete ? 1.8 : 2.8)
        guard samples >= 3, time >= deadline else { return nil }
        pending = nil
        recent.append(item)
        if recent.count > 8 { recent.removeFirst() }
        return reply
    }
}
