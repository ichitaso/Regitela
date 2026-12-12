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
    let handle = issueUserspaceExtension(for: path)
    if handle < 0 && path.hasPrefix("/private/var/mobile/") {
        let hd = issueHotdogExtension(for: path)
        if hd > 0 { return hd }
    }
    return handle
}

private var hotdogLoggerSet = false

private func issueHotdogExtension(for path: String) -> Int64 {
    if !hotdogLoggerSet {
        hotdogLoggerSet = true
        hd_set_logger({ (_: UnsafeMutableRawPointer?, msg: UnsafePointer<CChar>?) in
            if let msg { print("hotd0g: " + String(cString: msg)) }
        })
    }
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
    guard length > 0 else { return nil }
    return String(cString: buffer)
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
    if handle == hotdogHandle {
        return // hotd0g grants are process-wide; nothing to release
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
