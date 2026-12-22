import Accelerate
import AVFoundation
import Foundation

/// Offsets are UTF-16 in the normalized reply. Times are seconds in one PCM buffer.
struct WordCue: Decodable {
    let start, end: Int
    let time, until: Double
}

/// A private pipe connects the app to one local CPU worker. No text or audio goes to disk.
private final class KokoroWorker {
    struct Reply: Decodable {
        let event: String
        var id: Int?
        var pcm: Data?
        var progress: Double?
        var message: String?
        var mandarin: Bool?
        var words: [WordCue]?
    }

    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let sender = DispatchQueue(label: "local.divespeak.requests")
    var receive: ((Reply) -> Void)?
    var failed: ((String) -> Void)?

    func launch(python: URL, script: URL) throws {
        process.executableURL = python
        process.arguments = ["-I", "-B", "-u", script.path]
        process.currentDirectoryURL = script.deletingLastPathComponent()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        // A worker exiting during a write must not kill the app.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let decoder = JSONDecoder()
            var line = Data()
            do {
                // Foundation read(upToCount:) can wait for the full count or EOF
                // on a Mac pipe. The worker stays alive after its tiny ready line.
                var bytes = [UInt8](repeating: 0, count: 65536)
                while true {
                    let count = Darwin.read(reader.fileDescriptor, &bytes, bytes.count)
                    if count == 0 { break }
                    if count < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(.EIO)
                    }
                    line.append(contentsOf: bytes.prefix(count))
                    guard line.count <= 8 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
                    while let end = line.firstIndex(of: 10) {
                        let reply = try decoder.decode(Reply.self, from: line[..<end])
                        line.removeSubrange(...end)
                        DispatchQueue.main.async { [weak self] in self?.receive?(reply) }
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    self?.failed?("Kokoro stopped. If Python is in Documents, choose Speech → Set Up Mandarin to select the environment. Otherwise check the README.")
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.failed?("The Kokoro worker returned unreadable audio. Please retry.")
                }
            }
        }
    }

    func send(_ value: [String: Any]) {
        let writer = input.fileHandleForWriting
        sender.async { [weak self] in
            do {
                var line = try JSONSerialization.data(withJSONObject: value)
                line.append(10)
                try writer.write(contentsOf: line)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.failed?("Lost contact with Kokoro. Please retry.")
                }
            }
        }
    }

    func close() {
        receive = nil
        failed = nil
        let writer = input.fileHandleForWriting
        sender.async { try? writer.close() }
        if process.isRunning { process.terminate() }
    }
}

/// All playback and request state lives on the main thread. Only one inference
/// can be outstanding. At most two chunks are scheduled, including the current one.
final class Kokoro {
    static let voiceID = "kokoro.af_heart"
    enum Voice: String {
        case heart = "af_heart", xiaoxiao = "zf_xiaoxiao"
    }
    enum Event {
        case loading, ready, generating, playing(Double), finished, failure(String)
        case highlight(NSRange?)
    }

    var onEvent: ((Event) -> Void)?
    private let python: URL
    private let script: URL?
    private var worker: KokoroWorker?
    private(set) var ready = false
    private(set) var mandarinReady = false
    private(set) var voice: Voice = .heart
    private var timeout: Timer?
    private var playbackTimeout: Timer?
    private var number = 0
    private var active: Int?
    private var pending: [String: Any]?
    private var waitingFor: Int?
    private struct Chunk {
        let start, duration: Double
        let words: [WordCue]
        let buffer: AVAudioPCMBuffer
    }
    private var remaining: [Chunk] = []
    private var wordTimer: Timer?
    private var highlight: NSRange?
    private var textLength = 0
    private var exhausted = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var started = 0.0
    private(set) var firstAudio: Double?
    private(set) var firstDuration = 0.0
    private(set) var chunks = 0
    private(set) var played = 0
    var loading: Bool { worker != nil && !ready }
    var pid: Int32? { worker?.process.processIdentifier }

