import SwiftUI
import Combine
import UniformTypeIdentifiers

final class SandboxSession: ObservableObject {
    let handle: Int64
    let path: String

    init(path: String) {
        self.path = path
        handle = issueSandboxExtension(for: path)
    }

    var isValid: Bool { handle > 0 }

    deinit {
        if handle > 0 { releaseSandboxExtension(handle) }
    }
}

final class FileClipboard: ObservableObject {
    @Published var url: URL?
    @Published var isMove = false
}

struct ContainerIcon: View {
    let identifier: String?
    private let size: CGFloat = 40

    var body: some View {
        if let identifier, let icon = appIcon(forIdentifier: identifier) {
            Image(uiImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            Image(systemName: "folder.fill")
                .font(.system(size: size * 0.7))
                .frame(width: size, height: size)
        }
    }
}

struct FileExplorerView: View {
    @StateObject private var session: SandboxSession
    @StateObject private var clipboard = FileClipboard()
    private let root: String

    init(root: String) {
        var cleaned = root
        while cleaned.count > 1 && cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        self.root = cleaned
        _session = StateObject(wrappedValue: SandboxSession(path: cleaned))
    }

    var body: some View {
        Group {
            if session.isValid {
                DirectoryView(path: root)
                    .environmentObject(clipboard)
            } else {
                ContentUnavailableView(
                    "No Access",
                    systemImage: "lock.slash",
                    description: Text("Couldn't consume a sandbox extension for:\n\(root)\n\nCheck the Log tab for the reason.")
                )
                .textSelection(.enabled)
            }
        }
    }
}

struct DirectoryView: View {
    let path: String

    struct Entry: Identifiable, Hashable {
        let url: URL
        let name: String
        let isDir: Bool
        let size: Int64
        let identifier: String?
        
        var title: String {
            guard let identifier else { return name }
            return displayName(forIdentifier: identifier) ?? identifier
        }
        
        var subtitle: String? {
            guard let identifier else { return nil }
            if displayName(forIdentifier: identifier) != nil {
                return identifier + "\n" + name
            }
            return name
        }
        var id: String { url.path }
    }

    @State private var entries: [Entry] = []
    @State private var error: String?
    @State private var newFileName = ""
    @State private var showingNewFile = false
    @State private var renaming: Entry?
    @State private var renameText = ""
    @State private var search = ""
    @State private var working = false
    @State private var importing = false
    @EnvironmentObject private var clipboard: FileClipboard

