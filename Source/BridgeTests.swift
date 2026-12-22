import AVFoundation
import Foundation

// Run with ./build.sh --test-bridge. Use the real app pipe and Mac audio engine,
// but no model, network, user text, or audible samples.
let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("stub.py")
try #"""
import base64, json, sys, time
def send(**reply):
    print(json.dumps(reply), flush=True)
send(event="ready", mandarin=True)
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["op"] == "stop":
        continue
    if cmd["op"] == "speak":
        name, count = cmd["text"], 0
        if name in ("你好，今天好吗？", "Back to English.", "停止。"):
            expected = "af_heart" if name == "Back to English." else "zf_xiaoxiao"
            assert cmd["voice"] == expected and cmd["speed"] == 1.3
    if name == "第二句。" and count == 1:
        send(event="error", id=cmd["id"], message="After first chunk")
        continue
    if name == "quit":
        sys.exit(1)
    if name == "reject":
        send(event="error", id=cmd["id"], message="Synthetic error")
        continue
    if name == "late":
        time.sleep(.15)
        send(event="error", id=cmd["id"], message="Stale")
        continue
    if name == "malformed":
        print("{bad data}", flush=True)
        continue
    if count == 3:
        send(event="done", id=cmd["id"])
    else:
        count += 1
        samples = 27000 if name == "large" else 6000
        # Each silent test buffer contains one highlighted word. Bad offsets
        # outside the reply must be ignored without losing playback.
        start = [0, 3, 5][count-1]
        words = [dict(start=-1, end=300, time=0, until=1),
                 dict(start=start, end=start+2, time=0.01, until=0.21)]
        send(event="audio", id=cmd["id"], pcm=base64.b64encode(bytes(2*samples)).decode(),
             progress=count/3, words=words)
