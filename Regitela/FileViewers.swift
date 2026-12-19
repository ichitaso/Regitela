import SwiftUI
import Combine
import QuickLook
import UniformTypeIdentifiers

// MARK: - Open As

enum FileViewMode: CaseIterable, Identifiable {
    case text, hex, plist, sqlite, macho, preview

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text"
        case .hex: "Hex"
        case .plist: "Property List"
        case .sqlite: "SQLite"
        case .macho: "Mach-O"
        case .preview: "Quick Look"
        }
    }

    var icon: String {
        switch self {
        case .text: "doc.text"
        case .hex: "number"
        case .plist: "list.bullet.indent"
        case .sqlite: "cylinder"
        case .macho: "cpu"
        case .preview: "eye"
        }
    }

    nonisolated private static let previewTypes: [UTType] = [
        .image, .audiovisualContent, .pdf, .presentation, .spreadsheet, .rtf, .threeDContent,
    ]

    // Sniffs the head of the file, so call it off the row-building path.
    nonisolated static func preferred(for url: URL) -> FileViewMode {
        let head = (try? FileHandle(forReadingFrom: url)).flatMap { handle in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 65536)
        } ?? Data()

        if head.starts(with: Array("SQLite format 3\0".utf8)) { return .sqlite }
        if head.starts(with: Array("bplist".utf8)) { return .plist }
        if MachOParser.isMachO(head) { return .macho }
        let ext = url.pathExtension.lowercased()
        if ext == "plist" { return .plist }
        if let type = UTType(filenameExtension: ext), previewTypes.contains(where: type.conforms) {
            return .preview
        }
        return isText(head) ? .text : .hex
    }

    nonisolated private static func isText(_ head: Data) -> Bool {
        if head.isEmpty { return true }
        if head.contains(0) { return false }
        // The read may end inside a multi-byte character
        for trim in 0...3 where head.count > trim {
            if String(data: head.dropLast(trim), encoding: .utf8) != nil { return true }
        }
        return false
    }
}

struct FileOpenView: View {
    let url: URL

    @State private var mode: FileViewMode?
    @State private var showingInfo = false

    var body: some View {
        Group {
            switch mode {
            case .text: FileEditorView(url: url)
            case .hex: HexView(url: url)
            case .plist: PlistEditorView(url: url)
            case .sqlite: SQLiteView(url: url)
            case .macho: MachOView(url: url)
            case .preview: QuickLookView(url: url)
            case nil: ProgressView()
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Open As", selection: Binding(get: { mode ?? .hex }, set: { mode = $0 })) {
                        ForEach(FileViewMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon).tag(mode)
                        }
                    }
                    Button {
                        showingInfo = true
                    } label: {
                        Label("Info", systemImage: "info.circle")
                    }
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingInfo) {
            FileInfoView(url: url)
        }
        .task {
            if mode == nil {
                let url = self.url
                mode = await Task.detached { FileViewMode.preferred(for: url) }.value
            }
        }
    }
}

func fileIcon(for url: URL) -> String {
    if ["db", "sqlite", "sqlite3", "sqlitedb"].contains(url.pathExtension.lowercased()) { return "cylinder" }
    guard let type = UTType(filenameExtension: url.pathExtension) else { return "doc" }
    if type.conforms(to: .image) { return "photo" }
    if type.conforms(to: .movie) { return "film" }
    if type.conforms(to: .audio) { return "music.note" }
    if type.conforms(to: .pdf) { return "doc.richtext" }
    if type.conforms(to: .archive) { return "doc.zipper" }
    if type.conforms(to: .propertyList) { return "list.bullet.indent" }
    if type.conforms(to: .database) { return "cylinder" }
    if type.conforms(to: .text) { return "doc.text" }
    return "doc"
}

// MARK: - Hex

struct HexView: View {
    let url: URL

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var data: Data?
    @State private var error: String?
    @State private var jumping = false
    @State private var offsetText = ""
    @State private var scrollTarget: Int?

    private var width: Int { sizeClass == .regular ? 16 : 8 }

