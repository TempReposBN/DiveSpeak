import AVFoundation
import Foundation

// Run with ./build.sh --test-bridge. Use the real app pipe and Mac audio engine,
// but no model, network, user text, or audible samples.
let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("stub.py")
try #"""
import base64, json, sys, time
def send(**reply):
    print(json.dumps(reply), flush=True)
send(event="ready")
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["op"] == "stop":
        continue
    if cmd["op"] == "speak":
        name, count = cmd["text"], 0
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
        send(event="audio", id=cmd["id"], pcm=base64.b64encode(bytes(2*samples)).decode(), progress=count/3)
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
