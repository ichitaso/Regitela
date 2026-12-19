import SwiftUI

// MARK: - Parsing

nonisolated struct MachOSlice: Identifiable, Sendable {
    let id = UUID()
    var cpu = ""
    var fileType = ""
    var flags: [String] = []
    var uuid: String?
    var platform: String?
    var minOS: String?
    var sdk: String?
    var encrypted: Bool?
    var installName: String?
    var libraries: [(path: String, version: String, kind: String?)] = []
    var rpaths: [String] = []
    var segments: [(name: String, vmSize: UInt64)] = []
    var signature: MachOSignature?
}

nonisolated struct MachOSignature: Sendable {
    var identifier: String?
    var teamID: String?
    var adhoc = false
    var hasCMS = false
    var entitlements: String?
}

nonisolated enum MachOParser {
    static func isMachO(_ head: Data) -> Bool {
        guard head.count >= 8 else { return false }
        let magic = Reader(data: head).u32le(0)
        if magic == 0xFEED_FACF || magic == 0xFEED_FACE { return true }
        // Java class files share 0xCAFEBABE; their version field is much larger than an arch count
        let fat = Reader(data: head).u32be(0)
        return (fat == 0xCAFE_BABE || fat == 0xCAFE_BABF) && (1...40).contains(Reader(data: head).u32be(4) ?? 0)
    }

    static func parse(_ data: Data) -> [MachOSlice]? {
        let reader = Reader(data: data)
        guard let fat = reader.u32be(0) else { return nil }
        if fat == 0xCAFE_BABE || fat == 0xCAFE_BABF {
            let is64 = fat == 0xCAFE_BABF
            guard let count = reader.u32be(4), count <= 40 else { return nil }
            var slices: [MachOSlice] = []
            for index in 0..<Int(count) {
                let entry = 8 + index * (is64 ? 32 : 20)
                let offset = is64 ? reader.u64be(entry + 8) : reader.u32be(entry + 8).map(UInt64.init)
                let size = is64 ? reader.u64be(entry + 16) : reader.u32be(entry + 12).map(UInt64.init)
                guard let offset, let size, offset + size <= UInt64(data.count),
                      let slice = parseThin(Reader(data: data, base: Int(offset))) else { continue }
                slices.append(slice)
            }
            return slices.isEmpty ? nil : slices
        }
        return parseThin(reader).map { [$0] }
    }

    private static func parseThin(_ r: Reader) -> MachOSlice? {
        guard let magic = r.u32le(0), magic == 0xFEED_FACF || magic == 0xFEED_FACE,
              let cpuType = r.u32le(4), let cpuSubtype = r.u32le(8), let fileType = r.u32le(12),
              let ncmds = r.u32le(16), let flags = r.u32le(24) else { return nil }
        var slice = MachOSlice()
        slice.cpu = cpuName(cpuType, cpuSubtype)
        slice.fileType = fileTypeName(fileType)
        slice.flags = flagNames(flags)

        var offset = magic == 0xFEED_FACF ? 32 : 28
        for _ in 0..<min(ncmds, 10000) {
            guard let cmd = r.u32le(offset), let size = r.u32le(offset + 4), size >= 8 else { break }
            switch cmd {
            case 0x19, 0x1: // LC_SEGMENT_64, LC_SEGMENT
                let is64 = cmd == 0x19
                let name = r.string(offset + 8, max: 16) ?? ""
                let vmSize = is64 ? r.u64le(offset + 32) : r.u32le(offset + 28).map(UInt64.init)
                slice.segments.append((name, vmSize ?? 0))
            case 0xC, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023, 0xD:
                guard let nameOffset = r.u32le(offset + 8),
                      let path = r.string(offset + Int(nameOffset), max: Int(size) - Int(nameOffset)) else { break }
                if cmd == 0xD {
                    slice.installName = path
                } else {
                    let kind: String? = switch cmd {
                    case 0x8000_0018: "weak"
                    case 0x8000_001F: "re-export"
                    case 0x20: "lazy"
                    case 0x8000_0023: "upward"
                    default: nil
                    }
                    slice.libraries.append((path, version(r.u32le(offset + 16) ?? 0), kind))
                }
            case 0x8000_001C: // LC_RPATH
                if let pathOffset = r.u32le(offset + 8),
                   let path = r.string(offset + Int(pathOffset), max: Int(size) - Int(pathOffset)) {
                    slice.rpaths.append(path)
                }
            case 0x1B: // LC_UUID
                if let bytes = r.bytes(offset + 8, 16) {
                    let hex = bytes.map { String(format: "%02X", $0) }.joined()
                    slice.uuid = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { range in
                        String(hex[hex.index(hex.startIndex, offsetBy: range.lowerBound)..<hex.index(hex.startIndex, offsetBy: range.upperBound)])
                    }.joined(separator: "-")
                }
            case 0x32: // LC_BUILD_VERSION
                slice.platform = r.u32le(offset + 8).map(platformName)
                slice.minOS = r.u32le(offset + 12).map(version)
                slice.sdk = r.u32le(offset + 16).map(version)
            case 0x25, 0x24, 0x2F, 0x30: // LC_VERSION_MIN_*
                if slice.platform == nil {
                    slice.platform = [0x25: "iOS", 0x24: "macOS", 0x2F: "tvOS", 0x30: "watchOS"][cmd]
                    slice.minOS = r.u32le(offset + 8).map(version)
                    slice.sdk = r.u32le(offset + 12).map(version)
                }
            case 0x21, 0x2C: // LC_ENCRYPTION_INFO(_64)
                slice.encrypted = (r.u32le(offset + 16) ?? 0) != 0
            case 0x1D: // LC_CODE_SIGNATURE
                if let dataOffset = r.u32le(offset + 8), let dataSize = r.u32le(offset + 12) {
                    slice.signature = parseSignature(r, at: Int(dataOffset), size: Int(dataSize))
                }
            default:
                break
            }
            offset += Int(size)
        }
        return slice
    }

    private static func parseSignature(_ r: Reader, at start: Int, size: Int) -> MachOSignature? {
        guard r.u32be(start) == 0xFADE_0CC0, let count = r.u32be(start + 8) else { return nil }
        var signature = MachOSignature()
        for index in 0..<Int(min(count, 64)) {
            guard let type = r.u32be(start + 12 + index * 8),
                  let blobOffset = r.u32be(start + 16 + index * 8), Int(blobOffset) < size else { continue }
            let blob = start + Int(blobOffset)
            guard let magic = r.u32be(blob), let length = r.u32be(blob + 4) else { continue }
            switch (type, magic) {
            case (0, 0xFADE_0C02): // CodeDirectory
                let version = r.u32be(blob + 8) ?? 0
                signature.adhoc = ((r.u32be(blob + 12) ?? 0) & 0x2) != 0
                if let identOffset = r.u32be(blob + 20) {
                    signature.identifier = r.string(blob + Int(identOffset), max: Int(length))
                }
                if version >= 0x20200, let teamOffset = r.u32be(blob + 48), teamOffset != 0 {
                    signature.teamID = r.string(blob + Int(teamOffset), max: Int(length))
                }
            case (5, 0xFADE_7171): // XML entitlements
                if length > 8, let bytes = r.bytes(blob + 8, Int(length) - 8) {
                    signature.entitlements = String(decoding: bytes, as: UTF8.self)
                }
            case (0x10000, 0xFADE_0B01): // CMS wrapper; an ad hoc signature leaves it empty
                signature.hasCMS = length > 8
            default:
                break
            }
        }
        return signature
    }

    private static func version(_ value: UInt32) -> String {
        let patch = value & 0xFF
        let base = "\(value >> 16).\((value >> 8) & 0xFF)"
        return patch == 0 ? base : base + ".\(patch)"
    }

    private static func cpuName(_ type: UInt32, _ subtype: UInt32) -> String {
        switch type {
        case 0x0100_000C:
            switch subtype & 0xFF {
            case 2: return "arm64e"
            default: return "arm64"
            }
        case 0x0200_000C: return "arm64_32"
        case 12: return "armv7"
        case 0x0100_0007: return "x86_64"
        case 7: return "i386"
        default: return String(format: "0x%X", type)
        }
    }

    private static func fileTypeName(_ type: UInt32) -> String {
        switch type {
        case 1: return String(localized: "Object")
        case 2: return String(localized: "Executable")
        case 6, 9: return String(localized: "Dynamic Library")
        case 7: return String(localized: "Dynamic Linker")
        case 8: return String(localized: "Bundle")
        case 0xA: return String(localized: "Debug Symbols")
        case 0xB: return String(localized: "Kernel Extension")
        default: return String(format: "0x%X", type)
        }
    }

    private static func flagNames(_ flags: UInt32) -> [String] {
        let names: [(UInt32, String)] = [
            (0x1, "NOUNDEFS"), (0x4, "DYLDLINK"), (0x80, "TWOLEVEL"), (0x8000, "WEAK_DEFINES"),
            (0x10000, "BINDS_TO_WEAK"), (0x200000, "PIE"), (0x800000, "HAS_TLV_DESCRIPTORS"),
            (0x100_0000, "NO_HEAP_EXECUTION"), (0x200_0000, "APP_EXTENSION_SAFE"), (0x8000_0000, "DYLIB_IN_CACHE"),
        ]
        return names.filter { flags & $0.0 != 0 }.map(\.1)
    }

    private static func platformName(_ value: UInt32) -> String {
        let names = [1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 5: "bridgeOS", 6: "Mac Catalyst",
                     7: "iOS Simulator", 8: "tvOS Simulator", 9: "watchOS Simulator", 10: "DriverKit",
                     11: "visionOS", 12: "visionOS Simulator"]
        return names[Int(value)] ?? "\(value)"
    }

    // Bounds-checked reads relative to a slice
    struct Reader {
        let data: Data
        var base = 0

        func bytes(_ offset: Int, _ count: Int) -> Data? {
            let start = base + offset
            guard offset >= 0, count >= 0, start + count <= data.count else { return nil }
            let from = data.startIndex + start
            return data[from..<from + count]
        }

        func u32le(_ offset: Int) -> UInt32? {
            bytes(offset, 4).map { $0.reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        }

        func u64le(_ offset: Int) -> UInt64? {
            bytes(offset, 8).map { $0.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        }

        func u32be(_ offset: Int) -> UInt32? {
            bytes(offset, 4).map { $0.reduce(0) { $0 << 8 | UInt32($1) } }
        }

        func u64be(_ offset: Int) -> UInt64? {
            bytes(offset, 8).map { $0.reduce(0) { $0 << 8 | UInt64($1) } }
        }

        func string(_ offset: Int, max: Int) -> String? {
            guard max > 0, let raw = bytes(offset, min(max, data.count - base - offset)) else { return nil }
            let text = raw.prefix { $0 != 0 }
            return String(decoding: text, as: UTF8.self)
        }
    }
}

// MARK: - View

struct MachOView: View {
    let url: URL

    @State private var slices: [MachOSlice]?
    @State private var error: String?

    var body: some View {
        Group {
            if let slices {
                if slices.count == 1 {
                    MachOSliceView(slice: slices[0])
                } else {
                    List {
                        Section("Architectures") {
                            ForEach(slices) { slice in
                                NavigationLink(slice.cpu) {
                                    MachOSliceView(slice: slice)
                                        .navigationTitle(slice.cpu)
                                        .navigationBarTitleDisplayMode(.inline)
                                }
                            }
                        }
                    }
                }
            } else if let error {
                ContentUnavailableView("Not a Mach-O File", systemImage: "cpu", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task {
            guard slices == nil, error == nil else { return }
            let url = self.url
            let result = await Task.detached { () -> Result<[MachOSlice]?, Error> in
                Result { MachOParser.parse(try Data(contentsOf: url, options: .alwaysMapped)) }
            }.value
            switch result {
            case .success(let parsed?): slices = parsed
            case .success(nil): error = String(localized: "The file has no Mach-O header.")
            case .failure(let failure): error = describeError(failure)
            }
        }
    }
}

private struct MachOSliceView: View {
    let slice: MachOSlice

    var body: some View {
        List {
            Section {
                row("CPU", slice.cpu)
                row("File Type", slice.fileType)
                if let platform = slice.platform { row("Platform", platform) }
                if let minOS = slice.minOS { row("Minimum OS", minOS) }
                if let sdk = slice.sdk { row("SDK", sdk) }
                if let encrypted = slice.encrypted {
                    row("Encrypted", encrypted ? String(localized: "Yes") : String(localized: "No"))
                }
                if let uuid = slice.uuid { row("UUID", uuid) }
                if !slice.flags.isEmpty { row("Flags", slice.flags.joined(separator: ", ")) }
            }

            if let installName = slice.installName {
                Section("Install Name") {
                    copyable(installName)
                }
            }

            Section("Code Signature") {
                if let signature = slice.signature {
                    row("Signature", signature.hasCMS ? String(localized: "Certificate")
                        : signature.adhoc ? String(localized: "Ad Hoc") : String(localized: "None"))
                    if let identifier = signature.identifier { row("Identifier", identifier) }
                    if let team = signature.teamID { row("Team ID", team) }
                    if let entitlements = signature.entitlements {
                        NavigationLink("Entitlements") {
                            ScrollView {
                                Text(entitlements)
                                    .font(.system(.footnote, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                            }
                            .navigationTitle("Entitlements")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    ShareLink(item: entitlements)
                                }
                            }
                        }
                    }
                } else {
                    Text("Not signed")
                        .foregroundStyle(.secondary)
                }
            }

            if !slice.libraries.isEmpty {
                Section("Linked Libraries (\(slice.libraries.count))") {
                    ForEach(slice.libraries.indices, id: \.self) { index in
                        let library = slice.libraries[index]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library.path)
                                .font(.footnote)
                            Text([library.version, library.kind].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contextMenu { copyButton(library.path) }
                    }
                }
            }

            if !slice.rpaths.isEmpty {
                Section("Run Paths") {
                    ForEach(slice.rpaths, id: \.self) { copyable($0) }
                }
            }

            if !slice.segments.isEmpty {
                Section("Segments") {
                    ForEach(slice.segments.indices, id: \.self) { index in
                        let segment = slice.segments[index]
                        LabeledContent(segment.name,
                                       value: ByteCountFormatter.string(fromByteCount: Int64(segment.vmSize), countStyle: .memory))
                            .font(.footnote)
                    }
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title, value: value)
            .contextMenu { copyButton(value) }
    }

    private func copyable(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .contextMenu { copyButton(text) }
    }

    private func copyButton(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
        } label: {
            Label("Copy Value", systemImage: "doc.on.doc")
        }
    }
}
