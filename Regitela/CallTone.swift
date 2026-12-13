import SwiftUI
import AVFoundation
import CryptoKit

// Call recording disclosure tones: iOS plays these when call recording starts and stops,
// so the other party hears that the call is being recorded. Silencing them can matter
// legally where every party must be told or must agree; the view says so before writing.
//
// Idea, file list and the read-back check follow AirBeep (LinkPass888, GPL-3.0) and
// AirliftSilence (YiHoooong, MIT). The files are reached through Regitela's own
// issueSandboxExtension (worse_query on iOS 27.0-27.2.x), not through hotd0g.

// roothide shadows /var/mobile with a sparse home, so resolvedMobilePath points at the
// real tree (under /rootfs there, the plain path elsewhere).
let callToneDirectory = resolvedMobilePath("/private/var/mobile/Library/CallServices/Greetings/default")

struct CallTone {
    let name: String
    // Not shipped on every iOS release; skipped when absent
    let optional: Bool

    var file: ContainerPlist { ContainerPlist(container: callToneDirectory, relativePath: name) }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    static let all = [
        CallTone(name: "StartDisclosureWithTone.m4a", optional: false),
        CallTone(name: "StartDisclosure.caf", optional: true),
        CallTone(name: "StopDisclosure.caf", optional: false),
    ]
}

enum CallToneSupport {
    // worse_query was fixed in iOS 27.3, and on iOS 26 it hasn't been checked for this
    // path (the 26.0.x kernel backend only claims two SystemGroup containers). A jailbreak
    // or the iOS 17/18 kernel unlock reaches every path.
    static var isAvailable: Bool {
        if isUnsandboxed {
            return FileManager.default.fileExists(atPath: callToneDirectory + "/StopDisclosure.caf")
        }
        // Sandboxed: hotd0g reaches CallServices on iOS 15.0-27.3. Call recording
        // itself ships from iOS 18.1, so there is nothing to silence below that.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion == 27 { return version.minorVersion <= 3 }
        return version.majorVersion >= 18 && version.majorVersion <= 26
    }
}

enum CallToneError: LocalizedError {
    case missing(String)
    case noBackup(String)
    case verifyFailed(String)
    case writeFailed(String, String)
    case notAudio(String)

    var errorDescription: String? {
        switch self {
        case .missing(let name):
            return String(localized: "\(name) is missing.")
        case .noBackup(let name):
            return String(localized: "There is no backup of \(name). Changing the system language once makes iOS rebuild the original tones.")
        case .verifyFailed(let name):
            return String(localized: "\(name) didn't match after writing.")
        case .writeFailed(let name, let detail):
            return String(localized: "Couldn't write \(name): \(detail)")
        case .notAudio(let name):
            return String(localized: "\(name) couldn't be read as audio.")
        }
    }
}

enum CallToneState {
    case original, silenced, partial
}

// MARK: - Silent audio

enum SilentAudio {
    // About two steps of 16-bit audio; AAC of digital silence decodes to exact zeros
    static let threshold: Float = 2.0 / 32768

    private static func withTemporaryFile<T>(_ data: Data?, fileExtension: String, _ body: (URL) throws -> T) throws -> T {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("calltone-\(UUID().uuidString).\(fileExtension)")
        if let data { try data.write(to: url) }
        defer { try? FileManager.default.removeItem(at: url) }
        return try body(url)
    }

