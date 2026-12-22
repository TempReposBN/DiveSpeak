import Foundation

// swiftc ReplyDetector.swift DetectorTests.swift -o detector-tests
@main
enum DetectorTests {
    static func main() {
        var detector = ReplyDetector()
        var count = 0, expected = 0, extras = 0
        var delays: [TimeInterval] = []
        let step = 0.4

        // Repeat a frame at 400 ms intervals. Only marked spans should speak.
        func poll(_ text: String?, id: String? = nil, times: Int = 1,
                  speak: Bool = false, priorFrames: Int = 0) {
            if speak { expected += 1 }
            var delivered = false
            for index in 0..<times {
                defer { count += 1 }
                guard let reply = detector.observe(text, id: id, at: Double(count) * step) else { continue }
                if speak && !delivered && reply == text {
                    delays.append(Double(index + priorFrames) * step)
                    delivered = true
                } else {
                    print("Unexpected delivery at poll \(count): \(reply)")
                    extras += 1
                }
            }
            if speak && !delivered { print("Missed reply at poll \(count)") }
        }

        // Attaching to a populated chat must not read its history.
        let old = "I saved your notes in the project folder."
        poll(old, times: 10)
        poll(nil, times: 2)
        poll("I saved your notes\nin the project folder.", times: 10)
        poll("I saved your notes in the project foIder.", times: 10)
        poll("I saved your notes in the project folder. Open it in Finder.", times: 10)

        // Pause between sentences, then a longer pause after the final sentence.
        poll("The")
        poll("The report is")
        poll("The report is ready.", times: 5)
        poll("The report is ready. I checked", times: 3)
        let report = "The report is ready. I checked the totals twice."
        poll(report, times: 12, speak: true)
        poll(nil)
        poll("The report is ready.\nI checked the totals twice!", times: 10)
        poll("The report is ready. I checked the totaIs twice.", times: 10)
        poll("The report is ready. I checked the totals twice. The data matches.", times: 12)
        poll("I checked the totals twice.", times: 10)
        poll(old, times: 10)

        // A missing observation breaks the timer, not the duplicate history.
        poll("Three files changed", times: 5)
        poll(nil)
        poll("Three files changed", times: 12, speak: true)
        poll("Three files changed", times: 10)
        poll("已完成，文件已保存。", times: 12, speak: true)

        // A new conversation that starts empty should read its first response.
        detector.reset()
        poll(nil)
        poll("…", times: 10)
        poll("The meeting starts at noon.", times: 12, speak: true)
        poll("The meeting starls at noon.", times: 8)
        poll("The meeting starts at noon.", times: 8)
        poll("The train is delayed.", times: 3)
        poll("The train is deIayed.")
        poll("The train is delayed.", times: 10, speak: true, priorFrames: 4)
        poll("The train is delayyed.", times: 10)
        poll("42", times: 12, speak: true)
        poll("43", times: 12, speak: true)

        // IDs distinguish genuinely separate short answers. Revisiting a prior
        // message, including a completely rewritten version, must remain silent.
        detector.reset()
        poll("Last week's reply.", id: "m1", times: 10)
        poll("Edited after selection.", id: "m1", times: 12)
        poll("Yes.", id: "m2", times: 10, speak: true)
        poll("Yes.", id: "m3", times: 10, speak: true)
        poll("More information has arrived.", id: "m2", times: 12)
        poll("Yes.", id: "m3", times: 10)
        poll("I'll start with the numbers.", id: "m4", times: 3)
        detector.reset()
        poll("I'll start with the numbers.", id: "m4", times: 12)

        let average = delays.reduce(0, +) / Double(max(1, delays.count))
        print("\(count) synthetic polls, \(delays.count)/\(expected) expected deliveries, \(extras) unexpected")
        print(String(format: "Candidate stability to delivery (s): min %.1f, mean %.2f, max %.1f",
                     delays.min() ?? 0, average, delays.max() ?? 0))
        precondition(extras == 0 && delays.count == expected)
        precondition(delays.allSatisfy { (1.8...3.2).contains($0) })

        // Report ambiguous cases separately. Text alone cannot tell a long
        // generation pause from completion, or an OCR typo from a real edit.
        detector.reset()
        poll(nil)
        func deliveries(_ text: String, id: String? = nil) -> Int {
            (0..<10).compactMap { _ in
                defer { count += 1 }
                return detector.observe(text, id: id, at: Double(count) * step)
            }.count
        }
        let early = deliveries("First, save the file.")
        let replayed = deliveries("First, save the file. Then open Settings.")
        precondition(early + replayed <= 1)
        print("Four-second pause: \(early) partial deliveries, \(replayed) follow-ups")
        detector.reset()
        poll("Look for the blue car.")
        let withoutID = deliveries("Look for the blue cat.")
        detector.reset()
        poll("Look for the blue car.", id: "a")
        let withID = deliveries("Look for the blue cat.", id: "b")
        precondition(withID == 1)
        print("One-letter new answer: \(withoutID) delivered without IDs, \(withID) with distinct IDs")
    }
}