    var body: some View {
        Group {
            if let data {
                if data.isEmpty {
                    ContentUnavailableView("Empty File", systemImage: "doc")
                } else {
                    HexTable(data: data, width: width, scrollTarget: $scrollTarget)
                        .ignoresSafeArea(edges: .bottom)
                }
            } else if let error {
                ContentUnavailableView("Can't Open", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    offsetText = ""
                    jumping = true
                } label: {
                    Image(systemName: "arrow.down.to.line")
                }
                .disabled(data?.isEmpty ?? true)
            }
        }
        .alert("Go to Offset", isPresented: $jumping) {
            TextField("Hex offset", text: $offsetText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Go") { jump() }
            Button("Cancel", role: .cancel) { }
        }
        .task {
            do {
                // Mapped, so a large file costs no memory up front
                data = try Data(contentsOf: url, options: .alwaysMapped)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func jump() {
        let text = offsetText.trimmingCharacters(in: .whitespaces).lowercased()
        let digits = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
        guard let offset = Int(digits, radix: 16), let data, offset < data.count else { return }
        scrollTarget = offset / width
    }
}

private struct HexTable: UIViewRepresentable {
    let data: Data
    let width: Int
    @Binding var scrollTarget: Int?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITableView {
        let table = UITableView(frame: .zero, style: .plain)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.register(UITableViewCell.self, forCellReuseIdentifier: "hex")
        table.rowHeight = 20
        table.separatorStyle = .none
        table.allowsSelection = false
        context.coordinator.data = data
        context.coordinator.width = width
        return table
    }

    func updateUIView(_ table: UITableView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.width != width || coordinator.data.count != data.count {
            coordinator.data = data
            coordinator.width = width
            table.reloadData()
        }
        if let row = scrollTarget {
            table.scrollToRow(at: IndexPath(row: row, section: 0), at: .top, animated: false)
            DispatchQueue.main.async { scrollTarget = nil }
        }
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var data = Data()
        var width = 8
        private let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        private static let digits = Array("0123456789ABCDEF")

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            (data.count + width - 1) / width
        }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "hex", for: indexPath)
            cell.textLabel?.attributedText = line(indexPath.row)
            cell.backgroundColor = .clear
            return cell
        }

        func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                       point: CGPoint) -> UIContextMenuConfiguration? {
            let text = line(indexPath.row).string
            let offset = String(format: "0x%lX", indexPath.row * width)
            return UIContextMenuConfiguration(actionProvider: { _ in
                UIMenu(children: [
                    UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
                        UIPasteboard.general.string = text
                    },
                    UIAction(title: String(localized: "Copy Offset"), image: UIImage(systemName: "number")) { _ in
                        UIPasteboard.general.string = offset
                    },
                ])
            })
        }

        private func line(_ row: Int) -> NSAttributedString {
            let start = row * width
            let end = min(start + width, data.count)
            var hex = ""
            var ascii = ""
            for index in start..<end {
                let byte = data[data.startIndex + index]
                hex.append(Self.digits[Int(byte >> 4)])
                hex.append(Self.digits[Int(byte & 0x0F)])
                hex.append(" ")
                ascii.append((0x20...0x7E).contains(byte) ? Character(UnicodeScalar(byte)) : ".")
            }
            hex += String(repeating: "   ", count: width - (end - start))

            var offset = String(start, radix: 16, uppercase: true)
            if offset.count < 8 { offset = String(repeating: "0", count: 8 - offset.count) + offset }

            let result = NSMutableAttributedString(string: offset + "  ", attributes: [
                .font: font, .foregroundColor: UIColor.secondaryLabel,
            ])
            result.append(NSAttributedString(string: hex + " ", attributes: [
                .font: font, .foregroundColor: UIColor.label,
            ]))
            result.append(NSAttributedString(string: ascii, attributes: [
                .font: font, .foregroundColor: UIColor.secondaryLabel,
            ]))
            return result
        }
    }
}

// MARK: - Quick Look

struct QuickLookView: View {
    let url: URL

    @State private var previewURL: URL?
    @State private var tempDirectory: URL?
    @State private var error: String?

    var body: some View {
        Group {
            if let previewURL {
                if QLPreviewController.canPreview(previewURL as NSURL) {
                    QLPreview(url: previewURL)
                } else {
                    ContentUnavailableView("Can't Preview", systemImage: "eye.slash",
                                           description: Text("Quick Look doesn't support this file. Try Hex or Text."))
                }
            } else if let error {
                ContentUnavailableView("Can't Open", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task { await prepare() }
        .onDisappear {
            if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        }
    }

    // Quick Look renders out of process, where this app's sandbox extension doesn't
    // reach, so it previews a copy in the app's own tmp folder.
    private func prepare() async {
        guard previewURL == nil else { return }
        let source = url
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-\(UUID().uuidString)", isDirectory: true)
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: destination)
                // copyfile carries flags over; a locked copy couldn't be cleaned up
                chflags(destination.path, 0)
            }.value
            tempDirectory = directory
            previewURL = destination
        } catch {
            try? FileManager.default.removeItem(at: directory)
            self.error = error.localizedDescription
        }
    }
}