"""#.write(to: fixture, atomically: true, encoding: .utf8)

func until(_ message: String, seconds: Double = 5, _ check: () -> Bool) {
    let end = Date(timeIntervalSinceNow: seconds)
    while !check() && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
    precondition(check(), message)
}

let python = URL(fileURLWithPath: CommandLine.arguments[1])
let voice = Kokoro(python: python, script: fixture)
var failures: [String] = []
var completions = 0
voice.onEvent = {
    switch $0 {
    case let .failure(error): failures.append(error)
    case .finished: completions += 1
    default: break
    }
}
let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
precondition(Kokoro.audioBuffer(Data([0]), format: format) == nil)
let buf = Kokoro.audioBuffer(Data([0, 128, 255, 127]), format: format)!
precondition(buf.frameLength == 2 && buf.floatChannelData![0][0] == -1 && buf.floatChannelData![0][1] > 0.99)

// Meter test only. Never schedule the non-silent buffer for playback.
let meter = Kokoro.audioBuffer(Data(count: 2 * 9600), format: format)!
let channel = meter.floatChannelData![0]
for i in 2400..<4800 { channel[i] = i.isMultiple(of: 2) ? 0.0625 : -0.0625 }
for i in 7200..<9600 { channel[i] = 1 }
for t in [-0.1, 0, 0.10, 0.29, 0.40] { precondition(Kokoro.level(in: meter, at: t) == 0) }
precondition(abs(Kokoro.level(in: meter, at: 0.19) - 0.5) < 0.001)
precondition(Kokoro.level(in: meter, at: 0.39) == 1)

// The persistent worker must deliver its short ready message without closing stdout.
voice.prepare()
until("Ready did not arrive on a live pipe", seconds: 2) { voice.ready }
let firstPID = voice.pid!
voice.speak("late", speed: 1)
voice.stop()
voice.speak("normal", speed: 1)
until("Incomplete playback after immediate replacement") { completions == 1 }
precondition(failures.isEmpty && voice.chunks == 3 && voice.played == 3 && voice.pid == firstPID)
voice.speak("large", speed: 1)
until("Missing split pipe frames") { voice.chunks == 2 }
precondition(voice.played == 0)
voice.stop()
voice.speak("reject", speed: 1)
until("Missing error") { failures.count == 1 }
precondition(voice.pid == firstPID && failures.last == "Synthetic error")
voice.speak("normal", speed: 1)
until("No playback after recoverable error") { completions == 2 }
precondition(voice.played == 3 && voice.pid == firstPID)
for fault in ["malformed", "quit"] {
    let pid = voice.pid
    let oldErrors = failures.count
    voice.speak(fault, speed: 1)
    until("Expected worker reset") { failures.count > oldErrors && voice.pid == nil }
    voice.speak("normal", speed: 1)
    let previous = completions
    until("Expected recovery after worker failure") { completions > previous }
    precondition(voice.played == 3 && voice.pid != pid)
}
voice.shutdown()
precondition(voice.pid == nil && !voice.ready && failures.count == 3 && completions == 4)
print("Live pipe, PCM, backpressure, playback, interruption, rejection, crash and restart passed")

let speech = Speech(kokoro: voice)
let zh = "你好，今天好吗？"
let pair = Kokoro.voiceID
precondition(speech.speak("Cancel before ready", voiceID: pair))
speech.stop()
precondition(!speech.speaking && speech.status == "Loading…" && voice.loading)
let startingPID = voice.pid
until("Worker should finish warming after Stop") { speech.status == "Ready" }
precondition(!speech.speaking && voice.chunks == 0 && voice.ready && voice.pid == startingPID)
speech.shutdown()
print("Cold-start cancellation and continued warm-up passed")
var observed = [NSRange]()
let observation = speech.$highlightedWord.compactMap { $0 }.sink { observed.append($0) }
precondition(speech.speak(zh, voiceID: pair, speed: 1.3))
precondition(speech.spokenText == zh && speech.highlightedWord == nil)
until("Chinese cold start") { !speech.speaking }
precondition(observed == [0, 3, 5].map { NSRange(location: $0, length: 2) }, "Unexpected highlights \(observed)")
precondition(speech.spokenText.isEmpty && speech.highlightedWord == nil)
let warmPID = voice.pid
precondition(warmPID != nil && speech.mandarinReady && voice.played == 3)
precondition(speech.details.contains("zf_xiaoxiao") && speech.problem == nil)
precondition(speech.speak("停止。", voiceID: pair, speed: 1.3))
until("Stop in Chinese") { speech.status == "Speaking" && speech.highlightedWord != nil }
precondition(speech.orbLevel(at: Date()) == 0, "Word callbacks must not animate silent Kokoro audio")
speech.stop()
precondition(!speech.speaking && speech.status == "Ready")
precondition(speech.orbLevel(at: Date()) == 0 && voice.audioLevel == 0)
precondition(speech.highlightedWord == nil && speech.spokenText.isEmpty)
precondition(speech.speak(" Back to \n English. ", voiceID: pair, speed: 1.3))
precondition(speech.spokenText == "Back to English.")
until("Return to English") { !speech.speaking }
precondition(voice.pid == warmPID && voice.played == 3 && speech.details.contains("af_heart"))
precondition(speech.speak("第二句。", voiceID: pair))
until("No second voice after a partially played reply") { !speech.speaking }
precondition(speech.problem == "After first chunk")
precondition(speech.speak(zh, voiceID: pair, speed: 1.3))
speech.selectVoice("")
precondition(!speech.speaking && speech.problem == nil && speech.highlightedWord == nil)
speech.selectVoice(pair)
precondition(voice.pid == warmPID && speech.mandarinReady)
speech.shutdown()
print("Simulated Xiaoxiao, Heart, 1.3×, warm reuse, switching, Stop and no late replay passed")
print("Playback-clock highlights, normalization, invalid ranges and clearing passed")
print("Orb PCM timing, silence, level bounds and Stop passed")

// The installer is never invoked. Exercise selection validation and a stub setup process.
let base = fixture.deletingLastPathComponent()
let folder = base.appendingPathComponent(".venv", isDirectory: true)
let interpreter = folder.appendingPathComponent("bin/python")
let setup = MandarinSetup(python: interpreter, resources: base)
precondition(!setup.run(in: base).success && !setup.accepts(base.appendingPathComponent("different/.venv")))
precondition(setup.accepts(folder))
try FileManager.default.createDirectory(at: interpreter.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.createSymbolicLink(at: interpreter, withDestinationURL: python)
let step = base.appendingPathComponent("mandarin_setup.py")
try "import sys; sys.exit(1)".write(to: step, atomically: true, encoding: .utf8)
let denied = setup.run(in: folder)
precondition(!denied.success && denied.message.contains("access"))
try "import sys; assert sys.argv[1].endswith('/.venv'); print('imports')".write(to: step, atomically: true, encoding: .utf8)
try "import sys; print(sys.argv[1])".write(to: base.appendingPathComponent("kokoro_worker.py"), atomically: true, encoding: .utf8)
let verified = setup.run(in: folder)
precondition(verified.success && verified.message == "imports\n\n--prepare-zh\n\n--check-zh", verified.message)
print("Scoped folder, denied Python startup and simulated setup stages passed")
