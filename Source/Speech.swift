import AVFoundation
import Combine
import NaturalLanguage

/// The only input to the synthesizer is plain text supplied by the caller.
final class Speech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private var engine = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var macWordStart: Date?
    private var startupTimer: Timer?
    @Published private(set) var speaking = false {
        didSet {
            if !speaking {
                macWordStart = nil
                highlightedWord = nil
                spokenText = ""
            }
        }
    }
    private(set) var spokenText = ""
    @Published private(set) var highlightedWord: NSRange?
    @Published private(set) var status = "Ready"
    @Published private(set) var progress: Double = 0
    @Published private(set) var problem: String?
    @Published private(set) var details = ""
    @Published private(set) var settingUp = false
    private var kokoroSelected = false
    // Clear this as soon as the first sample is scheduled. Falling back after
    // that point would repeat text, including replies read from the queue.
    private var pendingMandarin: (text: String, speed: Double)?
    var heartReady: Bool { kokoro.ready }
    var mandarinReady: Bool { kokoro.mandarinReady }
    private let kokoro: Kokoro

    init(kokoro: Kokoro = Kokoro()) {
        self.kokoro = kokoro
        super.init()
        kokoro.onEvent = { [weak self] event in self?.update(event) }
    }

    func orbLevel(at date: Date) -> Double {
        guard speaking else { return 0 }
        if kokoroSelected { return kokoro.audioLevel }
        // System voice playback provides word callbacks instead of PCM.
        guard let macWordStart else { return 0 }
        let age = date.timeIntervalSince(macWordStart)
        return 0.8 * max(0, min(age / 0.04, (0.30 - age) / 0.26))
    }

    func selectVoice(_ voiceID: String) {
        guard !settingUp else { return }
        if speaking { stop() }
        problem = nil
        details = ""
        kokoroSelected = voiceID == Kokoro.voiceID
        status = "Ready"
        if kokoroSelected {
            if kokoro.ready { update(.ready) }
            else { status = "Loading…"; kokoro.prepare() }
        }
    }

    private func update(_ event: Kokoro.Event) {
        guard kokoroSelected else { return }
        switch event {
        case .loading:
            status = "Loading…"
        case .ready:
            status = "Ready"
            details = kokoro.mandarinReady ? "Kokoro · Heart and Xiaoxiao · CPU" : "Kokoro · Heart · CPU"
        case .generating:
            status = "Generating…"
        case let .highlight(range):
            highlightedWord = range
        case let .playing(fraction):
            pendingMandarin = nil
            status = "Speaking"
            progress = fraction
            details = metrics
        case .finished:
            pendingMandarin = nil
            speaking = false
            status = "Ready"
            progress = 0
            details = metrics
        case let .failure(message):
            if let reply = pendingMandarin, let local = Self.mandarin {
                pendingMandarin = nil
                kokoroSelected = false
                _ = speakMandarinFallback(reply.text, speed: reply.speed, voice: local)
                return
            }
            pendingMandarin = nil
            speaking = false
            status = "Try again"
            progress = 0
            problem = message
            details = ""
        }
    }

    private var metrics: String {
        guard let latency = kokoro.firstAudio, let pid = kokoro.pid else { return "" }
        return kokoro.voice.rawValue + String(format: " · CPU · First audio %.2f s (%.2f s chunk) · Played %d of %d · Worker %d",
                      latency, kokoro.firstDuration, kokoro.played, kokoro.chunks, pid)
    }

    private static func allowed(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.name != "Daniel" && !voice.identifier.hasSuffix(".Daniel")
    }

    static let voices = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.identifier.hasPrefix("com.apple.voice.") && allowed($0) }
        .sorted { ($0.language, $0.name) < ($1.language, $1.name) }

    static let english = voices.filter { $0.name == "Samantha" }
        .max { $0.quality.rawValue < $1.quality.rawValue }
        ?? voices.first { $0.name == "Karen" }
        ?? voices.first { $0.language.hasPrefix("en-") }

    // Heart and Xiaoxiao share a model. Never override an explicit system voice.
    static func kokoroVoice(for text: String, voiceID: String) -> Kokoro.Voice? {
        guard voiceID == Kokoro.voiceID else { return nil }
        return needsMandarin(text) ? .xiaoxiao : .heart
    }

    static func needsMandarin(_ text: String) -> Bool {
        var han = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30ff, 0xac00...0xd7af: return false // kana or Hangul
            case 0x3400...0x4dbf, 0x4e00...0x9fff, 0xf900...0xfaff, 0x20000...0x323af: han = true
            default: break
            }
        }
        return han
    }

    static var mandarin: AVSpeechSynthesisVoice? {
        for region in ["zh-CN", "zh-TW"] {
            if let local = voices.filter({ $0.language == region })
                .max(by: { $0.quality.rawValue < $1.quality.rawValue }) { return local }
        }
        return nil
    }

    static func automaticVoice(for text: String) -> AVSpeechSynthesisVoice? {
        let fallback = english ?? voices.first
        // A few Latin letters give the recognizer too little context (e.g. "OK").
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if letters.count < 5 && letters.allSatisfy({ $0.isASCII }) { return fallback }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return fallback }
        if language == .simplifiedChinese || language == .traditionalChinese {
            let region = language == .traditionalChinese ? "zh-TW" : "zh-CN"
            if let voice = AVSpeechSynthesisVoice(language: region), allowed(voice) { return voice }
            return voices.first { $0.language == region } ?? fallback
        }
        if language == .english { return fallback }
        if letters.allSatisfy({ $0.isASCII }),
           (recognizer.languageHypotheses(withMaximum: 1)[language] ?? 0) < 0.55 { return fallback }
        guard let detected = AVSpeechSynthesisVoice(language: language.rawValue),
              allowed(detected) else { return fallback }
        return detected
    }

    static func utterance(_ text: String, voiceID: String = "", speed: Double = 1) -> AVSpeechUtterance? {
        let clean = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        let utterance = AVSpeechUtterance(string: clean)
        let selected = voices.first { $0.identifier == voiceID }
        guard let voice = selected ?? automaticVoice(for: clean) else { return nil }
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(min(1.4, max(0.7, speed)))
        return utterance
    }

    /// Call on the main thread. A fresh reply replaces any unfinished reply.
    @discardableResult
    func speak(_ text: String, voiceID: String = "", speed: Double = 1) -> Bool {
        let text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !settingUp, !text.isEmpty else { return false }
        if speaking { stop() }
        spokenText = text
        let failedStartup = problem != nil && !kokoro.ready
        problem = nil
        details = ""
        let speaker = Self.kokoroVoice(for: text, voiceID: voiceID)
        kokoroSelected = speaker != nil
        if let speaker {
            if speaker == .xiaoxiao {
                if (failedStartup || (kokoro.ready && !kokoro.mandarinReady)), let local = Self.mandarin {
                    kokoroSelected = false
                    return speakMandarinFallback(text, speed: speed, voice: local)
                }
                pendingMandarin = (text, speed)
            }
            speaking = true
            status = kokoro.ready ? "Generating…" : "Loading…"
            kokoro.speak(text, speed: speed, voice: speaker)
            return problem == nil
        }
        return speakMac(text, voiceID: voiceID, speed: speed)
    }

    private func speakMandarinFallback(_ text: String, speed: Double, voice: AVSpeechSynthesisVoice) -> Bool {
        details = "Xiaoxiao unavailable · \(voice.name) · macOS"
        return speakMac(text, voiceID: voice.identifier, speed: speed)
    }

    private func speakMac(_ text: String, voiceID: String, speed: Double) -> Bool {
        guard let next = Self.utterance(text, voiceID: voiceID, speed: speed) else {
            speaking = false
            status = "Try another voice"
            problem = "No compatible Mac voice is available. Add a system voice or select Kokoro."
            return false
        }
        current = next
        progress = 0
        speaking = true
        status = "Starting…"
        engine.delegate = self
        startupTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            guard let self, self.current === next else { return }
            self.stop()
            self.status = "Try another voice"
            self.problem = "The Mac voice did not start. Check your audio output or choose another voice."
        }
        engine.speak(next)
        return true
    }

    func stop() {
        startupTimer?.invalidate()
        pendingMandarin = nil
        if kokoroSelected {
            kokoro.stop()
            details = ""
        }
        current = nil
        engine.stopSpeaking(at: .immediate)
        speaking = false
        status = kokoroSelected && kokoro.loading ? "Loading…" : "Ready"
        progress = 0
    }

    func shutdown() {
        stop()
        kokoro.shutdown()
    }

    func beginSetup() {
        shutdown()
        settingUp = true
        status = "Setting up Mandarin…"
        problem = nil
        details = ""
    }

    func endSetup(success: Bool, voiceID: String) {
        settingUp = false
        if success {
            selectVoice(voiceID)
        } else {
            status = "Setup incomplete"
            problem = "Mandarin setup didn’t finish. Choose Speech → Set Up Mandarin to try again."
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.startupTimer?.invalidate()
            self.status = "Speaking"
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                           utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            guard range.location >= 0, range.length > 0, range.location <= self.spokenText.utf16.count,
                  range.length <= self.spokenText.utf16.count - range.location else { return }
            self.macWordStart = Date()
            self.highlightedWord = range
            self.progress = min(1, Double(NSMaxRange(range)) / Double(utterance.speechString.utf16.count))
        }
    }

    private func complete(_ utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.startupTimer?.invalidate()
            self.current = nil
            self.speaking = false
            self.progress = 0
            self.status = "Ready"
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        complete(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        complete(utterance)
    }
}