private struct QLPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - Info

struct FileInfoView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    private var info: stat? {
        var st = stat()
        return lstat(url.path, &st) == 0 ? st : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let st = info {
                    Section {
                        LabeledContent("Name", value: url.lastPathComponent)
                        LabeledContent("Kind", value: kind(st))
                        LabeledContent("Size", value: size(st))
                        if let target = linkTarget(st) {
                            LabeledContent("Link Target", value: target)
                        }
                    }
                    Section {
                        LabeledContent("Created", value: date(st.st_birthtimespec))
                        LabeledContent("Modified", value: date(st.st_mtimespec))
                    }
                    Section {
                        LabeledContent("Owner", value: "\(user(st.st_uid)):\(group(st.st_gid))")
                        LabeledContent("Permissions", value: permissions(st.st_mode))
                        LabeledContent("Flags", value: flags(st.st_flags))
                    }
                } else {
                    Text("Couldn't read the file's attributes (errno \(errno)).")
                }
                Section("Path") {
                    Text(url.path)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func kind(_ st: stat) -> String {
        switch st.st_mode & S_IFMT {
        case S_IFDIR: return String(localized: "Folder")
        case S_IFLNK: return String(localized: "Symbolic Link")
        default:
            return UTType(filenameExtension: url.pathExtension)?.localizedDescription ?? String(localized: "Document")
        }
    }

    private func size(_ st: stat) -> String {
        let bytes = Int64(st.st_size)
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            + " (" + bytes.formatted() + ")"
    }

    private func date(_ spec: timespec) -> String {
        Date(timeIntervalSince1970: TimeInterval(spec.tv_sec)).formatted(date: .abbreviated, time: .standard)
    }

    private func user(_ uid: uid_t) -> String {
        guard let entry = getpwuid(uid), let name = entry.pointee.pw_name else { return "\(uid)" }
        return String(cString: name)
    }

    private func group(_ gid: gid_t) -> String {
        guard let entry = getgrgid(gid), let name = entry.pointee.gr_name else { return "\(gid)" }
        return String(cString: name)
    }

    private func permissions(_ mode: mode_t) -> String {
        let bits = Int(mode & 0o777)
        let symbols = Array("rwxrwxrwx")
        let text = (0..<9).map { bits & (1 << (8 - $0)) != 0 ? symbols[$0] : "-" }
        return String(text) + " (" + String(bits, radix: 8) + ")"
    }

    private func flags(_ value: UInt32) -> String {
        let names: [(UInt32, String)] = [
            (UInt32(UF_IMMUTABLE), "uchg"), (UInt32(UF_APPEND), "uappnd"), (UInt32(UF_HIDDEN), "hidden"),
            (UInt32(UF_NODUMP), "nodump"), (UInt32(SF_IMMUTABLE), "schg"), (UInt32(SF_APPEND), "sappnd"),
            (UInt32(SF_RESTRICTED), "restricted"),
        ]
        let set = names.filter { value & $0.0 != 0 }.map(\.1)
        return set.isEmpty ? String(localized: "None") : set.joined(separator: ", ")
    }

    private func linkTarget(_ st: stat) -> String? {
        guard st.st_mode & S_IFMT == S_IFLNK else { return nil }
        return try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }
}

// MARK: - Property list

enum PlistKind: CaseIterable, Identifiable {
    case dictionary, array, string, number, boolean, date, data

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .dictionary: "Dictionary"
        case .array: "Array"
        case .string: "String"
        case .number: "Number"
        case .boolean: "Boolean"
        case .date: "Date"
        case .data: "Data"
        }
    }

    var isContainer: Bool { self == .dictionary || self == .array }
}

final class PlistNode: ObservableObject, Identifiable {
    let id = UUID()
    @Published var key: String
    @Published var kind: PlistKind
    @Published var string = ""
    @Published var number: NSNumber = 0
    @Published var bool = false
    @Published var date = Date()
    @Published var data = Data()
    @Published var children: [PlistNode] = []

    init(key: String, kind: PlistKind) {
        self.key = key
        self.kind = kind
    }

