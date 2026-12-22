import Foundation
import Combine

/// Drive the same queue used by the picker without capturing a window or sound.
private final class TestSpeaker: ReaderOutput {
    @Published var speaking = false
    var playbackChanges: Published<Bool>.Publisher { $speaking }
    var problem: String?
    var heard = [String]()
    func speak(_ text: String, voiceID: String, speed: Double) -> Bool {
        precondition(!speaking && voiceID == Kokoro.voiceID)
        heard.append(text)
        speaking = true
        return true
    }
    func stop() { speaking = false }
    func finish() {
        speaking = false
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.04))
    }
}

@main
enum QueueTests {
    static func main() {
        let audio = TestSpeaker()
        var notices = 0
        let reader = AutoRead { _ in notices += 1 }
        var time = 0.0
        func show(_ text: String?, frames: Int = 4) {
            for _ in 0..<frames {
                reader.observe(text, at: time)
                time += 1.05
            }
        }
        reader.arm(audio)
        show(nil)
        show("An old reply.")
        precondition(audio.heard.isEmpty)
        show("A new message.")
        show("A second reply.")
        show("你好，今天好吗？")
        precondition(audio.heard == ["A new message."])
        audio.finish()
        precondition(audio.heard.last == "A second reply.")
        audio.finish()
        precondition(audio.heard.last == "你好，今天好吗？")
        audio.finish()
        // Repeat the reply as if transcribed, then simulate a loop of novel responses.
        show("你好，今天好吗？")
        precondition(audio.heard.count == 3 && reader.enabled)
        show("A fourth answer.")
        precondition(!reader.enabled && !audio.speaking && notices == 1)
        reader.arm(audio)
        show("")
        show("The quick brown fox.")
        show("Queued for later.")
        reader.stop()
        show("Another update after stop.")
        audio.finish()
        precondition(!reader.enabled && !audio.speaking && audio.heard.count == 4)
        reader.arm(audio)
        show("")
        show("Before manual playback.")
        show("Waiting to read.")
        reader.manualInput()
        audio.finish()
        precondition(!audio.speaking && audio.heard.count == 5)
        reader.stop()
        print("Baseline, FIFO, duplicate echo, feedback limit, Stop and manual priority passed")
    }
}
