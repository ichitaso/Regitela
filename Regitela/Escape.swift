import UIKit

let accessibleGroup: String? = worse_query_group()

// Installed from the rootless .deb: no sandbox, so extensions aren't needed
let isUnsandboxed = (try? FileManager.default.contentsOfDirectory(atPath: "/private/var/containers/Shared/SystemGroup")) != nil

// roothide shadows /var/mobile/{Media,Library} with sparse jailbreak copies and mirrors
// the real root at /rootfs, so there the real tree is always under /rootfs. Rootless and
// sandboxed builds have no /rootfs and reach the plain path directly.
private let mobileRootfsPrefix: String = {
    var isDir: ObjCBool = false
    if isUnsandboxed,
       FileManager.default.fileExists(atPath: "/rootfs/private/var/mobile", isDirectory: &isDir),
       isDir.boolValue {
        return "/rootfs"
    }
    return ""
}()

func resolvedMobilePath(_ path: String) -> String { mobileRootfsPrefix + path }

private let unsandboxedHandle = Int64.max
private let geodHandleBase: Int64 = 0x4000000000
// hotd0g grants are process-wide with no release, so one sentinel covers them all.
private let hotdogHandle: Int64 = 0x6000000000
// The MobileGestalt race is kept for the whole run, so it needs only one win.
private let gestaltRaceHandle: Int64 = 0x7000000000
private var gestaltRaceWon = false

// iOS 27.3 fixed worse_query; the MobileGestalt cache is still reachable with a race.
let worseQueryPatched: Bool = {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return v.majorVersion > 27 || (v.majorVersion == 27 && v.minorVersion >= 3)
}()

// ConfigurationProfiles via plain-path hotd0g when the kernel isn't available
let hotdogSystemGroup: Bool = {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    if v.majorVersion == 27 { return v.minorVersion <= 4 }
    return v.majorVersion >= 15 && v.majorVersion <= 26
}()

func issueSandboxExtension(for path: String) -> Int64 {
    if isUnsandboxed {
        return unsandboxedHandle
    }

    // Try the kernel backend first for paths it claims; geod would return a
    // useless handle for ConfigurationProfiles otherwise.
    if let backend = kernelAccess, backend.isAvailable, backend.canAccess(path) {
        let kernelHandle = backend.acquire(path)
        if kernelHandle > 0 {
            print("access via \(backend.name): \(path)")
            return kernelHandle
        }
    }

    // worse_query can't reach the mobile home's Library (containermanagerd vends no
    // token, -6), so hotd0g goes first there. Elsewhere under /var/mobile it is the fallback.
    let library = "/private/var/mobile/Library"
    if path == library || path.hasPrefix(library + "/") {
        let hd = issueHotdogExtension(for: path)
        if hd > 0 { return hd }
    }
    // MobileGestalt cache via the containermanagerd race. worse_query is patched here, so
    // falling back to it only hides why the race failed: return the race's own result.
    if path.contains("/systemgroup.com.apple.mobilegestaltcache") && worseQueryPatched {
        return issueGestaltRaceExtension()
    }
    // siriactionsd holds the configurationprofiles group, so plain-path hotd0g reaches it
    if hotdogSystemGroup && path.contains("/systemgroup.com.apple.configurationprofiles") {
        let hd = issueHotdogExtension(for: path)
        if hd > 0 { return hd }
    }
    let handle = issueUserspaceExtension(for: path)
    if handle < 0 && path.hasPrefix("/private/var/mobile/") {
        let hd = issueHotdogExtension(for: path)
        if hd > 0 { return hd }
    }
    return handle
}

// Lazy global: set once, safe from any thread
private let hotdogLogger: Void = hd_set_logger({ (_: UnsafeMutableRawPointer?, msg: UnsafePointer<CChar>?) in
    if let msg { print("hotd0g: " + String(cString: msg)) }
})

private func issueHotdogExtension(for path: String) -> Int64 {
    _ = hotdogLogger
    guard (hd_connect()["ok"] as? Bool) == true else {
        print("hotd0g connect failed")
        return -6
    }
    let result = hd_grant_path(path)
    if (result["ok"] as? Bool) == true {
        print("access via hotd0g: \(path)")
        return hotdogHandle
    }
    print("hotd0g grant failed: \(result["stage"] ?? "?") \(result["detail"] ?? "")")
    return -6
}

// Negative handles for the MobileGestalt route on iOS 27.3+, so the error says which step failed
let gestaltHotdogFailed: Int64 = -20
let gestaltRaceLost: Int64 = -21
// Two screens (Region and a feature) must not run the race at the same time
private let gestaltRaceLock = NSLock()

