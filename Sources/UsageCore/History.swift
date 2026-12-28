import Foundation
import SQLite3
import Darwin

public struct Sample: Equatable, Sendable, Identifiable {
    public let date: Date
    public let remaining: Double
    public let reset: Date?
    public var id: Date { date }
}

public struct Series: Sendable {
    public let key: String
    public let title: String
    public var samples: [Sample]
    public var id: String { key }
    public var minimum: Double? { samples.map(\.remaining).min() }
    // Only subtract values known to share a reset. Never guess consumption over an
    // unobserved reset, or interpolate the missing part of a window.
    public var observedDecline: Double? {
        var total: Double?
        for (a, b) in zip(samples, samples.dropFirst()) {
            guard let reset = a.reset, b.reset == reset, reset > b.date else { continue }
            total = (total ?? 0) + max(0, a.remaining - b.remaining)
        }
        return total
    }
    public func chart(maxPoints: Int = 240) -> [Sample] {
        guard samples.count > maxPoints, maxPoints >= 4 else { return samples }
        let width = Int(ceil(Double(samples.count - 2) / Double((maxPoints - 2) / 2)))
        var points = [samples[0]]
        for start in stride(from: 1, to: samples.count - 1, by: width) {
            let partition = samples[start..<min(start + width, samples.count - 1)]
            if let low = partition.min(by: { $0.remaining < $1.remaining }),
               let high = partition.max(by: { $0.remaining < $1.remaining }) {
                if low.remaining == high.remaining { points.append(low) }
                else { points.append(contentsOf: [low, high].sorted { $0.date < $1.date }) }
            }
        }
        points.append(samples[samples.count - 1])
        return points
    }
}

// Keep the database private to each account. Open connections only while sampling
// or displaying history. No periodic work is needed to compact idle databases.
public struct History: Sendable {
    public let file: URL
    public init(store: LocalStore, id: UUID) throws {
        file = try store.folder(id).appendingPathComponent("history.sqlite3")
    }
    static let retention = 90.0 * 86400
    public func add(_ snapshot: Snapshot) throws {
        let db = try Database(file)
        try db.exec("BEGIN IMMEDIATE")
        do {
            let command = try db.prepare("INSERT OR REPLACE INTO samples (stamp, key, title, remain, reset) VALUES (?, ?, ?, ?, ?)")
            defer { sqlite3_finalize(command) }
            for window in snapshot.windows {
                guard let value = window.value(at: snapshot.date) else { continue }
                sqlite3_reset(command)
                sqlite3_bind_double(command, 1, snapshot.date.timeIntervalSince1970)
                try db.bind(window.id, to: command, at: 2)
                try db.bind(snapshot.title(for: window), to: command, at: 3)
                sqlite3_bind_double(command, 4, value)
                if let reset = window.reset { sqlite3_bind_double(command, 5, reset.timeIntervalSince1970) }
                else { sqlite3_bind_null(command, 5) }
                guard sqlite3_step(command) == SQLITE_DONE else { throw MonitorError.storage }
            }
            let trim = try db.prepare("DELETE FROM samples WHERE stamp < ?")
            defer { sqlite3_finalize(trim) }
            sqlite3_bind_double(trim, 1, snapshot.date.timeIntervalSince1970 - Self.retention)
            guard sqlite3_step(trim) == SQLITE_DONE else { throw MonitorError.storage }
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
    }
    public func series(since date: Date) throws -> [Series] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let db = try Database(file)
        let query = try db.prepare("SELECT stamp, key, title, remain, reset FROM samples WHERE stamp >= ? ORDER BY stamp ASC")
        defer { sqlite3_finalize(query) }
        sqlite3_bind_double(query, 1, date.timeIntervalSince1970)
        var series: [String: Series] = [:]
        var status = sqlite3_step(query)
        while status == SQLITE_ROW {
            let stamp = Date(timeIntervalSince1970: sqlite3_column_double(query, 0))
            let key = String(cString: sqlite3_column_text(query, 1))
            let title = String(cString: sqlite3_column_text(query, 2))
            let value = sqlite3_column_double(query, 3)
            let reset = sqlite3_column_type(query, 4) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(query, 4))
            series[key, default: Series(key: key, title: title, samples: [])].samples.append(Sample(date: stamp, remaining: value, reset: reset))
            status = sqlite3_step(query)
        }
        guard status == SQLITE_DONE else { throw MonitorError.storage }
        return series.values.sorted { $0.key < $1.key }
    }
    public func erase() throws {
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let path = file.path + suffix
            if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
        }
    }
}

private final class Database {
    let handle: OpaquePointer
    init(_ file: URL) throws {
        let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw MonitorError.storage }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_uid == geteuid(), s.st_nlink == 1,
              fchmod(fd, 0o600) == 0 else { throw MonitorError.unsafePath }
        var tmp: OpaquePointer?
        // Foundation may keep /var as a symlink on macOS. Ask the OS for the actual
        // path of the checked file before SQLite enforces NOFOLLOW on every component.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0 else { throw MonitorError.storage }
        let status = sqlite3_open_v2(path, &tmp, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        guard status == SQLITE_OK, let tmp else { sqlite3_close(tmp); throw MonitorError.storage }
        handle = tmp
        sqlite3_busy_timeout(handle, 1200)
        try exec("PRAGMA trusted_schema=OFF; CREATE TABLE IF NOT EXISTS samples (stamp REAL NOT NULL, key TEXT NOT NULL, title TEXT NOT NULL, remain REAL NOT NULL, reset REAL, PRIMARY KEY (stamp, key)) WITHOUT ROWID")
    }
    deinit { sqlite3_close(handle) }
    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw MonitorError.storage }
    }
    func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw MonitorError.storage }
        return stmt
    }
    func bind(_ value: String, to stmt: OpaquePointer, at index: Int32) throws {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, index, value, -1, copy) == SQLITE_OK else { throw MonitorError.storage }
    }
}
