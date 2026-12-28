import Foundation
import AppKit
import UsageCore

extension MonitorModel {
    func addDefault(name: String) {
        guard !settings.profiles.contains(where: \.isDefault) else { return }
        let p = Profile(name: name, isDefault: true, pinned: settings.pins.count < 2)
        guard update({ $0.profiles.append(p) }) else { return }
        accounts[p.id] = AccountState(cache: CachedAccount())
        refresh(p.id)
    }
    func addIndependent(name: String) {
        guard signingIn == nil else { return }
        let p = Profile(name: name, isDefault: false, pinned: settings.pins.count < 2)
        guard update({ $0.profiles.append(p) }) else { return }
        accounts[p.id] = AccountState(cache: CachedAccount())
        signIn(p, isNew: true)
    }
    func signIn(_ p: Profile, isNew: Bool = false) {
        guard !p.isDefault, signingIn == nil, accounts[p.id]?.inProgress == false else { return }
        issue = nil
        signingIn = p.id
        accounts[p.id]?.inProgress = true
        loginTask = Task {
            var success = false
            do {
                try await client.login(p) { [weak self] url in
                    Task { @MainActor in
                        guard let self, self.signingIn == p.id, self.loginTask?.isCancelled == false else { return }
                        self.authURL = url
                        self.openBrowser()
                    }
                }
                success = true
            } catch {
                let reason = (error as? MonitorError) ?? .loginFailed
                if reason != .loginCancelled { issue = reason.localizedDescription }
                failure(reason == .keyring ? .keyring : .notSignedIn, id: p.id)
            }
            authURL = nil
            signingIn = nil
            loginTask = nil
            accounts[p.id]?.inProgress = false
            if success { refresh(p.id) }
            else if isNew { remove(p) }
            else { schedule() }
        }
    }
    func openBrowser() {
        guard let authURL else { return }
        if !NSWorkspace.shared.open(authURL) { issue = "无法打开默认浏览器，请检查浏览器设置。" }
    }
    func remove(_ p: Profile) {
        guard accounts[p.id]?.inProgress == false, signingIn != p.id, !deleting.contains(p.id) else { return }
        guard let current = settings.profiles.first(where: { $0.id == p.id }), current.isDefault == p.isDefault else { return }
        deleting.insert(p.id)
        accounts[p.id]?.inProgress = true
        Task {
            defer {
                deleting.remove(p.id)
                accounts[p.id]?.inProgress = false
                schedule()
            }
            if !p.isDefault {
                do { try await client.logout(p) }
                catch { issue = MonitorError.cleanup.localizedDescription; return }
            }
            guard update({ s in
                s.profiles.removeAll { $0.id == p.id }
                if s.pins.isEmpty, !s.profiles.isEmpty { s.profiles[0].pinned = true }
            }) else { return }
            accounts[p.id] = nil
            forgetRadarAccount(p.id)
            services.clearNotifications(for: p.id)
            if selectedID == p.id { selectedID = profiles.first?.id }
            do { try store.deleteFolder(p.id) }
            catch { issue = "账号已从列表移除，但本机历史目录清理失败，请检查磁盘权限。" }
        }
    }
    func clearHistory(_ id: UUID) {
        guard var state = accounts[id] else { return }
        do {
            try History(store: store, id: id).erase()
            state.cache.activity = nil
            state.cache.activityDate = nil
            state.cache.activityAttempt = nil
            try store.saveCache(state.cache, for: id)
            accounts[id] = state
            historyRevision += 1
        } catch { issue = MonitorError.storage.localizedDescription }
    }
    func enableAlerts(_ enabled: Bool) {
        if !enabled {
            let previous = radarAlerts
            _ = update { $0.alerts = false; $0.radarAlerts = previous }
            return
        }
        Task {
            guard await services.enableAlerts(), update({ $0.alerts = true }) else { return }
            // If a user turns on alerts while a window is already low, notify on the
            // next confirmed read, without reporting a recovery for stale cached data.
            for id in accounts.keys {
                accounts[id]?.cache.alerts = AlertState()
                if let account = accounts[id] { try? store.saveCache(account.cache, for: id) }
            }
            refresh()
        }
    }
}
