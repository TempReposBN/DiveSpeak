import Foundation

/// Only the environment already configured for playback can be modified.
/// The UI obtains a folder selection and explicit install confirmation first.
struct MandarinSetup {
    let python: URL
    let resources: URL
    var folder: URL { python.deletingLastPathComponent().deletingLastPathComponent() }

    func accepts(_ selection: URL) -> Bool {
        selection.isFileURL && selection.standardizedFileURL.path == folder.standardizedFileURL.path
            && folder.lastPathComponent == ".venv"
            && python.deletingLastPathComponent().lastPathComponent == "bin"
            && python.lastPathComponent == "python"
    }

    struct Result {
        let success: Bool
        let message: String
    }

    func run(in selection: URL) -> Result {
        guard accepts(selection) else {
            return Result(success: false, message: "Choose only the configured .venv folder.")
        }
        let access = "DiveSpeak could not start Python in the selected .venv. Check folder access and the configured interpreter."
        let stages = [
            ("mandarin_setup.py", folder.path, access),
            ("kokoro_worker.py", "--prepare-zh", "Could not verify the official Xiaoxiao voice."),
            ("kokoro_worker.py", "--check-zh", "The offline CPU test failed. Check the local Kokoro model and English setup.")
        ]
        var messages: [String] = []
        for (script, argument, failure) in stages {
            let process = Process()
            let output = Pipe()
            process.executableURL = python
            process.arguments = ["-I", "-B", "-u", resources.appendingPathComponent(script).path, argument]
            process.currentDirectoryURL = resources
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardOutput = output
            do { try process.run() }
            catch { return Result(success: false, message: access) }
            let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (script == "mandarin_setup.py" ? 360 : 120),
                                              execute: timeout)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeout.cancel()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0, !text.isEmpty else {
                let detail = script == "mandarin_setup.py" && !text.isEmpty ? String(text.prefix(500)) : failure
                return Result(success: false, message: (messages + [detail]).joined(separator: "\n\n"))
            }
            messages.append(String(text.suffix(500)))
        }
        return Result(success: true, message: messages.joined(separator: "\n\n"))
    }
}