    init(key: String, object: Any) {
        self.key = key
        switch object {
        case let dict as [String: Any]:
            kind = .dictionary
            children = dict.keys.sorted().map { PlistNode(key: $0, object: dict[$0]!) }
        case let array as [Any]:
            kind = .array
            children = array.map { PlistNode(key: "", object: $0) }
        case let value as String:
            kind = .string
            string = value
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                kind = .boolean
                bool = value.boolValue
            } else {
                kind = .number
                number = value
            }
        case let value as Date:
            kind = .date
            date = value
        case let value as Data:
            kind = .data
            data = value
        default:
            kind = .string
            string = "\(object)"
        }
    }

    var object: Any {
        switch kind {
        case .dictionary:
            var dict: [String: Any] = [:]
            for child in children { dict[child.key] = child.object }
            return dict
        case .array: return children.map(\.object)
        case .string: return string
        case .number: return number
        case .boolean: return bool
        case .date: return date
        case .data: return data
        }
    }

    var summary: String {
        switch kind {
        case .dictionary, .array: return String(localized: "\(children.count) items")
        case .string: return string
        case .number: return number.stringValue
        case .boolean: return bool ? "YES" : "NO"
        case .date: return date.formatted(date: .abbreviated, time: .standard)
        case .data: return ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        }
    }
}

final class PlistDocument: ObservableObject {
    let url: URL
    let root: PlistNode
    let format: PropertyListSerialization.PropertyListFormat
    @Published var dirty = false
    @Published var message: String?

    // Old-style text plists (.strings) can be read but not written back as they were
    var readOnly: Bool { format == .openStep }

    init(url: URL) throws {
        self.url = url
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        self.format = format
        root = PlistNode(key: "", object: object)
    }

    func changed() {
        dirty = true
        message = nil
    }

    // In place, like the tweaks: an atomic write needs the folder to be writable too
    func save() {
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: root.object, format: format, options: 0)
            let file = ContainerPlist(container: url.deletingLastPathComponent().path,
                                      relativePath: url.lastPathComponent)
            try file.writeData(data)
            dirty = false
            message = nil
            print("plist saved: \(url.path) (\(data.count) bytes)")
        } catch {
            message = String(localized: "Couldn't save: \(describeError(error))")
            print("plist save failed: \(url.path): \(describeError(error))")
        }
    }
}

struct PlistEditorView: View {
    let url: URL

    @State private var document: PlistDocument?
    @State private var error: String?

