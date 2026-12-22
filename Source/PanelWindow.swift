import AppKit
import SwiftUI

/// A borderless NSWindow is normally unable to accept keyboard input.
private final class VoiceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@main
@MainActor
final class DiveSpeak: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let speech = Speech()
    private let panel = PanelLayout()
    private let reader = AutoRead()
    private var window: NSWindow!
    private var compactOrigin: NSPoint?
    private var expandedOrigin: NSPoint?

    static func main() {
        let app = NSApplication.shared
        let delegate = DiveSpeak()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Use the bundled artwork even if Launch Services still has an older icon cached.
        if let icon = Bundle.main.url(forResource: "DiveSpeak", withExtension: "icns"),
           let image = NSImage(contentsOf: icon) {
            NSApp.applicationIconImage = image
        }
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let size = PanelLayout.compact
        let rect = NSRect(x: frame.maxX - size.width - 32, y: frame.minY + 40,
                          width: size.width, height: size.height)
        window = VoiceWindow(contentRect: rect, styleMask: [.borderless, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
        window.title = "DiveSpeak"
        window.setAccessibilityTitle("DiveSpeak")
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = true
        window.level = panel.pinned ? .floating : .normal
        let host = NSHostingView(rootView: SpeakerPanel(speech: speech, panel: panel, reader: reader))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        panel.resize = { [weak self] in self?.resize(expanded: $0) }
        panel.changeLevel = { [weak self] in self?.window.level = $0 ? .floating : .normal }
        installMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                                name: NSWindow.willCloseNotification, object: window)
        showPanel()
        if CommandLine.arguments.contains("--setup-mandarin") {
            DispatchQueue.main.async { self.setupMandarin() }
        }
    }

    /// Anchor to the nearer edges, and restore the compact position unless
    /// the expanded window was dragged. Keep both sizes inside the work area.
    private func resize(expanded: Bool) {
        let original = window.frame
        let bounds = window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let size = expanded ? PanelLayout.full : PanelLayout.compact
        var origin = original.origin
        if expanded { compactOrigin = origin }
        if !expanded, let compactOrigin, original.origin == expandedOrigin {
            origin = compactOrigin
        } else {
            if original.midX > bounds.midX { origin.x = original.maxX - size.width }
            if original.midY > bounds.midY { origin.y = original.maxY - size.height }
        }
        origin.x = max(bounds.minX, min(origin.x, bounds.maxX - size.width))
        origin.y = max(bounds.minY, min(origin.y, bounds.maxY - size.height))
        if expanded { expandedOrigin = origin }
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        window.hasShadow = expanded
        window.invalidateShadow()
    }

    @objc private func showPanel() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { reader.stop(); speech.shutdown() }
    @objc private func willClose() { stop() }
    @objc private func stop() { reader.stop(); speech.stop() }
    @objc private func autoRead() {
        reader.toggle(speech, voiceID: UserDefaults.standard.string(forKey: "voice") ?? "")
    }
    @objc private func togglePin() { panel.pinned.toggle() }
    @objc private func setupMandarin() {
        guard !speech.settingUp, !speech.speaking, !reader.enabled,
              let resources = Bundle.main.resourceURL else { return }
        let setup = MandarinSetup(python: Kokoro.pythonURL, resources: resources)
        let picker = NSOpenPanel()
        picker.title = "Set Up Mandarin"
        picker.message = "Choose the trusted .venv folder DiveSpeak already uses. Only that environment can be updated."
        picker.prompt = "Choose .venv"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.showsHiddenFiles = true
        picker.directoryURL = setup.folder.deletingLastPathComponent()
        guard picker.runModal() == .OK, let selection = picker.url else { return }
        guard setup.accepts(selection) else {
            let notice = NSAlert()
            notice.messageText = "Choose the configured .venv folder"
            notice.informativeText = setup.folder.path
            notice.runModal()
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "Use Xiaoxiao for Mandarin?"
        confirm.informativeText = """
            \(setup.folder.path)

            Install missing PyPI packages here only (jieba, ordered-set, pypinyin, cn2an, pypinyin-dict and proces). Verify Xiaoxiao, downloading it from hexgrad/Kokoro-82M only if missing. Test both voices locally without playing sound.
            """
        confirm.addButton(withTitle: "Install & Test")
        confirm.addButton(withTitle: "Cancel")
        confirm.addButton(withTitle: "Playback Only")
        let choice = confirm.runModal()
        if choice == .alertThirdButtonReturn {
            speech.shutdown()
            speech.selectVoice(UserDefaults.standard.string(forKey: "voice") ?? "")
            return
        }
        guard choice == .alertFirstButtonReturn else { return }
        speech.beginSetup()
        Task {
            let result = await Task.detached(priority: .userInitiated) { setup.run(in: selection) }.value
            speech.endSetup(success: result.success, voiceID: UserDefaults.standard.string(forKey: "voice") ?? "")
            let notice = NSAlert()
            notice.messageText = result.success ? "Xiaoxiao is ready" : "Mandarin setup stopped"
            notice.informativeText = result.message
            notice.runModal()
        }
    }
    @objc private func toggleView() { panel.toggle() }
    @objc private func closePanel() { window.close() }
    @objc private func minimize() { window.miniaturize(nil) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setupMandarin): return !speech.settingUp && !speech.speaking && !reader.enabled
        case #selector(togglePin): item.state = panel.pinned ? .on : .off
        case #selector(toggleView): item.title = panel.expanded ? "Compact View" : "Expand Panel"
        case #selector(autoRead): item.title = reader.enabled ? "Turn Off Auto-read" : "Auto-read Skydive…"
        case #selector(stop): return speech.speaking || reader.enabled
        default: break
        }
        return true
    }

    private func installMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        let app = submenu("DiveSpeak")
        app.addItem(withTitle: "About DiveSpeak", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide DiveSpeak", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit DiveSpeak", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let commands = submenu("Speech")
        commands.addItem(withTitle: "Stop Speaking", action: #selector(stop), keyEquivalent: ".").target = self
        commands.addItem(withTitle: "Auto-read Skydive…", action: #selector(autoRead), keyEquivalent: "").target = self
        commands.addItem(withTitle: "Set Up Mandarin…", action: #selector(setupMandarin), keyEquivalent: "").target = self
        commands.addItem(withTitle: "Expand Panel", action: #selector(toggleView), keyEquivalent: "e").target = self
        commands.addItem(withTitle: "Keep on Top", action: #selector(togglePin), keyEquivalent: "").target = self
        let windows = submenu("Window")
        windows.addItem(withTitle: "Show DiveSpeak", action: #selector(showPanel), keyEquivalent: "1").target = self
        windows.addItem(withTitle: "Minimize", action: #selector(minimize), keyEquivalent: "m").target = self
        windows.addItem(withTitle: "Close", action: #selector(closePanel), keyEquivalent: "w").target = self
        NSApp.mainMenu = main
    }
}

final class PanelLayout: ObservableObject {
    static let bar = NSSize(width: 368, height: 42)
    // Leave space for a soft, custom shadow on all four sides of the bar.
    static let compact = NSSize(width: bar.width + 16, height: bar.height + 16)
    static let full = NSSize(width: 480, height: 458)
    @Published private(set) var expanded = false
    @Published var pinned = UserDefaults.standard.object(forKey: "keepVisible") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pinned, forKey: "keepVisible")
            changeLevel?(pinned)
        }
    }
    var resize: ((Bool) -> Void)?
    var changeLevel: ((Bool) -> Void)?

    func toggle() {
        expanded.toggle()
        resize?(expanded)
    }
}
