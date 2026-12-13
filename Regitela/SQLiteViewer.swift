import SwiftUI
import Combine
import SQLite3

// Read-only: the viewer opens a copy in tmp, never the live database. Daemons keep their
// databases open in WAL mode, so the -wal file is copied too; -shm is left behind because
// it's a live shared-memory index, and SQLite rebuilds it from the WAL.

nonisolated enum SQLiteValue: Sendable {
    case null, integer(Int64), real(Double), text(String), blob(Data)

    var summary: String {
        switch self {
        case .null: return "NULL"
        case .integer(let value): return String(value)
        case .real(let value): return String(value)
        case .text(let value): return value
        case .blob(let value): return ByteCountFormatter.string(fromByteCount: Int64(value.count), countStyle: .file)
        }
    }
}

nonisolated struct SQLiteRows: Sendable {
    let columns: [String]
    let rows: [[SQLiteValue]]
}

nonisolated final class SQLiteConnection: @unchecked Sendable {
    private var db: OpaquePointer?
    private let directory: URL
    private let lock = NSLock()

    init(copying source: URL) throws {
        let files = FileManager.default
        directory = files.temporaryDirectory.appendingPathComponent("sqlite-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)

        let copy = directory.appendingPathComponent(source.lastPathComponent)
        try files.copyItem(at: source, to: copy)
        chflags(copy.path, 0)
        if files.fileExists(atPath: source.path + "-wal") {
            try files.copyItem(atPath: source.path + "-wal", toPath: copy.path + "-wal")
            chflags(copy.path + "-wal", 0)
        }

        var handle: OpaquePointer?
        // Read-write on the copy only, so SQLite can rebuild -shm and replay the WAL
        let result = sqlite3_open_v2(copy.path, &handle, SQLITE_OPEN_READWRITE, nil)
        db = handle
        guard result == SQLITE_OK else { throw error(result) }
    }

    deinit {
        sqlite3_close_v2(db)
        try? FileManager.default.removeItem(at: directory)
    }

    func query(_ sql: String) throws -> SQLiteRows {
        lock.lock()
        defer { lock.unlock() }

        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard prepared == SQLITE_OK else { throw error(prepared) }

        let count = sqlite3_column_count(statement)
        let columns = (0..<count).map { String(cString: sqlite3_column_name(statement, $0)) }
        var rows: [[SQLiteValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw error(step) }
            rows.append((0..<count).map { value(statement, $0) })
        }
        return SQLiteRows(columns: columns, rows: rows)
    }

    private func value(_ statement: OpaquePointer?, _ column: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, column))
        case SQLITE_TEXT:
            let length = Int(sqlite3_column_bytes(statement, column))
            guard let text = sqlite3_column_text(statement, column) else { return .text("") }
            return .text(String(decoding: UnsafeBufferPointer(start: text, count: length), as: UTF8.self))
        case SQLITE_BLOB:
            let length = Int(sqlite3_column_bytes(statement, column))
            guard let blob = sqlite3_column_blob(statement, column) else { return .blob(Data()) }
            return .blob(Data(bytes: blob, count: length))
        default:
            return .null
        }
    }

    private func error(_ code: Int32) -> NSError {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(code))
        return NSError(domain: "SQLite", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

final class SQLiteDatabase: ObservableObject {
    let url: URL
    @Published private(set) var connection: SQLiteConnection?
    @Published private(set) var tables: [String] = []
    @Published private(set) var views: [String] = []
    @Published private(set) var error: String?

    init(url: URL) { self.url = url }

    func open() async {
        guard connection == nil, error == nil else { return }
        let url = self.url
        do {
            let (connection, objects) = try await Task.detached {
                let connection = try SQLiteConnection(copying: url)
                let objects = try connection.query(
                    "SELECT name, type FROM sqlite_master WHERE type IN ('table', 'view') ORDER BY name COLLATE NOCASE")
                return (connection, objects)
            }.value
            for row in objects.rows {
                guard case .text(let name) = row[0], case .text(let type) = row[1] else { continue }
                if type == "view" { views.append(name) } else { tables.append(name) }
            }
            self.connection = connection
            print("sqlite: opened a copy of \(url.path), \(tables.count) tables, \(views.count) views")
        } catch {
            self.error = describeError(error)
            print("sqlite: \(url.path): \(describeError(error))")
        }
    }
}

struct SQLiteView: View {
    @StateObject private var database: SQLiteDatabase

    init(url: URL) {
        _database = StateObject(wrappedValue: SQLiteDatabase(url: url))
    }

    var body: some View {
        Group {
            if let connection = database.connection {
                if database.tables.isEmpty && database.views.isEmpty {
                    ContentUnavailableView("No Tables", systemImage: "tablecells")
                } else {
                    List {
                        if !database.tables.isEmpty {
                            Section("Tables") {
                                ForEach(database.tables, id: \.self) { name in
                                    SQLiteObjectRow(connection: connection, name: name)
                                }
                            }
                        }
                        if !database.views.isEmpty {
                            Section("Views") {
                                ForEach(database.views, id: \.self) { name in
                                    SQLiteObjectRow(connection: connection, name: name)
                                }
                            }
                        }
                    }
                }
            } else if let error = database.error {
                ContentUnavailableView("Can't Open", systemImage: "exclamationmark.triangle", description: Text(error))
                    .textSelection(.enabled)
            } else {
                ProgressView()
            }
        }
        .task { await database.open() }
    }
}

private struct SQLiteObjectRow: View {
    let connection: SQLiteConnection
    let name: String
    @State private var count: Int?

    var body: some View {
        NavigationLink {
            SQLiteTableView(connection: connection, name: name)
        } label: {
            HStack {
                Text(name)
                Spacer()
                if let count {
                    Text("\(count) rows")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task {
            guard count == nil else { return }
            let connection = self.connection
            let sql = "SELECT count(*) FROM " + SQLiteConnection.quoted(name)
            let rows = try? await Task.detached { try connection.query(sql) }.value
            if case .integer(let value)? = rows?.rows.first?.first { count = Int(value) }
        }
    }
}

private struct SQLiteTableView: View {
    let connection: SQLiteConnection
    let name: String

    @State private var columns: [String] = []
    @State private var rows: [[SQLiteValue]] = []
    @State private var loading = false
    @State private var finished = false
    @State private var error: String?
    @State private var schema: String?

    private let pageSize = 100

    var body: some View {
        List {
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            ForEach(rows.indices, id: \.self) { index in
                NavigationLink {
                    SQLiteRowView(columns: columns, values: rows[index])
                        .navigationTitle(String(localized: "Row \(index + 1)"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    cell(rows[index])
                }
                .onAppear {
                    if index == rows.count - 1 { Task { await loadMore() } }
                }
            }
            if loading {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .overlay {
            if finished && rows.isEmpty && error == nil {
                ContentUnavailableView("No Rows", systemImage: "tablecells")
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await loadSchema() }
                } label: {
                    Image(systemName: "info.circle")
                }
            }
        }
        .sheet(isPresented: Binding(get: { schema != nil }, set: { if !$0 { schema = nil } })) {
            NavigationStack {
                ScrollView {
                    Text(schema ?? "")
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle("Schema")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { schema = nil }
                    }
                }
            }
        }
        .task {
            if rows.isEmpty && !finished { await loadMore() }
        }
    }

    private func cell(_ values: [SQLiteValue]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<min(3, columns.count), id: \.self) { column in
                HStack(spacing: 6) {
                    Text(columns[column])
                        .foregroundStyle(.secondary)
                    Text(values[column].summary)
                }
                .font(.footnote)
                .lineLimit(1)
            }
        }
    }

    private func loadMore() async {
        guard !loading, !finished else { return }
        loading = true
        let connection = self.connection
        let sql = "SELECT * FROM \(SQLiteConnection.quoted(name)) LIMIT \(pageSize) OFFSET \(rows.count)"
        do {
            let page = try await Task.detached { try connection.query(sql) }.value
            columns = page.columns
            rows += page.rows
            finished = page.rows.count < pageSize
        } catch {
            self.error = describeError(error)
            finished = true
        }
        loading = false
    }

    private func loadSchema() async {
        let connection = self.connection
        let literal = "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
        let sql = "SELECT sql FROM sqlite_master WHERE name = \(literal)"
        let result = try? await Task.detached { try connection.query(sql) }.value
        if case .text(let text)? = result?.rows.first?.first {
            schema = text
        } else {
            schema = name
        }
    }
}

private struct SQLiteRowView: View {
    let columns: [String]
    let values: [SQLiteValue]

    var body: some View {
        List {
            ForEach(columns.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    Text(columns[index])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    valueView(values[index])
                }
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = copyText(values[index])
                    } label: {
                        Label("Copy Value", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func valueView(_ value: SQLiteValue) -> some View {
        switch value {
        case .null:
            Text(verbatim: "NULL")
                .foregroundStyle(.secondary)
        case .blob(let data):
            Text(blobText(data))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        default:
            Text(value.summary)
                .textSelection(.enabled)
        }
    }

    private func copyText(_ value: SQLiteValue) -> String {
        if case .blob(let data) = value { return blobText(data) }
        return value.summary
    }

    // Apps often keep property lists in blobs; show those as XML, the rest as hex
    private func blobText(_ data: Data) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        if data.starts(with: Array("bplist".utf8)),
           let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0),
           let text = String(data: xml, encoding: .utf8) {
            return size + "\n" + text
        }
        let shown = data.prefix(512)
        let hex = shown.map { String(format: "%02X", $0) }.joined(separator: " ")
        return size + "\n" + hex + (data.count > shown.count ? " …" : "")
    }
}
