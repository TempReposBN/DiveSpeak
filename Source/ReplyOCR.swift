import Foundation
import Vision

/// For an isolated Skydive overlay only. Run serially off the main thread.
enum ReplyOCR {
    static func read(_ image: CGImage) throws -> String? {
        guard let bubble = crop(image) else { return nil }
        return try recognize(bubble, retryPunctuation: true)
    }

    private static func recognize(_ bubble: CGImage, retryPunctuation: Bool) throws -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "zh-Hans", "zh-Hant"]
        request.automaticallyDetectsLanguage = true
        request.preferBackgroundProcessing = true
        request.minimumTextHeight = 7 / Float(bubble.height)
        try VNImageRequestHandler(cgImage: bubble).perform([request])
        let rows = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        guard let first = rows.first, rows.count <= 16 else { return nil }
        let height = rows.map { $0.boundingBox.height }.sorted()[rows.count / 2]
        var lines: [String] = []
        var previousY: CGFloat?
        for row in rows {
            let box = row.boundingBox
            let indent = abs(box.minX - first.boundingBox.minX) * CGFloat(bubble.width)
            guard indent <= 1.2 * height * CGFloat(bubble.height),
                  (0.5...1.6).contains(box.height / height),
                  let candidate = row.topCandidates(1).first,
                  candidate.confidence >= 0.5 else { return nil }
            if let previousY, !(0.65...2.35).contains((previousY - box.midY) / height) { return nil }
            previousY = box.midY
            let line = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !isControl(line) else { return nil }
            lines.append(line)
        }
        let reply = lines.joined(separator: " ")
        guard !isControl(reply), reply.contains(where: \.isLetter),
              reply.range(of: #"[^\p{Latin}\p{Han}\p{M}\p{N}\p{P}\p{S}\s]"#, options: .regularExpression) == nil,
              reply.range(of: #"(?i)\b(otp|pin|password|passcode|verification code|security code|one.time code|api key|access token)\b|验证码|驗證碼|密[码碼]|\d(?:[ -]?\d){3}"#, options: .regularExpression) == nil
        else { return nil }
        if retryPunctuation, rows.count == 1, reply.last?.isPunctuation == false,
           let enlarged = enlarged(bubble),
           let second = try? recognize(enlarged, retryPunctuation: false),
           second.dropLast() == reply, let mark = second.last, ".?!。！？".contains(mark) {
            return second
        }
        return reply
    }

    private static func isControl(_ line: String) -> Bool {
        let key = line.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["listening", "thinking", "transcribing", "recording", "speaking", "connecting",
                "stop", "stopskydive", "skydive", "send", "askskydive", "message", "composer",
                "typeamessage", "typehere", "typetext", "writeareply", "sendamessage",
                "正在聆听", "正在聆聽", "正在思考", "思考中", "停止", "输入消息", "輸入訊息"].contains(key)
    }

    // Small punctuation can disappear in the downscaled window capture.
    private static func enlarged(_ image: CGImage) -> CGImage? {
        let w = image.width * 2, h = image.height * 2
        guard max(w, h) <= 1024,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    /// Distinguish no visible overlay from a visible but unreadable frame.
    static func isBlank(_ image: CGImage) -> Bool {
        guard let context = thumbnail(image) else { return false }
        return withExtendedLifetime(context) {
            guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
            return stride(from: 3, to: context.height * context.bytesPerRow, by: 4)
                .allSatisfy { bytes[$0] == 0 }
        }
    }

    private static func thumbnail(_ image: CGImage) -> CGContext? {
        let w = max(1, image.width / 6), h = max(1, image.height / 6)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context
    }

    // Find a single contiguous bubble at thumbnail resolution. Leave margin for
    // punctuation and antialiased edges. On opaque canvases use the top-left
    // background color in place of transparency.
    private static func crop(_ image: CGImage) -> CGImage? {
        guard let context = thumbnail(image),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        defer { withExtendedLifetime(context) {} }
        let w = context.width, h = context.height
        let opaque = bytes[3] > 245
        func foreground(_ i: Int) -> Bool {
            guard opaque else { return bytes[i + 3] > 24 }
            return abs(Int(bytes[i]) - Int(bytes[0])) + abs(Int(bytes[i + 1]) - Int(bytes[1]))
                + abs(Int(bytes[i + 2]) - Int(bytes[2])) > 45
        }
        var left = w, right = -1, top = h, bottom = -1, pixels = 0
        for y in 0..<h {
            for x in 0..<w where foreground(4 * (y * w + x)) {
                if bottom >= 0 && y > bottom + 1 { return nil }
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = y
                pixels += 1
            }
        }
        guard pixels > 5, pixels * 2 >= (right - left + 1) * (bottom - top + 1) else { return nil }
        let rect = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        let scale = CGAffineTransform(scaleX: CGFloat(image.width) / CGFloat(w),
                                      y: CGFloat(image.height) / CGFloat(h))
        return image.cropping(to: rect.applying(scale).insetBy(dx: -12, dy: -12).integral)
    }
}
