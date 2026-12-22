import AppKit
import AVFoundation
import SwiftUI

struct SpeakerPanel: View {
    @ObservedObject var speech: Speech
    @ObservedObject var panel: PanelLayout
    @ObservedObject var reader: AutoRead
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @AppStorage("voice") private var voiceID = ""
    @AppStorage("speed") private var speed = 1.0
    @State private var reply = ""
    @State private var submitted: String?
    @State private var showInstructions = false
    @State private var copied = false
    @State private var initialized = false
    @FocusState private var editing: Bool

    private static let voices = Speech.voices
    private static let rates = [0.7, 0.85, 1.0, 1.15, 1.3, 1.4]
    private static let instructions = Bundle.main.url(forResource: "Skydive instructions", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    private var empty: Bool { reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var dark: Bool { scheme == .dark }
    private var accent: Color { dark ? Color(rgb: 0xB39BFF) : Color(rgb: 0x7042D6) }
    private var ink: Color { dark ? Color(rgb: 0xF5F3FF) : Color(rgb: 0x222137) }
    private var quiet: Color { dark ? Color(rgb: 0xB4B2C9) : Color(rgb: 0x64647A) }
    private var surface: Color { dark ? Color(rgb: 0x20202A) : Color(rgb: 0xF8F8FC) }
    private var paper: Color { dark ? Color(rgb: 0x17171F) : .white }
    private var line: Color { dark ? Color(rgb: 0x494858) : Color(rgb: 0xD7D7E2) }
    private var wash: LinearGradient {
        LinearGradient(colors: [dark ? Color(rgb: 0x2C2A3B) : Color(rgb: 0xF3EFFF), surface, surface],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private var statusColor: Color {
        if speech.problem != nil || speech.status == "Try another voice" { return .orange }
        if speech.status == "Ready" { return Color(rgb: 0x25BE71) }
        if speech.status == "Speaking" { return accent }
        return .orange
    }
    private var statusLabel: String {
        reader.enabled && !speech.speaking && speech.problem == nil ? reader.state : speech.status
    }
    private var statusHelp: String {
        if let problem = speech.problem { return problem }
        return speech.details.isEmpty ? statusLabel : "\(statusLabel) · \(speech.details)"
    }

    private var canStop: Bool { speech.speaking || (reader.enabled && empty) }

    private func stop() {
        reader.stop()
        speech.stop()
    }

    private func submit() {
        guard !empty else { return }
        reader.manualInput()
        if speech.speak(reply, voiceID: voiceID, speed: speed) {
            submitted = reply
            reply = ""
            if panel.mode == .entry { panel.show(.orb) }
        }
    }

    private func testVoice() {
        reader.manualInput()
        submitted = nil
        let chinese = Self.voices.first { $0.identifier == voiceID }?.language.hasPrefix("zh") == true
        let example = chinese ? "你好，现在你可以听到我的语音回复了。" : "Hi, this is DiveSpeak. You can hear my replies now."
        speech.speak(example, voiceID: voiceID, speed: speed)
    }

    private func copyInstructions() {
        guard !Self.instructions.isEmpty else { return }
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(Self.instructions, forType: .string)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { copied = false }
    }

    private var statusDot: some View {
        Circle().fill(statusColor)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(.black.opacity(0.06), lineWidth: 0.8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(statusLabel))
            .accessibilityAddTraits(.isStaticText)
            .help(statusHelp)
    }

    private func escape() {
        if speech.speaking || reader.enabled { stop() }
        else { panel.show(.orb) }
    }

    private var orb: some View {
        let stopping = speech.speaking || reader.enabled
        let action = reader.enabled ? "Stop speech and Auto-read" : (speech.speaking ? "Stop" : "Enter reply")
        let activate: () -> Void = {
            if stopping { stop() } else { panel.enterReply() }
        }
        let settings = { panel.show(.settings) }
        return Button(action: activate) {
            VoiceOrb(speech: speech, reading: reader.enabled)
        }
        .buttonStyle(.plain)
        .overlay(BarDragArea(secondary: settings, click: activate).accessibilityHidden(true))
        .accessibilityLabel(Text(action))
        .accessibilityValue(Text("\(voiceName), \(statusLabel)" + (reader.enabled ? ", Auto-read enabled" : "")))
        .accessibilityHint("Drag to move. Right-click for voice settings.")
        .accessibilityAction(named: "Voice settings", settings)
        .help("\(action) · Right-click for voice settings · Drag to move\n\(statusHelp)")
        .frame(width: PanelLayout.orb.width, height: PanelLayout.orb.height)
    }

    private var disclosure: some View {
        Button { panel.toggle() } label: {
            Image(systemName: "chevron.up")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(quiet)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Collapse panel")
        .help("Show orb (⌘E)")
    }

    private var voiceSettings: some View {
        Button { panel.toggle() } label: {
            HStack(spacing: 7) {
                if speech.settingUp || speech.status == "Loading…" {
                    ProgressView().controlSize(.small).frame(width: 19)
                } else {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 16, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            if speech.problem != nil {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.orange).background(barColor, in: Circle())
                                    .offset(x: 4, y: -5)
                            }
                        }
                }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color(nsColor: .labelColor).opacity(0.87))
            .frame(width: 59, height: PanelLayout.bar.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(BarDragArea { panel.toggle() }.accessibilityHidden(true))
        .accessibilityLabel("Voice settings")
        .accessibilityValue(Text("\(voiceName), \(statusLabel)"))
        .help("Click for voice settings (⌘E) or drag to move · \(statusHelp)")
    }

    private var compactAction: some View {
        let active = canStop || !empty
        return Button {
            if canStop { stop() } else { submit() }
        } label: {
            ZStack {
                Circle().fill(active ? Color(nsColor: .systemBlue) :
                    Color(nsColor: .labelColor).opacity(dark ? 0.12 : 0.075))
                if canStop {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(.white).frame(width: 11, height: 11)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(active ? .white :
                            Color(nsColor: .labelColor).opacity(contrast == .increased ? 0.65 : 0.33))
                        .offset(x: 0.8)
                }
            }
            .frame(width: 30, height: 30)
            .frame(width: 40, height: PanelLayout.bar.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!active)
        .accessibilityLabel(canStop ? "Stop" : "Play")
        .help(canStop ? (reader.enabled ? "Stop speech and Auto-read (Esc)" : "Stop (Esc)") : "Play (Return)")
    }

    private var compactField: some View {
        let following = speech.speaking && reply.isEmpty
        let prompt = speech.settingUp ? speech.status : (reader.enabled ? reader.state : "Type or paste text")
        return TextField("", text: $reply)
            .textFieldStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(Color(nsColor: .labelColor))
            .tint(following ? Color.clear : Color(nsColor: .systemBlue))
            .accessibilityLabel("Spoken reply")
            .accessibilityHint("Type or paste text. Press Return to play.")
            .focused($editing)
            .onSubmit(submit)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 32)
            .overlay(alignment: .leading) {
                if following {
                    // Leave the editor focused. A new draft takes priority immediately.
                    PlaybackLine(text: speech.spokenText, highlight: speech.highlightedWord)
                        .background(barColor)
                        .allowsHitTesting(false)
                } else if reply.isEmpty {
                    Text(prompt)
                        .font(.system(size: 16))
                        .foregroundStyle(Color(nsColor: .labelColor).opacity(contrast == .increased ? 0.65 : 0.43))
                        .padding(.leading, 4).lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .padding(.leading, 9)
            .contentShape(Rectangle())
            .onTapGesture { editing = true }
            .overlay {
                if reply.isEmpty {
                    BarDragArea { editing = true }.accessibilityHidden(true)
                }
            }
    }

    private var barColor: Color { Color(rgb: dark ? 0x292A2D : 0xFBFBFD) }

    private var compact: some View {
        let bar = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let edge = Color(nsColor: .labelColor).opacity(contrast == .increased ? 0.46 : 0.15)
        return HStack(spacing: 0) {
            voiceSettings
            Rectangle().fill(edge).frame(width: 1, height: 25)
            compactField
            if reader.enabled && !empty && !speech.speaking {
                Button(action: stop) {
                    Image(systemName: "text.viewfinder").font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 38).contentShape(Rectangle())
                }.buttonStyle(PressStyle()).foregroundStyle(Color(nsColor: .systemBlue))
                .accessibilityLabel("Turn off Auto-read").help("Turn off Auto-read")
            }
            compactAction.padding(.trailing, 4)
        }
        .frame(width: PanelLayout.bar.width, height: PanelLayout.bar.height)
        .background {
            bar.fill(barColor)
                .overlay(bar.strokeBorder(edge, lineWidth: max(1 / displayScale, 0.75)))
                .shadow(color: .black.opacity(dark ? 0.25 : 0.09), radius: 4, y: 2)
        }
        .frame(width: PanelLayout.compact.width, height: PanelLayout.compact.height)
        .onAppear { DispatchQueue.main.async { editing = true } }
        .onDisappear { editing = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 36, height: 36).accessibilityHidden(true)
            Text("DiveSpeak").font(.system(size: 19, weight: .semibold)).tracking(-0.45)
            Spacer()
            HStack(spacing: 6) {
                statusDot.accessibilityHidden(true)
                Text(statusLabel).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(speech.status == "Ready" && !dark ? Color(rgb: 0x137449) : statusColor)
                    .help(statusHelp)
            }.accessibilityElement(children: .contain).help(statusHelp)
            Rectangle().fill(line).frame(width: 1, height: 16).padding(.leading, 4)
            disclosure
        }
    }

    private var editor: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Text").font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "shift")
                    Image(systemName: "return")
                    Text("New line")
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(quiet)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Shift-Return for a new line")
            }
            ZStack(alignment: .topLeading) {
                ReplyEditor(text: $reply, submit: submit, stop: escape)
                if reply.isEmpty && speech.speaking {
                    PlaybackLine(text: speech.spokenText, highlight: speech.highlightedWord)
                        .frame(height: 26).background(paper).padding(.horizontal, 10).padding(.top, 8)
                        .allowsHitTesting(false)
                } else if reply.isEmpty {
                    Text("Type or paste text here…")
                        .font(.system(size: 16)).foregroundStyle(quiet.opacity(0.84))
                        .padding(.horizontal, 13).padding(.top, 11)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
            .frame(height: speech.problem == nil ? 127 : 72)
            .background(paper)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(line, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.035), radius: 2, y: 1)
            if let problem = speech.problem {
                Text(problem).font(.system(size: 12, weight: .medium)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 48)
            }
        }
    }

    private var primaryAction: some View {
        let stop = canStop
        let colors = stop ? [Color(rgb: 0xCA3750), Color(rgb: 0xDF415A)]
                          : [Color(rgb: 0x6542CF), Color(rgb: 0x8741D2)]
        return Button {
            if stop { self.stop() } else { submit() }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: stop ? "stop.fill" : "play.fill").font(.system(size: 13, weight: .medium))
                Text(stop ? "Stop" : "Speak").font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 45)
            .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .bottomLeading) {
                if speech.speaking {
                    GeometryReader { geo in
                        Color.white.opacity(0.63).frame(width: geo.size.width * speech.progress, height: 3)
                            .animation(.easeOut(duration: 0.15), value: speech.progress)
                    }.frame(height: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.12)))
            .shadow(color: colors[0].opacity(0.21), radius: 4, y: 2)
            .opacity(!stop && empty ? 0.82 : 1)
        }
        .disabled(!stop && empty)
        .buttonStyle(PressStyle())
        .accessibilityLabel(stop ? "Stop" : "Speak")
        .help(stop ? "Stop (Esc)" : "Speak (Return)")
    }