private func issueGestaltRaceExtension() -> Int64 {
    gestaltRaceLock.lock()
    defer { gestaltRaceLock.unlock() }
    if gestaltRaceWon { return gestaltRaceHandle }
    guard let group = accessibleGroup else {
        print("no accessible app group! (check the app group entitlement)")
        return -1
    }
    guard issueHotdogExtension(for: "/private/var/mobile/Containers/Shared/AppGroup") > 0 else {
        return gestaltHotdogFailed
    }
    // The race depends on timing, which shifts with load (right after a restart most of all),
    // so a lost round is tried again. Only "no token" (-5) is a timing loss; the rest are setup errors.
    for round in 1...3 {
        let handle = gestalt_race(group)
        if handle >= 0 {
            print("access via MobileGestalt race (round \(round))")
            gestaltRaceWon = true
            return gestaltRaceHandle
        }
        print("MobileGestalt race failed: \(handle) (round \(round))")
        if handle != -5 { break }
    }
    return gestaltRaceLost
}

private func issueUserspaceExtension(for path: String) -> Int64 {
    // iOS 26 can't reach SystemGroup via an App Group; use the geod route instead.
    if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26
        && path.contains("/containers/Shared/SystemGroup") {
        let handle = geod_query(path)
        print("geod handle: \(handle)")
        if handle >= geodHandleBase {
            print("geod granted path: \(geod_last_path() ?? "unknown")")
        }
        return handle
    }

    guard let group = accessibleGroup else {
        print("no accessible app group! (check the app group entitlement)")
        return -1
    }

    var handle: Int64 = -255
    if path.contains("/var/mobile/Containers/Shared/AppGroup") && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 {
        handle = worse_query(path, group, true, false)
    } else {
        handle = worse_query(path, group, false, false)
    }

    switch handle {
    case -1:
        print("failed to access group!")
    case -2:
        print("failed to resolve functions!")
    case -3:
        print("failed to create query!")
    case -4:
        print("failed to create symlink!")
    case -5:
        print("query rejected!")
    case -6:
        print("kernel refused extension issue!")
    case -255:
        print("target doesn't exist!")
    default:
        print("handle: \(handle)")
    }
    return handle
}

let appDisplayNames: [String: String] = copyBundleDisplayNames()

func containerIdentifier(atPath path: String) -> String? {
    var buffer = [CChar](repeating: 0, count: 512)
    let length = getxattr(path, "com.apple.containermanager.identifier", &buffer, 511, 0, 0)
    if length > 0 { return String(cString: buffer) }
    return guessedContainerIdentifier(atPath: path)
}

// hotd0g can list a container but not read its xattr or metadata plist, so guess from names apps leave behind
private func guessedContainerIdentifier(atPath path: String) -> String? {
    let fm = FileManager.default
    func names(_ sub: String) -> [String] { (try? fm.contentsOfDirectory(atPath: path + "/" + sub)) ?? [] }

    for name in names("Library/SplashBoard/Snapshots") {
        var id = name
        if id.hasPrefix("sceneID:") { id.removeFirst("sceneID:".count) }
        if let r = id.range(of: "-default") { id = String(id[..<r.lowerBound]) }
        if let r = id.range(of: " - ") { id = String(id[..<r.lowerBound]) }
        if id.contains(".") { return id }
    }
    let prefs = names("Library/Preferences").filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) }
    let caches = Set(names("Library/Caches"))
    if let id = prefs.first(where: caches.contains) { return id }
    return prefs.count == 1 ? prefs[0] : nil
}

private var displayNameCache: [String: String?] = [:]
private var loggedNameMethod = false

func displayName(forIdentifier identifier: String) -> String? {
    if let name = appDisplayNames[identifier] { return name }
    if let cached = displayNameCache[identifier] { return cached }
    if identifier.hasPrefix("group.") || identifier.hasPrefix("systemgroup.") {
        displayNameCache[identifier] = .some(nil)
        return nil
    }
    var method: NSString?
    let name = copyDisplayNameForBundleID(identifier, &method)
    if name != nil, let method, !loggedNameMethod {
        loggedNameMethod = true
        print("app names: resolved via \(method)")
    }
    displayNameCache[identifier] = .some(name)
    return name
}

private var iconCache: [String: UIImage?] = [:]

func appIcon(forIdentifier identifier: String) -> UIImage? {
    if let cached = iconCache[identifier] { return cached }
    let icon = displayName(forIdentifier: identifier) != nil ? copyIconForBundleID(identifier) : nil
    iconCache[identifier] = .some(icon)
    return icon
}

func containerLabel(forIdentifier identifier: String) -> String {
    if let name = displayName(forIdentifier: identifier) {
        return "\(name) (\(identifier))"
    }
    return identifier
}

func releaseSandboxExtension(_ handle: Int64) {
    if handle < 0 {
        print("sandbox extension hasn't been consumed!")
        return
    }
    if handle == unsandboxedHandle {
        return
    }
    if handle == hotdogHandle || handle == gestaltRaceHandle {
        return // kept for the whole run; nothing to release
    }
    if handle >= kernelHandleBase {
        kernelAccess?.release(handle)
        print("released kernel access!")
        return
    }
    if handle >= geodHandleBase {
        geod_release(handle)
        print("released geod extension!")
        return
    }
    worse_query_release(handle)
    print("released sandbox extension!")
}
