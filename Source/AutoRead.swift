import AppKit
import Combine
import ScreenCaptureKit

/// Session-only state. Never enumerate the desktop or request persistent grants.
/// One picker observer per attempt keeps delayed callbacks out of later sessions.
@available(macOS 15.2, *)
final class SkydiveCapture: NSObject, SCContentSharingPickerObserver {
    private let picker = SCContentSharingPicker.shared
    private var filter: SCContentFilter?
    private var active = false
    private var task: Task<Void, Never>?
    var frame: ((String?) -> Void)?
    var ended: ((String?) -> Void)?

    func choose() {
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.allowsChangingSelectedContent = false
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "local.divespeak.mac"]
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        active = true
        picker.present(using: .window)
    }

    func close() {
        active = false
        task?.cancel()
        task = nil
        filter = nil
        frame = nil
        ended = nil
        picker.remove(self)
        picker.isActive = false
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in self?.ended?(nil) }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in self?.ended?("The macOS window picker is unavailable.") }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                              for stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in self?.begin(filter) }
    }

    private func begin(_ selection: SCContentFilter) {
        guard active else { return }
        guard filter == nil, selection.style == .window, selection.includedWindows.count == 1,
              let window = selection.includedWindows.first, let owner = window.owningApplication,
              owner.bundleIdentifier == "com.openai.sky.dive",
              let running = NSRunningApplication(processIdentifier: owner.processID),
              running.bundleIdentifier == owner.bundleIdentifier else {
            ended?("Choose only the Skydive reply window. Nothing else was captured.")
            return
        }
        filter = selection
        let size = selection.contentRect.size
        guard size.width > 0, size.height > 0 else {
            ended?("The selected window has no visible area.")
            return
        }
        let scale = min(CGFloat(selection.pointPixelScale), 2304 / max(size.width, size.height))
        let config = SCStreamConfiguration()
        config.width = max(1, Int(size.width * scale))
        config.height = max(1, Int(size.height * scale))
        config.showsCursor = false
        config.capturesAudio = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.backgroundColor = NSColor.clear.cgColor
        task = Task { @MainActor [weak self] in
            do {
                while !Task.isCancelled {
                    guard self?.active == true, !running.isTerminated,
                          selection.includedWindows.first?.windowID == window.windowID else {
                        self?.ended?(nil)
                        return
                    }
                    // Single flight. Release the frame before waiting for the next sample.
                    let text = try await Self.sample(selection, config)
                    try Task.checkCancellation()
                    self?.frame?(text)
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            } catch {
                if !Task.isCancelled {
                    self?.ended?("Window capture or text recognition stopped. Reopen the Skydive reply window and try again.")
                }
            }
        }
    }

    private static func sample(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async throws -> String? {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        return try autoreleasepool {
            if let text = try ReplyOCR.read(image) { return text }
            // An unknown first frame must not arm playback of an old reply.
            return ReplyOCR.isBlank(image) ? "" : nil
        }
    }
}

protocol ReaderOutput: AnyObject {
    var speaking: Bool { get }
    var playbackChanges: Published<Bool>.Publisher { get }
    var problem: String? { get }
    func speak(_ text: String, voiceID: String, speed: Double) -> Bool
    func stop()
}

extension Speech: ReaderOutput {
    var playbackChanges: Published<Bool>.Publisher { $speaking }
}

/// Manual input always has priority. Close the capture on Stop, a voice change,
/// window close or quit. Keep at most two pending utterances in memory.
final class AutoRead: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var state = ""
    private var hasBaseline = false
    private var closeCapture: (() -> Void)?
    private var detector = ReplyDetector()
    private var queue: [String] = []
    private var finished: AnyCancellable?
    private var speech: ReaderOutput?
    private var ownsPlayback = false
    private var nextAllowed = 0.0
    private var spoken = [TimeInterval]()
    private let notify: (String) -> Void

    init(notify: @escaping (String) -> Void = AutoRead.notice) {
        self.notify = notify
    }

    func toggle(_ speaker: Speech, voiceID: String) {
        if enabled { stop(); return }
        guard #available(macOS 15.2, *) else {
            notify("Auto-read needs macOS 15.2 or later to verify the selected window.")
            return
        }
        guard voiceID == Kokoro.voiceID, speaker.heartReady, !speaker.speaking else {
            notify("Select Kokoro · Heart and wait for Ready before starting Auto-read.")
            return
        }
        let notice = NSAlert()
        notice.messageText = "Auto-read Skydive replies?"
        notice.informativeText = "Use headphones or mute Skydive’s mic first. Choose only its reply window. DiveSpeak checks that window about once a second using local text recognition. Nothing is recorded. It may miss replies or read other visible text in that window. Stop ends the session."
        notice.addButton(withTitle: "Choose Window…")
        notice.addButton(withTitle: "Cancel")
        guard notice.runModal() == .alertFirstButtonReturn else { return }
        let capture = SkydiveCapture()
        capture.ended = { [weak self] reason in
            self?.stop()
            if let reason { self?.notify(reason) }
        }
        capture.frame = { [weak self] text in
            self?.observe(text, at: ProcessInfo.processInfo.systemUptime)
        }
        closeCapture = { capture.close() }
        arm(speaker)
        capture.choose()
    }

    func arm(_ speaker: ReaderOutput) {
        speech = speaker
        state = "Choose window"
        enabled = true
        finished = speaker.playbackChanges.dropFirst().filter { !$0 }.receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.enabled, self.speech?.speaking == false else { return }
                self.ownsPlayback = false
                if self.speech?.problem != nil { self.stop(); return }
                self.drain()
            }
    }

    func observe(_ text: String?, at time: TimeInterval) {
        guard enabled else { return }
        if !hasBaseline {
            guard text != nil else {
                state = "Waiting for text"
                return
            }
            hasBaseline = true
            state = "Auto-read on"
        }
        // If backlogged, sample the latest visible reply once space is available.
        if queue.count < 2, let stable = detector.observe(text, at: time) {
            queue.append(stable)
        }
        drain()
    }

    private func drain() {
        guard enabled, let speech, !speech.speaking, !queue.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextAllowed else { return }
        // A microphone can turn a spoken reply into a new prompt. Bound any loop.
        spoken.removeAll { now - $0 >= 30 }
        if spoken.count >= 3 {
            stop()
            notify("Auto-read paused after three replies in 30 seconds. Check for microphone feedback before restarting.")
            return
        }
        spoken.append(now)
        ownsPlayback = true
        let speed = UserDefaults.standard.object(forKey: "speed") as? Double ?? 1
        if !speech.speak(queue.removeFirst(), voiceID: Kokoro.voiceID, speed: speed) { stop() }
    }

    func manualInput() {
        guard enabled else { return }
        queue.removeAll()
        ownsPlayback = false
        detector.reset()
        hasBaseline = false
        nextAllowed = ProcessInfo.processInfo.systemUptime + 2
    }

    func stop() {
        guard enabled else { return }
        enabled = false
        state = ""
        closeCapture?()
        closeCapture = nil
        finished = nil
        queue.removeAll()
        spoken.removeAll()
        detector.reset()
        hasBaseline = false
        nextAllowed = 0
        if ownsPlayback { speech?.stop() }
        ownsPlayback = false
        speech = nil
    }

    private static func notice(_ reason: String) {
        let alert = NSAlert()
        alert.messageText = "Auto-read is off"
        alert.informativeText = reason
        alert.runModal()
    }
}