    private var filtered: [Entry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.name.localizedCaseInsensitiveContains(search)
                || ($0.identifier ?? "").localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            Section {
                if entries.isEmpty && error == nil {
                    Text("Empty directory")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { entry in
                    row(for: entry)
                        .contextMenu { menu(for: entry) }
                }
                .onDelete(perform: delete)
            } footer: {
                if !entries.isEmpty {
                    Text("\(entries.count) item(s)")
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .overlay {
            if working {
                ProgressView()
            }
        }
        .navigationTitle(directoryTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        newFileName = ""
                        showingNewFile = true
                    } label: {
                        Label("New Text File", systemImage: "doc.badge.plus")
                    }
                    Button {
                        importing = true
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                    if clipboard.url != nil {
                        Button(action: paste) {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                    }
                    Button {
                        load()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .alert("New Text File", isPresented: $showingNewFile) {
            TextField("Name", text: $newFileName)
                .textInputAutocapitalization(.never)
            Button("Create", action: createFile)
            Button("Cancel", role: .cancel) { }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { entry in
            TextField("Name", text: $renameText)
                .textInputAutocapitalization(.never)
            Button("Rename") { rename(entry) }
            Button("Cancel", role: .cancel) { }
        }
        .onAppear(perform: load)
        .refreshable { load() }
    }

    @ViewBuilder
    private func row(for entry: Entry) -> some View {
        if entry.isDir {
            NavigationLink {
                DirectoryView(path: entry.url.path)
                    .environmentObject(clipboard)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                        if let subtitle = entry.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    ContainerIcon(identifier: entry.identifier)
                }
            }
        } else {
            NavigationLink {
                FileOpenView(url: entry.url)
            } label: {
                HStack {
                    Label(entry.name, systemImage: fileIcon(for: entry.url))
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func menu(for entry: Entry) -> some View {
        Button {
            renameText = entry.name
            renaming = entry
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            clipboard.url = entry.url
            clipboard.isMove = false
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        Button {
            clipboard.url = entry.url
            clipboard.isMove = true
        } label: {
            Label("Move", systemImage: "folder")
        }
        if !entry.isDir && isExtractable(entry.url) {
            Button {
                extract(entry)
            } label: {
                Label("Extract", systemImage: "shippingbox.and.arrow.backward")
            }
        } else {
            Button {
                compress(entry)
            } label: {
                Label("Compress", systemImage: "archivebox")
            }
        }
        if !entry.isDir {
            ShareLink(item: entry.url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }

    private var directoryTitle: String {
        if let identifier = containerIdentifier(atPath: path) {
            return displayName(forIdentifier: identifier) ?? identifier
        }
        return (path as NSString).lastPathComponent
    }

    private func load() {
        // readdir's d_type tells folder from file straight from the listing, so a
        // TCC-protected child (Calendar, CallHistoryDB) is still typed right without
        // a stat the sandbox would deny.
        guard let dir = opendir(path) else {
            self.error = String(localized: "Failed to read directory: \(String(cString: strerror(errno)))")
            entries = []
            return
        }
        defer { closedir(dir) }

        var list: [Entry] = []
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            if name == "." || name == ".." { continue }
            let full = (path as NSString).appendingPathComponent(name)

            let isDir: Bool
            let type = entry.pointee.d_type
            if type == UInt8(DT_DIR) {
                isDir = true
            } else if type == UInt8(DT_LNK) || type == UInt8(DT_UNKNOWN) {
                var info = stat()
                isDir = stat(full, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
            } else {
                isDir = false
            }

            var size: Int64 = 0
            if !isDir {
                var info = stat()
                if lstat(full, &info) == 0 { size = Int64(info.st_size) }
            }
            let identifier = isDir ? containerIdentifier(atPath: full) : nil
            list.append(Entry(url: URL(fileURLWithPath: full),
                              name: name, isDir: isDir, size: size, identifier: identifier))
        }

        entries = list.sorted {
            ($0.isDir ? 0 : 1, $0.title.lowercased()) < ($1.isDir ? 0 : 1, $1.title.lowercased())
        }
        error = nil
    }

    private func delete(at offsets: IndexSet) {
        let files = FileManager.default
        let shown = filtered
        for index in offsets {
            let entry = shown[index]
            do {
                try files.removeItem(at: entry.url)
                print("deleted: \(entry.url.path)")
            } catch {
                self.error = String(localized: "Failed to delete \(entry.name): \(error.localizedDescription)")
            }
        }
        load()
    }

    private func rename(_ entry: Entry) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entry.name else { return }
        let destination = entry.url.deletingLastPathComponent().appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path) {
            error = String(localized: "\(name) already exists")
            return
        }
        do {
            try FileManager.default.moveItem(at: entry.url, to: destination)
            print("renamed: \(entry.url.path) -> \(name)")
            if clipboard.url == entry.url { clipboard.url = nil }
            load()
        } catch {
            self.error = String(localized: "Failed to rename \(entry.name): \(error.localizedDescription)")
        }
    }

    private func paste() {
        guard let source = clipboard.url else { return }
        let files = FileManager.default
        let name = source.lastPathComponent
        do {
            if clipboard.isMove {
                let destination = URL(fileURLWithPath: path).appendingPathComponent(name)
                if destination.standardizedFileURL != source.standardizedFileURL {
                    if files.fileExists(atPath: destination.path) {
                        error = String(localized: "\(name) already exists")
                        return
                    }
                    try files.moveItem(at: source, to: destination)
                    print("moved: \(source.path) -> \(destination.path)")
                }
                clipboard.url = nil
            } else {
                let destination = availableURL(for: name)
                try files.copyItem(at: source, to: destination)
                print("copied: \(source.path) -> \(destination.path)")
            }
            error = nil
        } catch {
            self.error = String(localized: "Failed to paste \(name): \(error.localizedDescription)")
        }
        load()
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            error = nil
            for source in urls {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let destination = availableURL(for: source.lastPathComponent)
                do {
                    try FileManager.default.copyItem(at: source, to: destination)
                    print("imported: \(source.path) -> \(destination.path)")
                } catch {
                    self.error = String(localized: "Failed to import \(source.lastPathComponent): \(error.localizedDescription)")
                }
            }
        case .failure(let failure):
            error = failure.localizedDescription
        }
        load()
    }

    private func compress(_ entry: Entry) {
        let source = entry.url.path
        let destination = availableURL(for: entry.name + ".zip").path
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = createZip(source, destination)
            DispatchQueue.main.async {
                working = false
                if let failure {
                    error = String(localized: "Failed to compress \(entry.name): \(failure)")
                } else {
                    print("compressed: \(source) -> \(destination)")
                }
                load()
            }
        }
    }

    private func extract(_ entry: Entry) {
        let files = FileManager.default
        let staging = URL(fileURLWithPath: path).appendingPathComponent(".extract-\(UUID().uuidString)")
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = extractArchive(entry.url.path, staging.path)
            DispatchQueue.main.async {
                working = false
                if let failure {
                    try? files.removeItem(at: staging)
                    error = String(localized: "Failed to extract \(entry.name): \(failure)")
                    load()
                    return
                }
                // One top-level item is moved out as is; several go into a folder named after the archive
                let items = (try? files.contentsOfDirectory(atPath: staging.path)) ?? []
                do {
                    if items.count == 1 {
                        try files.moveItem(at: staging.appendingPathComponent(items[0]), to: availableURL(for: items[0]))
                        try files.removeItem(at: staging)
                    } else if items.isEmpty {
                        try? files.removeItem(at: staging)
                    } else {
                        try files.moveItem(at: staging, to: availableURL(for: archiveBaseName(entry.url)))
                    }
                    print("extracted: \(entry.url.path)")
                } catch {
                    self.error = String(localized: "Failed to extract \(entry.name): \(error.localizedDescription)")
                }
                load()
            }
        }
    }

    private func availableURL(for name: String) -> URL {
        let directory = URL(fileURLWithPath: path)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = "\(base) \(number)"
            candidate = directory.appendingPathComponent(ext.isEmpty ? numbered : numbered + "." + ext)
            number += 1
        }
        return candidate
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let full = (path as NSString).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: full) {
            error = String(localized: "\(name) already exists")
            return
        }
        do {
            try "".write(toFile: full, atomically: true, encoding: .utf8)
            print("created: \(full)")
            load()
        } catch {
            self.error = String(localized: "Failed to create \(name): \(error.localizedDescription)")
        }
    }
}

private let archiveExtensions: Set<String> = [
    "zip", "ipa", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "lzma", "zst", "7z", "rar", "cpio", "xar", "deb",
]

private func isExtractable(_ url: URL) -> Bool {
    archiveExtensions.contains(url.pathExtension.lowercased())
}

// "x.tar.gz" -> "x"
private func archiveBaseName(_ url: URL) -> String {
    let base = url.deletingPathExtension()
    return base.pathExtension.lowercased() == "tar" ? base.deletingPathExtension().lastPathComponent : base.lastPathComponent
}

struct FileEditorView: View {
    let url: URL

    @State private var text = ""
    @State private var original = ""
    @State private var loadError: String?
    @State private var isBinary = false
    @State private var byteCount: Int64 = 0
    @State private var status: String?

    private let maxEditableBytes: Int64 = 4_000_000

    private var isDirty: Bool { text != original }

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView("Can't Open", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    .textSelection(.enabled)
            } else if isBinary {
                binaryView
            } else {
                editor
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !isBinary && loadError == nil {
                    Button("Save", action: save)
                        .disabled(!isDirty)
                }
            }
        }
        .onAppear(perform: load)
    }

    private var editor: some View {
        VStack(spacing: 0) {
            if let status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.top, 6)
            }
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }

    private var binaryView: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.badge.gearshape")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Not editable as text")
                .font(.headline)
            Text(ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file))
                .foregroundStyle(.secondary)
            ShareLink(item: url) {
                Label("Export / Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private func load() {
        do {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            byteCount = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if byteCount > maxEditableBytes {
                isBinary = true
                return
            }
            let data = try Data(contentsOf: url)
            if let string = String(data: data, encoding: .utf8) {
                text = string
                original = string
            } else {
                isBinary = true
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    // In place, then read back: an atomic write needs the folder to be writable and
    // replaces the file, dropping its owner, mode and flags.
    private func save() {
        do {
            let data = Data(text.utf8)
            let file = ContainerPlist(container: url.deletingLastPathComponent().path,
                                      relativePath: url.lastPathComponent)
            try file.writeData(data)
            guard try file.readData() == data else {
                let name = url.lastPathComponent
                throw NSError(domain: "Regitela.save", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: String(localized: "\(name) didn't match after writing.")
                ])
            }
            original = text
            status = String(localized: "Saved \(Date().formatted(date: .omitted, time: .standard))")
            print("saved: \(url.path)")
        } catch {
            status = String(localized: "Save failed: \(error.localizedDescription)")
            print("save failed: \(url.path) — \(error.localizedDescription)")
        }
    }
}
