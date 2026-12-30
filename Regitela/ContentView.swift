import SwiftUI

struct ContentView: View {
    @StateObject private var console = Console()
    @StateObject private var kernel = KernelState()
    @State private var sandboxHandle: Int64?
    @State private var path = "/private/var/mobile/Containers/Shared/AppGroup/"
    private let group = accessibleGroup

    var body: some View {
        TabView {
            NavigationStack {
                HomeView(console: console, kernel: kernel)
            }
            .tabItem { Label("Home", systemImage: "house") }

            if canRestoreAppData && (!isKernelOnly || kernel.unlocked) {
                NavigationStack {
                    RestoreView()
                }
                .tabItem { Label("Restore", systemImage: "clock.arrow.circlepath") }
            }

            if !needsKernel || kernel.unlocked {
                NavigationStack {
                    AdvancedView(path: $path, sandboxHandle: $sandboxHandle)
                }
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
            }

            NavigationStack {
                LogView(console: console)
            }
            .tabItem { Label("Log", systemImage: "text.alignleft") }
        }
        .onAppear() {
            console.start()
            print("app group: \(group ?? "none")")
            if isUnsandboxed {
                print("sandbox: none (jailbreak), extensions not needed")
            }
            print("app names: \(appDisplayNames.count) enumerated")
        }
    }
}

// Keep the /private prefix: fsgetpath returns it and pathleak matches on it.
// parentAccess: the directory itself can get an extension on iOS 27; otherwise only its children can.
typealias Preset = (path: String, iOS27Only: Bool, parentAccess: Bool)
let presetPaths: [Preset] = [
    ("/private/var/containers/Data/System/", true, true),
    ("/private/var/containers/Shared/SystemGroup/", true, false),
    ("/private/var/mobile/Containers/Data/Application/", false, false),
    ("/private/var/mobile/Containers/Data/InternalDaemon/", false, false),
    ("/private/var/mobile/Containers/Data/PluginKitPlugin/", false, false),
    ("/private/var/mobile/Containers/Shared/AppGroup/", false, true),
]
let isIOS27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

// Below iOS 26 worse_query and geod don't work, so only the kernel unlock gets in.
private let needsKernel = !isUnsandboxed && ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26
let isKernelOnly = needsKernel && kernelAccess != nil
let hasFullAccess = isUnsandboxed || isKernelOnly

// hotd0g reaches the whole mobile home read-write (iOS 15.0-27.3); full access reaches it
// directly. Browse the three roots it grants (resolved to /rootfs on roothide).
let hotdogReachable: Bool = {
    if isUnsandboxed { return true }
    let v = ProcessInfo.processInfo.operatingSystemVersion
    if v.majorVersion == 27 { return v.minorVersion <= 4 }
    return v.majorVersion >= 15 && v.majorVersion <= 26
}()
let mobileContainersRoot = resolvedMobilePath("/private/var/mobile/Containers") + "/"
// hotd0g's fid route reaches Library only from iOS 26
let libraryReachable = hasFullAccess || ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
let hotdogRoots: [Preset] = {
    var roots: [Preset] = [
        (mobileContainersRoot, false, false),
        (resolvedMobilePath("/private/var/mobile/Media") + "/", false, false),
    ]
    if libraryReachable {
        roots.append((resolvedMobilePath("/private/var/mobile/Library") + "/", false, false))
    }
    return roots
}()
// The Containers section is the one entry to the mobile Containers tree (by app name),
// so Browse hides both the Containers root and these individual app folders.
let mobileContainerSubpaths: Set<String> = [
    "/private/var/mobile/Containers/Data/Application/",
    "/private/var/mobile/Containers/Data/InternalDaemon/",
    "/private/var/mobile/Containers/Data/PluginKitPlugin/",
    "/private/var/mobile/Containers/Shared/AppGroup/",
]
// Only consolidate where the Containers root is verified browsable (roothide, iOS 27);
// iOS 17/18 and 26 keep their current layout.
private let consolidateContainers = isUnsandboxed || isIOS27

// Everything this config can open directly, before the Browse declutter.
let accessiblePresets: [Preset] = {
    var base = hasFullAccess ? presetPaths : presetPaths.filter { $0.parentAccess && isIOS27 }
    // No route to the System container without worse_query
    if worseQueryPatched && !hasFullAccess {
        base = base.filter { !$0.path.hasPrefix("/private/var/containers/Data/") }
    }
    return hotdogReachable ? base + hotdogRoots : base
}()
// Paths the Containers section can list straight away, without a pathleak scan.
let directlyListablePaths: Set<String> = Set(accessiblePresets.map { $0.path })

let directPresets: [Preset] = consolidateContainers
    ? accessiblePresets.filter { !mobileContainerSubpaths.contains($0.path) && $0.path != mobileContainersRoot }
    : accessiblePresets

let targetPresets = isIOS27 || hasFullAccess ? accessiblePresets : presetPaths.filter { !$0.iOS27Only }