    // Loudest sample in the file, decoded to float
    static func peak(of data: Data, fileExtension: String) throws -> Float {
        try withTemporaryFile(data, fileExtension: fileExtension) { url in
            let file = try AVAudioFile(forReading: url)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
                throw CallToneError.notAudio(url.lastPathComponent)
            }
            var peak: Float = 0
            while file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
                for channel in 0..<Int(file.processingFormat.channelCount) {
                    let samples = channels[channel]
                    for index in 0..<Int(buffer.frameLength) {
                        peak = max(peak, abs(samples[index]))
                    }
                }
            }
            return peak
        }
    }

    // Silence with the original's container, sample rate, channel count and length.
    // A linear PCM CAF is zeroed in place, so even its byte size stays the same.
    // Anything else is re-encoded from silence with the original's settings; a CAF whose
    // encoder isn't available here (Opus, for example) falls back to 16-bit PCM.
    static func makeSilence(like original: Data, fileExtension: String) throws -> Data {
        if fileExtension == "caf", let zeroed = CAFSilence.zeroedPCM(original) {
            print("calltone: zeroed PCM samples in place (\(zeroed.count) bytes)")
            return zeroed
        }

        let (frames, format, settings) = try withTemporaryFile(original, fileExtension: fileExtension) { url in
            let file = try AVAudioFile(forReading: url)
            return (file.length, file.processingFormat, file.fileFormat.settings)
        }

        let silent: Data
        do {
            silent = try render(frames: frames, format: format, settings: settings, fileExtension: fileExtension)
        } catch let error where fileExtension == "caf" {
            print("calltone: CAF encoder unavailable (\(describeError(error))), using 16-bit PCM")
            let pcm16: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            silent = try render(frames: frames, format: format, settings: pcm16, fileExtension: fileExtension)
        }

        let written = try withTemporaryFile(silent, fileExtension: fileExtension) { try AVAudioFile(forReading: $0).length }
        print("calltone: built \(fileExtension) silence, \(written) of \(frames) frames at \(format.sampleRate) Hz")
        return silent
    }

    private static func render(frames: AVAudioFramePosition, format: AVAudioFormat,
                               settings: [String: Any], fileExtension: String) throws -> Data {
        try withTemporaryFile(nil, fileExtension: fileExtension) { url in
            // The file is finished when `output` is released at the end of this scope
            do {
                let output = try AVAudioFile(forWriting: url, settings: settings,
                                             commonFormat: .pcmFormatFloat32, interleaved: false)
                let chunk: AVAudioFrameCount = 4096
                guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: chunk),
                      let channels = buffer.floatChannelData else {
                    throw CallToneError.notAudio(url.lastPathComponent)
                }
                var remaining = frames
                while remaining > 0 {
                    let count = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
                    buffer.frameLength = count
                    for channel in 0..<Int(output.processingFormat.channelCount) {
                        channels[channel].update(repeating: 0, count: Int(count))
                    }
                    try output.write(from: buffer)
                    remaining -= AVAudioFramePosition(count)
                }
            }
            return try Data(contentsOf: url)
        }
    }
}

