import AVFoundation
import Foundation

let panel = PanelLayout()
precondition(panel.mode == .orb)
var resized = [PanelLayout.Mode]()
panel.resize = { resized.append($0) }
panel.enterReply()
panel.enterReply()
panel.toggle()
panel.toggle()
precondition(resized == [.entry, .settings, .orb] && panel.focusRequest == 2)
// Include a second display to the left and a work area smaller than twice
// the settings panel, where an edge-anchored expansion must be clamped.
for screen in [NSRect(x: -1440, y: 50, width: 1440, height: 900),
               NSRect(x: 0, y: 0, width: 800, height: 600)] {
    for x in [screen.minX, screen.midX, screen.maxX - PanelLayout.orb.width] {
        for y in [screen.minY, screen.midY, screen.maxY - PanelLayout.orb.height] {
            let origin = NSRect(origin: NSPoint(x: x, y: y), size: PanelLayout.orb)
            for mode in [PanelLayout.Mode.entry, .settings, .orb] {
                let frame = PanelLayout.frame(for: mode, anchoredAt: origin, in: screen)
                precondition(screen.contains(frame))
                if mode == .orb { precondition(frame == origin) }
            }
        }
    }
}
print("Orb, repeated quick entry, settings and screen bounds passed")

precondition(!Speech().speak(" \t\n"))
precondition(Speech.utterance("   ") == nil)
precondition(!Speech.voices.contains { $0.name == "Daniel" || $0.identifier.hasSuffix(".Daniel") })
guard let fallback = Speech.english ?? Speech.voices.first else {
    precondition(Speech.utterance("OK") == nil)
    print("No compatible Apple voices found. Skipping voice checks.")
    exit(CommandLine.arguments.count > 1 ? 1 : 0)
}

let greeting = "你好，今天好吗？"
precondition(Speech.kokoroVoice(for: greeting, voiceID: Kokoro.voiceID) == .xiaoxiao)
precondition(Speech.kokoroVoice(for: "Hi, 今天好吗？", voiceID: Kokoro.voiceID) == .xiaoxiao)
precondition(Speech.kokoroVoice(for: "Hi!", voiceID: Kokoro.voiceID) == .heart)
precondition(Speech.kokoroVoice(for: greeting, voiceID: "") == nil)
precondition(Speech.kokoroVoice(for: greeting, voiceID: fallback.identifier) == nil)
precondition(!Speech.needsMandarin("오늘도 好"))
precondition(Speech.needsMandarin(greeting) && Speech.needsMandarin("請試試 DiveSpeak。"))
precondition(!Speech.needsMandarin("Heart stays in English.") && !Speech.needsMandarin("今日は。"))
if let local = Speech.mandarin {
    let mandarin = Speech.utterance(greeting, voiceID: local.identifier, speed: 1.3)
    precondition(mandarin?.speechString == greeting)
    precondition(["zh-CN", "zh-TW"].contains(mandarin?.voice?.language ?? ""))
    precondition(abs((mandarin?.rate ?? 0) - AVSpeechUtteranceDefaultSpeechRate * 1.3) < 0.001)
    print("Mandarin", local.name, "at 1.3×")
}
let sample = "Hi, this is DiveSpeak. You can hear my replies now."
guard let english = Speech.utterance(sample),
      let chinese = Speech.utterance("你好，我可以用中文回答你的问题。") else {
    preconditionFailure("Automatic voice selection failed")
}
precondition(english.voice?.identifier == fallback.identifier)
precondition(Speech.utterance("OK")?.voice?.identifier == fallback.identifier)
precondition(Speech.utterance("Hi", voiceID: "missing")?.voice?.identifier == fallback.identifier)
for excluded in AVSpeechSynthesisVoice.speechVoices() where excluded.name == "Daniel" {
    precondition(Speech.utterance("Hi", voiceID: excluded.identifier)?.voice?.identifier == fallback.identifier)
}
if Speech.voices.contains(where: { $0.language == "zh-CN" }) {
    precondition(chinese.voice?.language.hasPrefix("zh") == true)
} else {
    precondition(chinese.voice?.language.hasPrefix("zh") == true || chinese.voice?.identifier == fallback.identifier)
}
precondition(Speech.utterance(" hello  world \t\n testing ")?.speechString == "hello world testing")
let selected = Speech.voices.first { $0.identifier != fallback.identifier } ?? fallback
let forced = Speech.utterance("Hello", voiceID: selected.identifier, speed: 100)!
precondition(forced.voice?.identifier == selected.identifier)
precondition(abs(forced.rate - AVSpeechUtteranceDefaultSpeechRate * 1.4) < 0.001)
precondition(abs(Speech.utterance("hi", speed: -3)!.rate - AVSpeechUtteranceDefaultSpeechRate * 0.7) < 0.001)
print("Speech input and voice checks passed")
if CommandLine.arguments.count > 1 {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let synth = AVSpeechSynthesizer()
    var file: AVAudioFile?
    var frames = 0
    let phrase = CommandLine.arguments.count > 2 ? chinese : english
    synth.write(phrase) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer else { exit(2) }
        if pcm.frameLength == 0 {
            file = nil
            print("frames", frames)
            exit(frames > 5000 ? 0 : 3)
        }
        do {
            if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings) }
            try file?.write(from: pcm)
            frames += Int(pcm.frameLength)
        } catch { print(error); exit(4) }
    }
    withExtendedLifetime(synth) { RunLoop.current.run(until: Date(timeIntervalSinceNow: 12)) }
    exit(5)
}
