import AppKit
import SwiftUI
import UsageCore

struct AccountState {
    var cache: CachedAccount
    var problem: MonitorError?
    var inProgress = false
    var checkedThisLaunch = false
    var nextRefresh = Date.distantPast
    var failedAttempts = 0
    var localError: String?
    var locked: Bool { cache.identityLocked == true || problem?.hidesData == true || problem == .storage }
    var snapshot: Snapshot? { locked ? nil : cache.last }
    var isCached: Bool { !checkedThisLaunch || problem != nil }
}

enum SectionID: String, CaseIterable {
    case accounts = "账号"
    case history = "使用历史"
    case radar = "X 动态"
    case preferences = "设置"
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var settings: MonitorSettings
    @Published var accounts: [UUID: AccountState] = [:]
    @Published var now = Date()
    @Published var issue: String?
    let services = SystemServices()
    @Published var selectedID: UUID?
    @Published var section = SectionID.accounts
    @Published var signingIn: UUID?
    @Published var deleting: Set<UUID> = []
    @Published var historyRevision = 0
    @Published var authURL: URL?
    var loginTask: Task<Void, Never>?
    let store: LocalStore
    let client: CodexClient
    @Published var radar = RadarArchive()
    @Published var radarError: String?
    @Published var radarBusy = false
    @Published var verifying: Set<String> = []
    var radarTask: Task<Void, Never>?
    var radarTimer: Timer?
    var verificationTask: Task<Void, Never>?
    var showRadar: () -> Void = {}
    var showPreferences: () -> Void = {}
    var showHistory: (UUID?) -> Void = { _ in }
    var showAccounts: () -> Void = {}
    var refreshTasks: [UUID: Task<Void, Never>] = [:]
    private var pending: [UUID] = []
    private var timer: Timer?
    private var started = false
    var isRefreshing: Bool { !refreshTasks.isEmpty || !pending.isEmpty }
    var profiles: [Profile] {
        settings.pins + settings.profiles.filter { !$0.pinned }
    }
    init(store: LocalStore) throws {
        self.store = store
        self.client = CodexClient(store: store)
        let config = try store.settings()
        self.settings = config
        try store.saveSettings(config)
        do { radar = try store.radarArchive() }
        catch { radarError = "X 历史无法读取，已保留原记录。请检查文件与权限后重试。" }
        for p in config.profiles {
            do {
                let cache = try store.cached(p.id)
                accounts[p.id] = AccountState(cache: cache, problem: cache.identityLocked == true ? .noIdentity : nil)
            }
            catch {
                accounts[p.id] = AccountState(cache: CachedAccount(), problem: .storage,
                    localError: "保留了无法读取的本机记录，未覆盖原文件。")
            }
        }
    }
    @discardableResult
    func update(_ transform: (inout MonitorSettings) -> Void) -> Bool {
        var next = settings
        transform(&next)
        do {
            try store.saveSettings(next)
            settings = next
            return true
        } catch { issue = MonitorError.storage.localizedDescription; return false }
    }
    func start() {
        guard !started else { return }
        started = true
        services.refresh()
        if settings.radarInterval > 0 { checkRadar() }
        if settings.refreshMinutes > 0 { refresh() } else { tick() }
    }
    func stop() {
        started = false
        radarTask?.cancel()
        radarTimer?.invalidate()
        verificationTask?.cancel()
        loginTask?.cancel()
        timer?.invalidate()
        pending.removeAll()
        refreshTasks.values.forEach { $0.cancel() }
    }
    func refreshActivity(_ id: UUID) {
        guard accounts[id]?.inProgress == false else { return }
        accounts[id]?.cache.activityAttempt = nil
        refresh(id)
    }
    func refresh(_ id: UUID? = nil) {
        now = .now
        for p in profiles where id == nil || p.id == id {
            enqueue(p.id)
        }
        drain()
    }
    private func enqueue(_ id: UUID) {
        guard var state = accounts[id], state.problem != .storage, !state.inProgress,
              !pending.contains(id), refreshTasks[id] == nil else { return }
        state.inProgress = true
        accounts[id] = state
        pending.append(id)
    }
    func drain() {
        while refreshTasks.count < 2 && !pending.isEmpty {
            let id = pending.removeFirst()
            guard let profile = settings.profiles.first(where: { $0.id == id }), let state = accounts[id] else { continue }
            let daily = settings.keepHistory && (state.cache.activityAttempt?.timeIntervalSinceNow ?? -.infinity) < -3600
            refreshTasks[id] = Task {
                do {
                    let data = try await client.read(profile, salt: settings.salt, bound: state.cache.binding, daily: daily)
                    if !Task.isCancelled { accept(data, for: profile, requestedDaily: daily) }
                } catch {
                    if !Task.isCancelled { failure(error as? MonitorError ?? .connection, id: id) }
                }
                refreshTasks[id] = nil
                drain()
            }
        }
        schedule()
    }
    func accept(_ reading: Reading, for profile: Profile, requestedDaily: Bool) {
        let id = profile.id
        guard var state = accounts[id] else { return }
        for (other, existing) in accounts where other != id {
            if existing.cache.binding?.sameAccount(as: reading.binding) == true {
                failure(.duplicate, id: id)
                return
            }
        }
        let events = state.cache.alerts.observe(reading.snapshot)
        state.cache.binding = reading.binding
        state.cache.identityLocked = nil
        state.cache.last = reading.snapshot
        state.inProgress = false
        state.checkedThisLaunch = true
        state.failedAttempts = 0
        state.problem = nil
        state.localError = nil
        if requestedDaily && settings.keepHistory {
            state.cache.activityAttempt = .now
            if let activity = reading.activity {
                state.cache.activity = activity
                state.cache.activityDate = state.cache.activityAttempt
            }
        }
        now = .now
        state.nextRefresh = nextDate(from: now, state: state)
        do { try store.saveCache(state.cache, for: id) }
        catch { state.localError = MonitorError.storage.localizedDescription }
        if settings.keepHistory && state.localError == nil {
            do {
                try History(store: store, id: id).add(reading.snapshot)
                historyRevision += 1
            } catch { state.localError = "无法写入额度历史，请检查磁盘空间与权限。" }
        }
        if settings.alerts, let current = settings.profiles.first(where: { $0.id == id }) {
            services.notify(events, profile: current)
        }
        accounts[id] = state
    }
    func failure(_ why: MonitorError, id: UUID) {
        guard var state = accounts[id] else { return }
        state.problem = why
        if why.hidesData, state.cache.binding != nil, state.cache.identityLocked != true {
            state.cache.identityLocked = true
            do { try store.saveCache(state.cache, for: id) }
            catch { state.localError = MonitorError.storage.localizedDescription }
        }
        state.inProgress = false
        state.failedAttempts = min(state.failedAttempts + 1, 8)
        now = .now
        state.nextRefresh = nextDate(from: now, state: state)
        accounts[id] = state
    }
    private func nextDate(from date: Date, state: AccountState) -> Date {
        guard settings.refreshMinutes > 0 else { return .distantFuture }
        let base = Double(settings.refreshMinutes * 60)
        if let issue = state.problem {
            let minimum: Double = issue.hidesData ? 900 : issue == .busy ? 300 : 60
            return date.addingTimeInterval(min(3600, max(minimum, base * pow(2, Double(state.failedAttempts - 1)))))
        }
        let soonest = state.snapshot?.windows.compactMap(\.reset).filter { $0 > date }.min()
        let interval = date.addingTimeInterval(base)
        return min(interval, soonest?.addingTimeInterval(3) ?? .distantFuture)
    }
    func interval(_ minutes: Int) {
        guard update({ $0.refreshMinutes = minutes }) else { return }
        for (id, state) in accounts { accounts[id]?.nextRefresh = nextDate(from: .now, state: state) }
        schedule()
    }
    func tick(wake: Bool = false) {
        now = .now
        if settings.refreshMinutes > 0 {
            for (id, state) in accounts where state.nextRefresh <= now || (wake && state.problem == nil && (state.snapshot?.date.timeIntervalSinceNow ?? -.infinity) < -60) {
                enqueue(id)
            }
        }
        drain()
    }
    func schedule() {
        timer?.invalidate()
        guard started else { return }
        var date = Date.distantFuture
        for state in accounts.values where !state.inProgress && state.problem != .storage {
            if settings.refreshMinutes > 0 { date = min(state.nextRefresh, date) }
            // In manual mode a past deadline invalidates the value, without contacting the service.
            for w in state.snapshot?.windows ?? [] {
                if let reset = w.reset, reset > now { date = min(date, reset) }
            }
        }
        guard date != .distantFuture else { return }
        let t = Timer(fire: max(date, Date().addingTimeInterval(0.5)), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = min(10, max(0, date.timeIntervalSinceNow / 10))
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