    private var voiceName: String {
        if voiceID == Kokoro.voiceID {
            return speech.mandarinReady ? "Kokoro · Heart + Xiaoxiao" : "Kokoro · Heart (US)"
        }
        if let voice = Self.voices.first(where: { $0.identifier == voiceID }) {
            return "\(voice.name) (\(voice.language))"
        }
        return "Auto (\((Speech.english ?? Speech.voices.first)?.name ?? "Unavailable"))"
    }

    private func selector<Choices: View>(_ label: String, value: String, @ViewBuilder choices: () -> Choices) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .semibold))
            Menu {
                choices()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: label == "Voice" ? "waveform" : "speedometer")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(quiet)
                        .frame(width: 17).accessibilityHidden(true)
                    Text(value).lineLimit(1).font(.system(size: 14))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 12).frame(height: 40)
                .frame(maxWidth: .infinity)
                .background(paper, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(line))
                .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            .accessibilityLabel(Text(label)).accessibilityValue(Text(value))
        }
    }

    private var options: some View {
        HStack(spacing: 14) {
            selector("Voice", value: voiceName) {
                Picker("Voice", selection: $voiceID) {
                    Text("Auto (\((Speech.english ?? Speech.voices.first)?.name ?? "Unavailable"))").tag("")
                    Text(speech.mandarinReady ? "Kokoro · Heart + Xiaoxiao" : "Kokoro · Heart (US)").tag(Kokoro.voiceID)
                    Divider()
                    ForEach(Self.voices, id: \.identifier) { voice in
                        Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }.help("Kokoro uses Heart for English and Xiaoxiao for Chinese. If Xiaoxiao is unavailable, an installed Mandarin voice takes over. Set up Mandarin in the Speech menu.")
            selector("Speed", value: speed.formatted() + "×") {
                Picker("Speed", selection: $speed) {
                    ForEach(Self.rates, id: \.self) { rate in Text(rate.formatted() + "×").tag(rate) }
                }.pickerStyle(.inline).labelsHidden()
            }.frame(width: 128)
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            Button(action: testVoice) { Label("Test voice", systemImage: "speaker.wave.2") }
                .disabled(speech.speaking)
                .foregroundStyle(speech.speaking ? Color.secondary : accent)
            Spacer()
            Button {
                panel.pinned.toggle()
            } label: {
                Label(panel.pinned ? "Pinned" : "Pin", systemImage: panel.pinned ? "pin.fill" : "pin")
            }
            .accessibilityLabel(panel.pinned ? "Unpin window" : "Keep on top")
            .help(panel.pinned ? "Unpin window" : "Keep on top")
            Spacer()
            Button { showInstructions.toggle() } label: {
                HStack(spacing: 6) {
                    Text("Instructions")
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
            }
            .popover(isPresented: $showInstructions) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Skydive instructions").font(.headline)
                    Text("Paste these into ChatGPT Settings → Skydive → Custom instructions.").foregroundStyle(.secondary)
                    Text(Self.instructions).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                    Button(action: copyInstructions) {
                        Label(copied ? "Copied" : "Copy Skydive instructions", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }.disabled(Self.instructions.isEmpty).buttonStyle(.borderedProminent).tint(accent)
                }.fixedSize(horizontal: false, vertical: true).padding(18).frame(width: 340)
            }
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(quiet).font(.system(size: 13, weight: .medium))
        .labelStyle(.titleAndIcon)
    }

    private var expanded: some View {
        VStack(spacing: 0) {
            header.frame(height: 32)
            Rectangle().fill(line.opacity(0.75)).frame(height: 1).padding(.top, 13).padding(.bottom, 16)
            editor
            primaryAction.padding(.top, 14)
            options.padding(.top, 16)
            Spacer(minLength: 9)
            Rectangle().fill(line.opacity(0.75)).frame(height: 1).padding(.bottom, 13)
            tools.frame(height: 22)
            HStack {
                Label("Speech stays on this Mac", systemImage: "lock")
                Spacer()
                Button { reader.toggle(speech, voiceID: voiceID) } label: {
                    Label(reader.enabled ? "Turn off Auto-read" : "Auto-read Skydive…",
                          systemImage: reader.enabled ? "waveform" : "text.viewfinder")
                }
                .buttonStyle(PressStyle())
                .foregroundStyle(reader.enabled ? accent : quiet)
                .help("Experimental window-only text recognition. Use headphones or mute Skydive first.")
            }
            .font(.system(size: 11.5)).foregroundStyle(quiet)
            .padding(.top, 13)
        }
        .padding(.horizontal, 22).padding(.top, 17).padding(.bottom, 16)
        .frame(width: PanelLayout.full.width, height: PanelLayout.full.height)
    }

    var body: some View {
        ZStack {
            switch panel.mode {
            case .orb: orb
            case .settings:
                expanded
                    .background(wash, in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19)
                        .strokeBorder(line, lineWidth: 1).allowsHitTesting(false))
            case .entry: compact
            }
        }
        .foregroundStyle(ink)
        .disabled(speech.settingUp)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if voiceID != Kokoro.voiceID && !Self.voices.contains(where: { $0.identifier == voiceID }) { voiceID = "" }
            // Let a setup launch show the picker before Python accesses Documents.
            if !CommandLine.arguments.contains("--setup-mandarin") { speech.selectVoice(voiceID) }
        }
        .onChange(of: voiceID) { _, value in reader.stop(); speech.selectVoice(value) }
        .onChange(of: speech.speaking) { _, speaking in
            if !speaking {
                if speech.problem != nil, empty, let submitted { reply = submitted }
                submitted = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if panel.mode == .entry, (note.object as? NSWindow)?.title == "DiveSpeak" { editing = true }
        }
        .onChange(of: panel.focusRequest) { _, _ in
            if panel.mode == .entry { editing = true }
        }
        .onExitCommand(perform: escape)
    }
}

/// Clicks keep their normal action. Once the pointer moves, AppKit takes over
/// the window drag, including transitions between displays and Spaces.
private struct BarDragArea: NSViewRepresentable {
    var secondary: (() -> Void)? = nil
    let click: () -> Void
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.click = click
        view.secondary = secondary
    }

    final class Handle: NSView {
        var click: (() -> Void)?
        var secondary: (() -> Void)?
        private var down: NSEvent?
        private var pendingClick: (() -> Void)?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func rightMouseDown(with event: NSEvent) {
            guard let secondary else { super.rightMouseDown(with: event); return }
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
            secondary()
        }
        override func mouseDown(with event: NSEvent) {
            if secondary != nil && event.modifierFlags.contains(.control) {
                rightMouseDown(with: event)
                return
            }
            down = event
            pendingClick = click
        }
        override func mouseDragged(with event: NSEvent) {
            guard let initial = down else { return }
            let a = initial.locationInWindow, b = event.locationInWindow
            guard hypot(a.x - b.x, a.y - b.y) >= 3 else { return }
            down = nil
            pendingClick = nil
            window?.performDrag(with: initial)
        }
        override func mouseUp(with event: NSEvent) {
            guard down != nil else { return }
            down = nil
            let action = pendingClick
            pendingClick = nil
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
        }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.64 : 1)
    }
}


extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