    // An existing virtual environment can be selected locally without changing the source.
    static var pythonURL: URL {
        if let path = UserDefaults.standard.string(forKey: "KokoroPython"), path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: false)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DiveSpeak/.venv/bin/python")
    }

    init(python: URL = Kokoro.pythonURL,
         script: URL? = Bundle.main.url(forResource: "kokoro_worker", withExtension: "py")) {
        self.python = python
        self.script = script
    }

    func prepare() {
        guard worker == nil else { return }
        guard let script, FileManager.default.isExecutableFile(atPath: python.path) else {
            fail("Kokoro needs a local Python environment. Follow the README setup or select a Mac voice.")
            return
        }
        onEvent?(.loading)
        let child = KokoroWorker()
        worker = child
        child.receive = { [weak self] reply in self?.receive(reply) }
        child.failed = { [weak self] reason in self?.fail(reason) }
        do {
            try child.launch(python: python, script: script)
            armTimeout(seconds: 90)
        } catch {
            fail("Couldn’t start Kokoro. Check the local Python environment and its permissions.")
        }
    }

    private func armTimeout(seconds: Double) {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.fail("Kokoro timed out. Try the reply again to restart it, or select a Mac voice.")
        }
    }

    func speak(_ text: String, speed: Double, voice: Voice = .heart) {
        stop()
        self.voice = voice
        textLength = text.utf16.count
        started = ProcessInfo.processInfo.systemUptime
        firstAudio = nil
        chunks = 0
        played = 0
        number += 1
        active = number
        pending = ["op": "speak", "id": number, "text": text,
                   "speed": min(1.4, max(0.7, speed)), "voice": voice.rawValue]
        prepare()
        if ready { onEvent?(.generating) }
        requestIfNeeded()
    }

    private func requestIfNeeded() {
        guard ready, let id = active, waitingFor == nil, !exhausted, remaining.count < 2 else { return }
        if voice == .xiaoxiao && !mandarinReady {
            fail("Xiaoxiao requires Speech → Set Up Mandarin.", restart: false)
            return
        }
        worker?.send(pending ?? ["op": "next", "id": id])
        pending = nil
        waitingFor = id
        armTimeout(seconds: 35)
    }

    private func receive(_ reply: KokoroWorker.Reply) {
        if !ready {
            guard reply.event == "ready" else {
                fail(reply.message ?? "Kokoro couldn’t load its local model.")
                return
            }
            timeout?.invalidate()
            mandarinReady = reply.mandarin == true
            ready = true
            onEvent?(active == nil ? .ready : .generating)
            requestIfNeeded()
            return
        }
        guard let id = reply.id, id == waitingFor else {
            fail(reply.message ?? "Unexpected response from Kokoro. Please retry.")
            return
        }
        timeout?.invalidate()
        waitingFor = nil
        // Stop or replacement can race the last in-flight CPU inference.
        guard id == active else { requestIfNeeded(); return }
        switch reply.event {
        case "audio":
            guard let data = reply.pcm, let progress = reply.progress, (0...1).contains(progress),
                  let buffer = Self.audioBuffer(data, format: format) else {
                fail("Kokoro returned invalid audio. Please retry.")
                return
            }
            do { try play(buffer, id: id, progress: progress, words: reply.words ?? []) }
            catch { fail("Can’t play audio. Check your Mac’s output device and retry.") }
            requestIfNeeded()
        case "done":
            exhausted = true
            if chunks == 0 { fail("Kokoro couldn’t pronounce that text. Try another voice."); return }
            finishIfDrained()
        case "error":
            fail(reply.message ?? "Kokoro couldn’t generate this reply.", restart: false)
        default:
            fail("Kokoro sent an unexpected response. Please retry.")
        }
    }

    static func audioBuffer(_ data: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !data.isEmpty, data.count.isMultiple(of: 2), data.count <= 24000 * 2 * 90,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 2)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        data.withUnsafeBytes { raw in
            for i in 0..<Int(buffer.frameLength) {
                let sample = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)
                channel[i] = Float(Int16(littleEndian: sample)) / 32768
            }
        }
        return buffer
    }

    private var renderedSeconds: Double {
        guard player.isPlaying, let render = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: render), time.sampleRate > 0 else { return 0 }
        return Double(time.sampleTime) / time.sampleRate
    }

    private var audibleChunk: (Chunk, Double)? {
        // The next chunk can be ready well before it is audible. Track the
        // player's clock, including device latency, independently of inference.
        guard !remaining.isEmpty else { return nil }
        let now = renderedSeconds - player.outputPresentationLatency
        guard let chunk = remaining.last(where: { $0.start <= now }),
              now < chunk.start + chunk.duration else { return nil }
        return (chunk, now - chunk.start)
    }

    var audioLevel: Double {
        guard let (chunk, elapsed) = audibleChunk else { return 0 }
        return Self.level(in: chunk.buffer, at: elapsed)
    }

    // Only read the scheduled mono PCM when the orb requests a frame.
    // A trailing 75 ms window smooths peaks without anticipating the next word.
    static func level(in buffer: AVAudioPCMBuffer, at seconds: Double) -> Double {
        let rate = buffer.format.sampleRate
        let position = seconds * rate
        guard position >= 1, position < Double(buffer.frameLength),
              let channel = buffer.floatChannelData?[0] else { return 0 }
        let end = Int(position)
        let count = min(end, max(1, Int(rate * 0.075)))
        var rms: Float = 0
        vDSP_rmsqv(channel + (end - count), 1, &rms, vDSP_Length(count))
        // Compress the speech range so softer syllables still move the orb.
        return min(1, 2 * sqrt(Double(rms)))
    }

    private func followAudio() {
        var range: NSRange?
        if let (chunk, elapsed) = audibleChunk,
           let word = chunk.words.first(where: { $0.time <= elapsed && elapsed < $0.until }) {
            range = NSRange(location: word.start, length: word.end - word.start)
        }
        if range != highlight {
            highlight = range
            onEvent?(.highlight(range))
        }
        if remaining.isEmpty {
            wordTimer?.invalidate()
            wordTimer = nil
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer, id: Int, progress: Double, words: [WordCue]) throws {
        if player.engine == nil {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        if !engine.isRunning { try engine.start() }
        let duration = Double(buffer.frameLength) / format.sampleRate
        let start = max(renderedSeconds, remaining.last.map { $0.start + $0.duration } ?? 0)
        let valid = words.filter { 0 <= $0.start && $0.start < $0.end && $0.end <= textLength &&
            $0.time >= 0 && $0.time < $0.until && $0.time < duration }
        remaining.append(Chunk(start: start, duration: duration, words: valid, buffer: buffer))
        chunks += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.active == id else { return }
                self.played += 1
                self.remaining.removeFirst()
                self.followAudio()
                self.watchPlayback()
                self.onEvent?(.playing(min(0.99, progress)))
                self.finishIfDrained()
                self.requestIfNeeded()
            }
        }
        if !player.isPlaying { player.play() }
        if wordTimer == nil && !valid.isEmpty {
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.followAudio() }
            RunLoop.main.add(timer, forMode: .common)
            wordTimer = timer
        }
        if remaining.count == 1 { watchPlayback() }
        if firstAudio == nil {
            firstAudio = ProcessInfo.processInfo.systemUptime - started
            firstDuration = duration
            onEvent?(.playing(0))
        }
    }

    private func watchPlayback() {
        playbackTimeout?.invalidate()
        guard let duration = remaining.first?.duration else { return }
        playbackTimeout = Timer.scheduledTimer(withTimeInterval: duration + 5, repeats: false) { [weak self] _ in
            self?.fail("Playback stalled. Check your Mac’s audio output and retry.", restart: false)
        }
    }

    private func finishIfDrained() {
        guard exhausted && remaining.isEmpty else { return }
        active = nil
        stop()
        onEvent?(.finished)
    }

    func stop() {
        let old = active
        active = nil
        if let old, pending == nil, !exhausted { worker?.send(["op": "stop", "id": old]) }
        playbackTimeout?.invalidate()
        wordTimer?.invalidate()
        wordTimer = nil
        highlight = nil
        if player.engine != nil { player.stop() }
        if engine.isRunning { engine.stop() }
        remaining.removeAll()
        pending = nil
        exhausted = false
        // Keep waitingFor until the in-flight response arrives, even after Stop.
    }

    private func fail(_ reason: String, restart: Bool = true) {
        if restart { shutdown() } else { stop() }
        onEvent?(.failure(reason))
    }

    func shutdown() {
        stop()
        timeout?.invalidate()
        worker?.close()
        worker = nil
        ready = false
        mandarinReady = false
        waitingFor = nil
    }

    deinit { wordTimer?.invalidate(); worker?.close() }
}
