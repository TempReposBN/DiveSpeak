import AppKit
import AVFoundation
import SwiftUI

struct SpeakerPanel: View {
    @ObservedObject var speech: Speech
    @ObservedObject var panel: PanelLayout
    @ObservedObject var reader: AutoRead
    @Environment(\.colorScheme) private var scheme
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
    private var statusHelp: String {
        if let problem = speech.problem { return problem }
        return speech.details.isEmpty ? speech.status : "\(speech.status) · \(speech.details)"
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
            if !panel.expanded { editing = true }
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
            .frame(width: panel.expanded ? 9 : 7, height: panel.expanded ? 9 : 7)
            .overlay(Circle().strokeBorder(.black.opacity(0.06), lineWidth: 0.8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(speech.status))
            .accessibilityAddTraits(.isStaticText)
            .help(statusHelp)
    }

    private var compactIcon: Color { dark ? Color(rgb: 0xD5D6DA) : Color(rgb: 0x565960) }

    private var disclosure: some View {
        Button { panel.toggle() } label: {
            Image(systemName: panel.expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: panel.expanded ? 13 : 16, weight: panel.expanded ? .semibold : .medium))
                .foregroundStyle(panel.expanded ? quiet : compactIcon.opacity(0.8))
                .frame(width: panel.expanded ? 30 : 44, height: panel.expanded ? 30 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(panel.expanded ? "Collapse panel" : "Expand panel")
        .help(panel.expanded ? "Compact view (⌘E)" : "Expand panel (⌘E)")
    }

    private var compactAction: some View {
        Button {
            if canStop { stop() } else { submit() }
        } label: {
            Image(systemName: canStop ? "stop" : "play")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(canStop || !empty ? ink : compactIcon)
                .opacity(canStop || !empty ? 0.88 : 0.76)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!canStop && empty)
        .accessibilityLabel(canStop ? "Stop" : "Start")
        .help(canStop ? "Stop speech and Auto-read (Esc)" : "Start speaking (Return)")
    }

    private var compact: some View {
        let bar = RoundedRectangle(cornerRadius: 19, style: .continuous)
        return HStack(spacing: 0) {
            disclosure
            HStack(spacing: 4) {
                TextField("", text: $reply, prompt: Text(reader.enabled ? reader.state : "Type text…").foregroundColor(
                    dark ? Color(rgb: 0xAFB0B5) : Color(rgb: 0x73757C)))
                    .font(.system(size: 16)).foregroundStyle(ink).tint(accent)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Spoken reply")
                    .focused($editing)
                    .onSubmit(submit)
                    .padding(.leading, 10)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = true }
                if reader.enabled && !empty && !speech.speaking {
                    Button(action: stop) {
                        Image(systemName: "text.viewfinder").font(.system(size: 15, weight: .medium))
                            .frame(width: 28, height: 38).contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).foregroundStyle(accent)
                    .accessibilityLabel("Turn off Auto-read").help("Turn off Auto-read")
                }
                compactAction
            }
            .overlay(alignment: .topLeading) { statusDot }
        }
        .padding(.horizontal, 5)
        .frame(width: PanelLayout.bar.width, height: PanelLayout.bar.height)
        .background {
            bar.fill(dark ? Color(rgb: 0x292A2D) : Color(rgb: 0xFAFAFB))
                .overlay(bar.strokeBorder((dark ? Color.white : .black).opacity(0.10), lineWidth: 0.75))
                .shadow(color: .black.opacity(dark ? 0.22 : 0.10), radius: 5, y: 2)
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
        }
        .frame(width: PanelLayout.compact.width, height: PanelLayout.compact.height)
        .onAppear { DispatchQueue.main.async { editing = true } }
        .onDisappear { editing = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            BubbleMark()
                .stroke(accent, style: StrokeStyle(lineWidth: 2.15, lineCap: .round, lineJoin: .round))
                .frame(width: 30, height: 30).accessibilityHidden(true)
            Text("DiveSpeak").font(.system(size: 19, weight: .semibold)).tracking(-0.45)
            Spacer()
            HStack(spacing: 6) {
                statusDot.accessibilityHidden(true)
                Text(reader.enabled && !speech.speaking ? reader.state : speech.status).font(.system(size: 13, weight: .medium))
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
                ReplyEditor(text: $reply, submit: submit, stop: { if speech.speaking || reader.enabled { stop() } })
                if reply.isEmpty {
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
        if voiceID == Kokoro.voiceID { return "Kokoro · Heart (US)" }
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
                    Text("Kokoro · Heart (US)").tag(Kokoro.voiceID)
                    Divider()
                    ForEach(Self.voices, id: \.identifier) { voice in
                        Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }.help("Heart uses local CPU speech for English and an installed Mandarin voice for Chinese. Auto selects a Mac voice by language.")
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
        Group {
            if panel.expanded {
                expanded
                    .background(wash, in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19)
                        .strokeBorder(line, lineWidth: 1).allowsHitTesting(false))
            } else {
                compact
            }
        }
        .foregroundStyle(ink)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if voiceID != Kokoro.voiceID && !Self.voices.contains(where: { $0.identifier == voiceID }) { voiceID = "" }
            speech.selectVoice(voiceID)
        }
        .onChange(of: voiceID) { _, value in reader.stop(); speech.selectVoice(value) }
        .onChange(of: speech.speaking) { _, speaking in
            if !speaking {
                if speech.problem != nil, empty, let submitted { reply = submitted }
                submitted = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if !panel.expanded, (note.object as? NSWindow)?.title == "DiveSpeak" { editing = true }
        }
        .onExitCommand { if speech.speaking || reader.enabled { stop() } }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.64 : 1)
    }
}


private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private struct BubbleMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 7, y: 23))
        p.addCurve(to: CGPoint(x: 15, y: 2), control1: CGPoint(x: -4, y: 17), control2: CGPoint(x: 1, y: 2))
        p.addCurve(to: CGPoint(x: 15, y: 25), control1: CGPoint(x: 33, y: 2), control2: CGPoint(x: 33, y: 25))
        p.addLine(to: CGPoint(x: 13, y: 25))
        p.addLine(to: CGPoint(x: 6, y: 29))
        p.closeSubpath()
        for (x, h) in [(9.0, 4.0), (13, 11), (17, 7.5), (21, 3)] {
            p.move(to: CGPoint(x: x, y: 13.5 - h / 2))
            p.addLine(to: CGPoint(x: x, y: 13.5 + h / 2))
        }
        return p
    }
}
