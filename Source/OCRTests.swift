import AppKit

// Synthetic in-memory images only. No capture, file output or recognized text logs.
@main
enum OCRTests {
    private static func canvas(_ rows: [String], dark: Bool = false, opaque: Bool = false,
                               duplicate: Bool = false, indent: Bool = false) -> CGImage {
        let w = 2304, h = 1490
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        if opaque {
            NSColor.gray.setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
        }
        func draw(x: CGFloat, y: CGFloat) {
            (dark ? NSColor.black : NSColor.white).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 254, height: 174),
                         xRadius: 22, yRadius: 22).fill()
            for (i, line) in rows.enumerated() {
                let offset: CGFloat = indent && i > 0 ? 85 : 0
                (line as NSString).draw(at: NSPoint(x: x + 18 + offset, y: y + 128 - CGFloat(29 * i)),
                                        withAttributes: [.font: NSFont.systemFont(ofSize: 18),
                                                         .foregroundColor: dark ? NSColor.white : NSColor.black])
            }
        }
        if !rows.isEmpty { draw(x: dark ? 95 : 1830, y: dark ? 1100 : 535) }
        if duplicate { draw(x: 160, y: 230) }
        return context.makeImage()!
    }

    static func main() {
        do { try runTests() } catch {
            print("Vision unavailable, error code", (error as NSError).code)
            exit(2)
        }
    }

    private static func runTests() throws {
        let english = ["The train leaves", "at noon. Should we", "meet outside the", "station instead?"]
        let chinese = ["今天下午天气很好，", "我们可以去公园散步。", "你觉得怎么样？"]
        var failures = 0
        func check(_ name: String, _ picture: CGImage, expected: String? = nil, count: Int = 1) throws {
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = clock()
            var passed = 0
            for _ in 0..<count {
                let result = try autoreleasepool { try ReplyOCR.read(picture) }
                func normalized(_ text: String?) -> String? {
                    text?.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }
                }
                if normalized(result) == normalized(expected) { passed += 1 }
            }
            let cpuMs = Double(clock() - cpu) * 1000 / Double(CLOCKS_PER_SEC) / Double(count)
            let wallMs = (ProcessInfo.processInfo.systemUptime - start) * 1000 / Double(count)
            print(name, "\(passed)/\(count)", String(format: "wall %.1f ms, CPU %.1f ms", wallMs, cpuMs))
            failures += count - passed
        }
        let light = canvas(english)
        precondition(ReplyOCR.isBlank(canvas([])))
        precondition(!ReplyOCR.isBlank(light))
        precondition(!ReplyOCR.isBlank(canvas(["…"])))
        precondition(!ReplyOCR.isBlank(canvas([], opaque: true)))
        try check("English cold", light, expected: english.joined())
        try check("English warm", light, expected: english.joined(), count: 8)
        try check("Chinese dark", canvas(chinese, dark: true), expected: chinese.joined())
        try check("Opaque", canvas(english, opaque: true), expected: english.joined())
        let question = "Ready to go?"
        try check("Short", canvas([question]), expected: question)
        try check("Empty", canvas([]))
        try check("Dots", canvas(["•••"]))
        try check("Multiple", canvas(english, duplicate: true))
        try check("Unaligned", canvas(["First block", "Second block"], indent: true))
        try check("Listening", canvas(["Listening…"]))
        try check("Thinking", canvas(["Thinking…"]))
        try check("Stop", canvas(["Stop Skydive"]))
        try check("Composer", canvas(["Type a message…"]))
        try check("Sensitive", canvas(["The code is 123456."]))
        try check("Sensitive words", canvas(["Your verification", "code is below."]))
        try check("Sensitive Chinese", canvas(["您的验证码已发送。"], dark: true))
        if failures != 0 { exit(1) }
    }
}
