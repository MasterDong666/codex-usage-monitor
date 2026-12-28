import Foundation
import Darwin

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public let isDefault: Bool
    public var pinned: Bool
    public var preference: String?
    public init(id: UUID = UUID(), name: String, isDefault: Bool, pinned: Bool = true) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.pinned = pinned
    }
    public var shortName: String {
        let stripped = name.replacingOccurrences(of: " ", with: "")
        if stripped.count <= 3 { return stripped }
        return String(stripped.prefix(stripped.utf8.count == stripped.count ? 4 : 2))
    }
}

public enum MenuLayout: String, Codable, CaseIterable, Sendable {
    case automatic, horizontal, stacked, icon
}

public struct MonitorSettings: Codable, Equatable, Sendable {
    public var salt = UUID().uuidString
    public var profiles: [Profile] = []
    public var refreshMinutes = 5
    public var alerts = false
    public var showNames = true
    public var menuLayout: MenuLayout? // Absent in settings saved before 1.1.
    public var radarMinutes: Int?
    public var radarAlerts: Bool?
    public var radarInterval: Int { min(1440, max(0, radarMinutes ?? 0)) }
    public var keepHistory = true
    public init() {}
    public var pins: [Profile] { Array(profiles.filter(\.pinned).prefix(2)) }
    public mutating func setPin(_ id: UUID, to value: Bool) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        if value && !profiles[i].pinned && pins.count >= 2 {
            if let last = profiles.lastIndex(where: \.pinned) { profiles[last].pinned = false }
        }
        profiles[i].pinned = value
    }
}

public struct CachedAccount: Codable, Sendable {
    public var binding: AccountBinding?
    public var last: Snapshot?
    public var activity: Activity?
    public var activityDate: Date?
    public var activityAttempt: Date?
    public var identityLocked: Bool?
    public var alerts = AlertState()
    public init() {}
}

public struct LocalStore: Sendable {
    public let root: URL
    public init(root: URL? = nil) throws {
        let base = try root ?? FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Codex Radar Community", isDirectory: true)
        self.root = base
        try Self.ensurePrivate(base)
    }
    static func ensurePrivate(_ url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            do {
                try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            } catch {
                if !fm.fileExists(atPath: url.path) { throw MonitorError.storage }
            }
        }
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == geteuid() else { throw MonitorError.unsafePath }
        if s.st_mode & 0o077 != 0 && chmod(url.path, 0o700) != 0 { throw MonitorError.unsafePath }
    }
    private func read<T: Decodable>(_ url: URL, or fallback: T) throws -> T {
        var s = stat()
        if lstat(url.path, &s) != 0 {
            guard errno == ENOENT else { throw MonitorError.storage }
            return fallback
        }
        guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1, s.st_size < 16_777_216, s.st_uid == geteuid() else { throw MonitorError.unsafePath }
        guard s.st_mode & 0o077 == 0 || chmod(url.path, 0o600) == 0 else { throw MonitorError.storage }
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: url)) }
        catch { throw MonitorError.storage }
    }
    private func save<T: Encodable>(_ data: T, to url: URL) throws {
        do {
            try JSONEncoder().encode(data).write(to: url, options: .atomic)
            guard chmod(url.path, 0o600) == 0 else { throw MonitorError.storage }
        } catch { throw MonitorError.storage }
    }
    public func settings() throws -> MonitorSettings {
        let settings = try read(root.appendingPathComponent("settings.json"), or: MonitorSettings())
        guard Set(settings.profiles.map(\.id)).count == settings.profiles.count,
              settings.profiles.filter(\.isDefault).count <= 1, !settings.salt.isEmpty,
              settings.refreshMinutes >= 0, settings.refreshMinutes <= 1440 else { throw MonitorError.storage }
        return settings
    }
    public func saveSettings(_ value: MonitorSettings) throws {
        try save(value, to: root.appendingPathComponent("settings.json"))
    }
    public func radarArchive() throws -> RadarArchive {
        let value = try read(root.appendingPathComponent("radar.json"), or: RadarArchive())
        guard value.items.allSatisfy({ RadarPost.url(for: $0.id) != nil }) else { throw MonitorError.storage }
        return value
    }
    public func saveRadar(_ value: RadarArchive) throws {
        try save(value, to: root.appendingPathComponent("radar.json"))
    }
    public func folder(_ id: UUID) throws -> URL {
        try Self.ensurePrivate(root)
        let result = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try Self.ensurePrivate(result)
        return result
    }
    public func cached(_ id: UUID) throws -> CachedAccount {
        let dir = try folder(id)
        let result = try read(dir.appendingPathComponent("account.json"), or: CachedAccount())
        if result.binding == nil && (result.last != nil || result.activity != nil || FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.sqlite3").path)) {
            throw MonitorError.storage
        }
        return result
    }
    public func saveCache(_ value: CachedAccount, for id: UUID) throws {
        try save(value, to: folder(id).appendingPathComponent("account.json"))
    }
    public func deleteFolder(_ id: UUID) throws {
        let dir = try folder(id)
        try FileManager.default.removeItem(at: dir)
    }
    public func home(_ profile: Profile) throws -> URL {
        if profile.isDefault {
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        }
        let url = try folder(profile.id).appendingPathComponent("Codex", isDirectory: true)
        try Self.ensurePrivate(url)
        if url.resolvingSymlinksInPath() == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true).resolvingSymlinksInPath() { throw MonitorError.unsafePath }
        return url
    }
}