// Minimal CAF reader: finds 'desc' and 'data' and zeroes linear PCM samples.
// CAF integer PCM is always signed, so zero bytes are silence for integer and float.
enum CAFSilence {
    static func zeroedPCM(_ data: Data) -> Data? {
        var bytes = [UInt8](data)
        guard bytes.count >= 8, String(decoding: bytes[0..<4], as: UTF8.self) == "caff" else { return nil }

        func fourCC(_ offset: Int) -> String { String(decoding: bytes[offset..<offset + 4], as: UTF8.self) }
        func int64(_ offset: Int) -> Int64 {
            Int64(bitPattern: bytes[offset..<offset + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        }

        var isPCM = false
        var offset = 8
        while offset + 12 <= bytes.count {
            let type = fourCC(offset)
            let size = int64(offset + 4)
            let body = offset + 12
            switch type {
            case "desc":
                // mSampleRate (8), then mFormatID
                guard body + 32 <= bytes.count else { return nil }
                isPCM = fourCC(body + 8) == "lpcm"
            case "data":
                guard isPCM else { return nil }
                let start = body + 4 // mEditCount
                let end = size < 0 ? bytes.count : min(bytes.count, body + Int(size))
                guard start <= end else { return nil }
                for index in start..<end { bytes[index] = 0 }
                return Data(bytes)
            default:
                break
            }
            guard size >= 0 else { return nil }
            offset = body + Int(size)
        }
        return nil
    }
}

// MARK: - Backup, write and verify

enum CallToneManager {
    // Hashes of the silence this app wrote, so the state is known without decoding
    private static let silencedHashesKey = "CallToneSilencedHashes"

    static var backupDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CallToneBackups", isDirectory: true)
    }

    static func backupURL(for tone: CallTone) -> URL {
        backupDirectory.appendingPathComponent(tone.name)
    }

    static var hasBackup: Bool {
        CallTone.all.filter { !$0.optional }.allSatisfy {
            FileManager.default.fileExists(atPath: backupURL(for: $0).path)
        }
    }

    // One extension for the folder covers every tone, as Supervised Mode does for its plist
    private static func withAccess<T>(_ body: () throws -> T) throws -> T {
        try CallTone.all[0].file.withAccess(body)
    }

    // MARK: Reading

    private static func readTones() throws -> [String: Data] {
        var tones: [String: Data] = [:]
        for tone in CallTone.all {
            guard FileManager.default.fileExists(atPath: tone.file.path) else {
                if tone.optional { continue }
                throw CallToneError.missing(tone.name)
            }
            tones[tone.name] = try tone.file.readData()
        }
        return tones
    }

    private static func isSilent(_ data: Data, name: String) throws -> Bool {
        let hashes = UserDefaults.standard.dictionary(forKey: silencedHashesKey) as? [String: String] ?? [:]
        if hashes[name] == sha256(data) { return true }
        return try SilentAudio.peak(of: data, fileExtension: (name as NSString).pathExtension) <= SilentAudio.threshold
    }

    private static func state(of tones: [String: Data]) throws -> CallToneState {
        var silent = 0
        for (name, data) in tones {
            if try isSilent(data, name: name) { silent += 1 }
        }
        if silent == 0 { return .original }
        return silent == tones.count ? .silenced : .partial
    }

    static func readState() throws -> CallToneState {
        try withAccess { try state(of: readTones()) }
    }

    // MARK: Changing

    static func silence() throws -> String {
        try withAccess {
            let current = try readTones()
            let present = CallTone.all.filter { current[$0.name] != nil }
            if try state(of: current) == .silenced {
                // Already silent; make sure it's locked so a reboot keeps it that way.
                let locked = lock(present)
                return locked
                    ? String(localized: "The recording tones are already silent and locked.")
                    : String(localized: "The recording tones are already silent.")
            }

            try saveBackup(current)

            // Build every silence first, so an encoder failure changes nothing
            var targets: [String: Data] = [:]
            for tone in CallTone.all {
                guard let original = current[tone.name], try !isSilent(original, name: tone.name) else { continue }
                targets[tone.name] = try SilentAudio.makeSilence(like: original, fileExtension: tone.fileExtension)
            }

            try writeVerified(targets, rollback: current)

            var hashes = UserDefaults.standard.dictionary(forKey: silencedHashesKey) as? [String: String] ?? [:]
            for (name, data) in targets { hashes[name] = sha256(data) }
            UserDefaults.standard.set(hashes, forKey: silencedHashesKey)

            // Lock the silenced tones: iOS rebuilds them at boot otherwise.
            let locked = lock(present)
            return locked
                ? String(localized: "Silenced the recording tones and locked them so a restart keeps them silent. The originals are backed up.")
                : String(localized: "Silenced the recording tones. The originals are backed up. Couldn't lock them, so iOS may rebuild them after a restart.")
        }
    }

    // UF_IMMUTABLE on each tone, best-effort; returns whether every one was locked.
    @discardableResult
    private static func lock(_ tones: [CallTone]) -> Bool {
        var allLocked = true
        for tone in tones {
            do { try tone.file.setLocked(true) }
            catch {
                allLocked = false
                print("calltone: couldn't lock \(tone.name): \(describeError(error))")
            }
        }
        return allLocked
    }

    static func restore() throws -> String {
        try withAccess {
            let current = try readTones()
            var targets: [String: Data] = [:]
            for tone in CallTone.all {
                // Only silent tones are put back: a tone that is not silent may be a newer
                // original that iOS rebuilt after an update or a language change.
                guard let now = current[tone.name], try isSilent(now, name: tone.name) else { continue }
                guard let backup = try? Data(contentsOf: backupURL(for: tone)), !backup.isEmpty else {
                    throw CallToneError.noBackup(tone.name)
                }
                targets[tone.name] = backup
            }
            if targets.isEmpty {
                return String(localized: "The original recording tones are already in place.")
            }

            try writeVerified(targets, rollback: current)
            // Back to stock: unlock every tone so iOS manages them normally again.
            for tone in CallTone.all where FileManager.default.fileExists(atPath: tone.file.path) {
                try? tone.file.setLocked(false)
            }
            UserDefaults.standard.removeObject(forKey: silencedHashesKey)
            return String(localized: "Restored the original recording tones.")
        }
    }

    // The tone in place is the newest original, so it replaces the backup; the previous
    // backup is kept once as .prev. Silence is never saved as an original.
    private static func saveBackup(_ current: [String: Data]) throws {
        let files = FileManager.default
        try files.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        for tone in CallTone.all {
            guard let data = current[tone.name], try !isSilent(data, name: tone.name) else { continue }
            let url = backupURL(for: tone)
            if let saved = try? Data(contentsOf: url), saved == data { continue }
            if files.fileExists(atPath: url.path) {
                let previous = url.appendingPathExtension("prev")
                try? files.removeItem(at: previous)
                try files.moveItem(at: url, to: previous)
            }
            try data.write(to: url, options: .atomic)
            print("calltone: backed up \(tone.name) (\(data.count) bytes)")
        }
        let manifest: [String: Any] = [
            "build": osBuild() ?? "unknown",
            "language": Locale.preferredLanguages.first ?? "unknown",
            "date": Date(),
        ]
        (manifest as NSDictionary).write(to: backupDirectory.appendingPathComponent("manifest.plist"), atomically: true)
    }

    // In place (the folder isn't writable), then read back. On any failure the files
    // written so far are put back as they were.
    private static func writeVerified(_ targets: [String: Data], rollback: [String: Data]) throws {
        // open(O_TRUNC) truncates on open, so a tone is modified before writeData returns;
        // track it from that point so a mid-write failure is rolled back too.
        var touched: [CallTone] = []
        do {
            for tone in CallTone.all {
                guard let data = targets[tone.name] else { continue }
                touched.append(tone)
                try? tone.file.setLocked(false) // clear immutable so O_TRUNC can reopen it
                do {
                    try tone.file.writeData(data)
                } catch {
                    throw CallToneError.writeFailed(tone.name, describeError(error) + "\n" + tone.file.diagnostics())
                }
                print("calltone: wrote \(tone.name) (\(data.count) bytes)")
            }
            for tone in touched {
                guard try tone.file.readData() == targets[tone.name] else {
                    throw CallToneError.verifyFailed(tone.name)
                }
            }
        } catch {
            for tone in touched {
                if let original = rollback[tone.name] {
                    try? tone.file.setLocked(false)
                    try? tone.file.writeData(original)
                    print("calltone: rolled back \(tone.name)")
                }
            }
            throw error
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func osBuild() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}

// MARK: - View

struct CallToneView: View {
    private enum Mode { case unknown, on, off, partial }

    @State private var mode: Mode = .unknown
    @State private var status: String?
    @State private var failed = false
    @State private var hasBackup = CallToneManager.hasBackup
    @State private var confirming = false
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                Text("This removes the sound that tells the other person a call is being recorded. Some places require everyone on the call to be told, or to agree. Use it only where that's allowed.")
                    .font(.callout)
            } header: {
                Label("Before You Use", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Section {
                LabeledContent("Recording Tones", value: modeText)
                LabeledContent("Backup", value: hasBackup ? String(localized: "Saved") : String(localized: "None"))
            } footer: {
                Text(callToneDirectory)
                    .font(.caption)
            }

            Section {
                Button("Silence") { confirming = true }
                    .disabled(busy || mode == .on || mode == .unknown)
                Button("Restore Original", role: .destructive) { restore() }
                    .disabled(busy || mode == .off || mode == .unknown)
                Button("Refresh") { refresh() }
                    .disabled(busy)
            } footer: {
                Text("The original tones are backed up to this app's Documents folder before they are replaced, and every write is read back to check it. The silenced tones are locked so iOS can't rebuild them on a restart; an iOS update or a language change can still put the originals back, so silence them again if so.")
                    .font(.caption)
            }

            if let status {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(failed ? .red : .secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Call Recording Tone")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Silence the recording tones?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Silence") { silence() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The other person won't hear that the call is being recorded.")
        }
        .onAppear(perform: refresh)
    }

    private var modeText: String {
        switch mode {
        case .unknown: return String(localized: "Unknown")
        case .on: return String(localized: "Silenced")
        case .off: return String(localized: "Original")
        case .partial: return String(localized: "Partly silenced")
        }
    }

    private func report(_ message: String, failed: Bool) {
        status = message
        self.failed = failed
        print("calltone: " + message)
    }

    private func apply(_ state: CallToneState) {
        switch state {
        case .original: mode = .off
        case .silenced: mode = .on
        case .partial: mode = .partial
        }
    }

    // The hotd0g route blocks on XPC round trips, so the work runs off the main thread.
    private func refresh() {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let backup = CallToneManager.hasBackup
            let result = Result { try CallToneManager.readState() }
            DispatchQueue.main.async {
                hasBackup = backup
                switch result {
                case .success(let state): apply(state); status = nil
                case .failure(let error):
                    mode = .unknown
                    report(String(localized: "Failed to read: \(describeError(error))"), failed: true)
                }
                busy = false
            }
        }
    }

    private func silence() {
        runChange({ try CallToneManager.silence() }) {
            String(localized: "Failed to silence: \($0)")
        }
    }

    private func restore() {
        runChange({ try CallToneManager.restore() }) {
            String(localized: "Failed to restore: \($0)")
        }
    }

    private func runChange(_ action: @escaping () throws -> String,
                           failure: @escaping (String) -> String) {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let message: String
            let failed: Bool
            do { message = try action(); failed = false }
            catch { message = failure(error.localizedDescription); failed = true }
            let state = try? CallToneManager.readState()
            let backup = CallToneManager.hasBackup
            DispatchQueue.main.async {
                report(message, failed: failed)
                if let state { apply(state) }
                hasBackup = backup
                busy = false
            }
        }
    }
}
