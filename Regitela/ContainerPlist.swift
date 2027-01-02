import Foundation

enum ContainerPlistError: LocalizedError {
    case noAccess(Int64)
    case notADictionary

    var errorDescription: String? {
        switch self {
        case .noAccess(let handle) where handle == gestaltHotdogFailed:
            return String(localized: "Couldn't open the App Group folder that the MobileGestalt route needs. See the Log tab.")
        case .noAccess(let handle) where handle == gestaltRaceLost:
            return String(localized: "Couldn't reach the MobileGestalt cache this time. This route depends on timing, so tap Refresh to try again.")
        case .noAccess(let handle):
            return "Couldn't get access to the container (handle \(handle))."
        case .notADictionary:
            return "The plist isn't a dictionary."
        }
    }
}

struct ContainerPlist {
    let container: String
    let relativePath: String

    var path: String { container + "/" + relativePath }

    func withAccess<T>(_ body: () throws -> T) throws -> T {
        let handle = issueSandboxExtension(for: container)
        guard handle > 0 else { throw ContainerPlistError.noAccess(handle) }
        defer { releaseSandboxExtension(handle) }
        print("extension class: \(worse_query_last_extension_class() ?? "unknown")")
        return try body()
    }

    func read() throws -> ([String: Any], PropertyListSerialization.PropertyListFormat) {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        var format = PropertyListSerialization.PropertyListFormat.binary
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        guard let dict = object as? [String: Any] else { throw ContainerPlistError.notADictionary }
        return (dict, format)
    }

    // In place: an atomic write would also need write access to the directory
    func write(_ dict: [String: Any], format: PropertyListSerialization.PropertyListFormat) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)
        try writeData(data)
    }

    // Raw bytes, in place for the same reason as write(_:format:). Loops on short
    // writes and syncs, so a later read-back sees the whole file.
    func writeData(_ data: Data) throws {
        let fd = open(path, O_WRONLY | O_TRUNC)
        if fd < 0 { throw posixError("open") }
        defer { close(fd) }

        try data.withUnsafeBytes { buffer in
            guard var base = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = Darwin.write(fd, base, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw posixError("write")
                }
                if written == 0 { errno = EIO; throw posixError("write") }
                base += written
                remaining -= written
            }
        }
        fsync(fd)
    }

    // iOS rebuilds some files (the call recording tones) at boot and overwrites the change.
    // UF_IMMUTABLE stops that. Call inside withAccess: the grant also permits chflags.
    var isLocked: Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return st.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    func setLocked(_ locked: Bool) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else { throw posixError("lstat") }
        let wanted = locked ? (st.st_flags | UInt32(UF_IMMUTABLE))
                            : (st.st_flags & ~UInt32(UF_IMMUTABLE))
        if wanted == st.st_flags { return }
        if chflags(path, wanted) != 0 { throw posixError("chflags") }
    }

    private func posixError(_ syscall: String) -> NSError {
        let code = errno
        let name = String(cString: strerror(code))
        return NSError(domain: "worse_query.posix", code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(syscall)() failed: \(name) (errno \(code))"
        ])
    }

    func readData() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    func diagnostics() -> String {
        func describe(_ path: String) -> String {
            var st = stat()
            let name = (path as NSString).lastPathComponent
            guard lstat(path, &st) == 0 else { return "\(name): stat failed (errno \(errno))" }
            let flags = String(st.st_flags, radix: 16)
            return "\(name): uid \(st.st_uid) gid \(st.st_gid) mode \(String(st.st_mode & 0o7777, radix: 8)) flags 0x\(flags)"
        }
        return [describe(path),
                describe((path as NSString).deletingLastPathComponent),
                "app uid \(getuid()) gid \(getgid())",
                "extension class: \(worse_query_last_extension_class() ?? "unknown")"].joined(separator: "\n")
    }
}

func describeError(_ error: Error) -> String {
    let nsError = error as NSError
    var text = "\(nsError.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
        text += " [\(underlying.domain) \(underlying.code)]"
    }
    return text
}