// Containers section: app containers shown by name. On roothide/rootless the mobile
// folders list directly; on sandboxed iOS 26/27 worse_query or pathleak finds them.
let leakOnlyPresets: [Preset] = {
    if needsKernel { return [] }
    if hasFullAccess {
        return isUnsandboxed ? presetPaths.filter { mobileContainerSubpaths.contains($0.path) } : []
    }
    var leak = presetPaths.filter { (!$0.iOS27Only || isIOS27) && !($0.parentAccess && isIOS27) }
    if consolidateContainers {  // iOS 27: AppGroup joins this section too
        let present = Set(leak.map { $0.path })
        leak += presetPaths.filter { mobileContainerSubpaths.contains($0.path) && !present.contains($0.path) }
    }
    return leak
}()

private struct HomeView: View {
    let console: Console
    @ObservedObject var kernel: KernelState
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Regitela")
                            .font(.custom("HelveticaNeue-UltraLight", size: 32))
                            .tracking(1.5)
                        Text(version)
                            .font(.custom("HelveticaNeue-Light", size: 13))
                            .tracking(1)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }

            if kernelAccess != nil {
                Section {
                    NavigationLink {
                        UnlockView(console: console, kernel: kernel)
                    } label: {
                        Label(kernel.unlocked ? "Kernel Access" : "Unlock Kernel Access",
                              systemImage: kernel.unlocked ? "lock.open" : "lock")
                        .foregroundStyle(kernel.unlocked ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
                    }
                } footer: {
                    Text("\(isKernelOnly ? "iOS 17-18" : "iOS 26.0.x") reaches the tweaks through a kernel exploit. Unlock once to enable them; the exploit runs only here, not when you tap a tweak.")
                }
            }

            if !isUnsandboxed && regitela_kernel_blocked_by_jailbreak() {
                Section {
                } footer: {
                    Text("Kernel access is off on jailbroken devices, where the exploit can panic or hang the device.")
                }
            }

            if (kernelAccess == nil && !needsKernel) || kernel.unlocked || hotdogReachable {
                // Show only the tweaks this device can reach
                let mgTweaksAvailable = hasFullAccess || kernel.unlocked || isIOS27
                let callToneAvailable = libraryReachable || kernel.unlocked
                Section("Tweaks") {
                    NavigationLink {
                        SupervisedView()
                    } label: {
                        Label("Supervised Mode", systemImage: "checkmark.shield")
                    }
                    if mgTweaksAvailable {
                        NavigationLink {
                            RegionView()
                        } label: {
                            Label("Region", systemImage: "globe")
                        }
                        ForEach(GestaltFeature.all.filter(\.isVisible)) { feature in
                            NavigationLink {
                                GestaltFeatureView(feature: feature)
                            } label: {
                                Label(feature.title, systemImage: feature.icon)
                            }
                        }
                    }
                    if CallToneSupport.isAvailable && callToneAvailable {
                        NavigationLink {
                            CallToneView()
                        } label: {
                            Label("Call Recording Tone", systemImage: "waveform.slash")
                        }
                    }
                }
            }
            
            if !directPresets.isEmpty && (!isKernelOnly || kernel.unlocked) {
                Section("Browse") {
                    ForEach(directPresets, id: \.path) { preset in
                        NavigationLink {
                            FileExplorerView(root: preset.path)
                        } label: {
                            PathRow(path: preset.path)
                        }
                    }
                }
            }

            if !leakOnlyPresets.isEmpty && (!isKernelOnly || kernel.unlocked) {
                Section {
                    ForEach(leakOnlyPresets, id: \.path) { preset in
                        NavigationLink {
                            ContainerListView(parent: preset.path)
                        } label: {
                            PathRow(path: preset.path)
                        }
                    }
                } header: {
                    Text("Containers")
                } footer: {
                    Text("Lists app containers by name. Where a path can't be opened directly it uses pathleak, so the first scan can take a while.")
                }
            }

            Section {
                NavigationLink {
                    HelpView()
                } label: {
                    Label("How to Use", systemImage: "questionmark.circle")
                }
            }
        }
        .navigationTitle("Regitela")
        .navigationBarTitleDisplayMode(.inline)
        // Hiding it breaks the iPadOS 18 tab bar
        .toolbar(isPadTabBarInNavBar ? .automatic : .hidden, for: .navigationBar)
    }
}

private let isPadTabBarInNavBar = UIDevice.current.userInterfaceIdiom == .pad
    && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 18

private struct LogView: View {
    @ObservedObject var console: Console

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(console.output)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .id("bottom")
            }
            .onChange(of: console.output) { _, _ in
                withAnimation {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ShareLink(item: console.output) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear") {
                    console.output = ""
                    print("hello (again)")
                }
            }
        }
    }
}

private struct PathRow: View {
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((path as NSString).lastPathComponent)
            Text(path)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