    var body: some View {
        Group {
            if let document {
                if document.root.kind.isContainer {
                    PlistContainerView(node: document.root, document: document)
                } else {
                    List {
                        PlistRow(node: document.root, label: String(localized: "Root"))
                    }
                }
            } else if let error {
                ContentUnavailableView("Not a Property List", systemImage: "list.bullet.indent",
                                       description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task {
            guard document == nil else { return }
            do {
                document = try PlistDocument(url: url)
            } catch {
                self.error = describeError(error)
            }
        }
    }
}

private struct PlistContainerView: View {
    @ObservedObject var node: PlistNode
    @ObservedObject var document: PlistDocument

    @State private var editing: PlistNode?
    @State private var adding = false

    var body: some View {
        List {
            if let message = document.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if document.readOnly {
                Text("This is an old-style text property list. It can be viewed here; edit it as Text.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(node.children.enumerated()), id: \.element.id) { index, child in
                row(child, label: node.kind == .array ? String(localized: "Item \(index)") : child.key)
            }
            .onDelete { offsets in
                node.children.remove(atOffsets: offsets)
                document.changed()
            }
            .deleteDisabled(document.readOnly)
        }
        .toolbar {
            if !document.readOnly {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { document.save() }
                        .disabled(!document.dirty)
                }
            }
        }
        .sheet(item: $editing) { child in
            PlistValueEditor(node: child, document: document, showsKey: node.kind == .dictionary,
                             takenKeys: Set(node.children.filter { $0 !== child }.map(\.key)))
        }
        .sheet(isPresented: $adding) {
            PlistAddView(parent: node, document: document)
        }
    }

    @ViewBuilder
    private func row(_ child: PlistNode, label: String) -> some View {
        Group {
            if child.kind.isContainer {
                NavigationLink {
                    PlistContainerView(node: child, document: document)
                        .navigationTitle(label)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    PlistRow(node: child, label: label)
                }
            } else if child.kind == .boolean {
                PlistBoolRow(node: child, document: document, label: label)
            } else {
                Button {
                    editing = child
                } label: {
                    PlistRow(node: child, label: label)
                }
                .tint(.primary)
            }
        }
        .contextMenu {
            if node.kind == .dictionary && !document.readOnly {
                Button {
                    editing = child
                } label: {
                    Label(child.kind.isContainer ? "Rename" : "Edit", systemImage: "pencil")
                }
            }
            Button {
                UIPasteboard.general.string = child.summary
            } label: {
                Label("Copy Value", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct PlistRow: View {
    @ObservedObject var node: PlistNode
    let label: String

    var body: some View {
        HStack {
            PlistLabel(label: label, kind: node.kind)
            Spacer()
            Text(node.summary)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct PlistBoolRow: View {
    @ObservedObject var node: PlistNode
    @ObservedObject var document: PlistDocument
    let label: String

    var body: some View {
        Toggle(isOn: Binding(get: { node.bool }, set: {
            node.bool = $0
            document.changed()
        })) {
            PlistLabel(label: label, kind: node.kind)
        }
        .disabled(document.readOnly)
    }
}

private struct PlistLabel: View {
    let label: String
    let kind: PlistKind

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
            Text(kind.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PlistValueEditor: View {
    @ObservedObject var node: PlistNode
    @ObservedObject var document: PlistDocument
    let showsKey: Bool
    let takenKeys: Set<String>

    @Environment(\.dismiss) private var dismiss

    @State private var key = ""
    @State private var string = ""
    @State private var numberText = ""
    @State private var date = Date()
    @State private var hex = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if showsKey {
                    Section("Key") {
                        TextField("Key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                if !node.kind.isContainer {
                    Section {
                        switch node.kind {
                        case .string:
                            TextField("Value", text: $string, axis: .vertical)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        case .number:
                            TextField("Value", text: $numberText)
                                .keyboardType(.numbersAndPunctuation)
                        case .date:
                            DatePicker("Value", selection: $date)
                        case .data:
                            TextField("Hex", text: $hex, axis: .vertical)
                                .font(.system(.footnote, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        default:
                            EmptyView()
                        }
                    } header: {
                        Text(node.kind.title)
                    }
                }
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle(showsKey ? node.key : String(localized: "Edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: apply)
                        .disabled(document.readOnly)
                }
            }
        }
        .onAppear {
            key = node.key
            string = node.string
            numberText = node.number.stringValue
            date = node.date
            hex = node.data.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
    }

    private func apply() {
        if showsKey {
            guard !key.isEmpty else { error = String(localized: "The key can't be empty."); return }
            guard !takenKeys.contains(key) else { error = String(localized: "That key already exists."); return }
        }
        switch node.kind {
        case .number:
            let text = numberText.trimmingCharacters(in: .whitespaces)
            if let integer = Int64(text) {
                node.number = NSNumber(value: integer)
            } else if let real = Double(text) {
                node.number = NSNumber(value: real)
            } else {
                error = String(localized: "Enter a number.")
                return
            }
        case .data:
            let digits = hex.filter { !$0.isWhitespace }
            guard digits.count % 2 == 0, let bytes = parseHex(digits) else {
                error = String(localized: "Enter pairs of hex digits.")
                return
            }
            node.data = bytes
        case .string: node.string = string
        case .date: node.date = date
        default: break
        }
        if showsKey { node.key = key }
        document.changed()
        dismiss()
    }

    private func parseHex(_ digits: String) -> Data? {
        var data = Data(capacity: digits.count / 2)
        var index = digits.startIndex
        while index < digits.endIndex {
            let next = digits.index(index, offsetBy: 2)
            guard let byte = UInt8(digits[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}

private struct PlistAddView: View {
    @ObservedObject var parent: PlistNode

    @ObservedObject var document: PlistDocument
    @Environment(\.dismiss) private var dismiss

    @State private var key = ""
    @State private var kind = PlistKind.string
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if parent.kind == .dictionary {
                    TextField("Key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Picker("Type", selection: $kind) {
                    ForEach(PlistKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Add Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                }
            }
        }
    }

    private func add() {
        if parent.kind == .dictionary {
            guard !key.isEmpty else { error = String(localized: "The key can't be empty."); return }
            guard !parent.children.contains(where: { $0.key == key }) else {
                error = String(localized: "That key already exists.")
                return
            }
        }
        parent.children.append(PlistNode(key: key, kind: kind))
        document.changed()
        dismiss()
    }
}
