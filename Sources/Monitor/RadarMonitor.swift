import AppKit
import UsageCore

extension MonitorModel {
    var radarAlerts: Bool { settings.radarAlerts ?? false }
    var radarNext: Date? {
        guard settings.radarInterval > 0 else { return nil }
        let delay = radar.nextDelay(minutes: settings.radarInterval)
        return min(.now, radar.lastAttempt ?? .distantPast).addingTimeInterval(delay)
    }

    func radarInterval(_ minutes: Int) {
        guard update({ $0.radarMinutes = min(1440, max(0, minutes)) }) else { return }
        if minutes == 0 { radarTask?.cancel() }
        scheduleRadar()
    }

    func scheduleRadar() {
        radarTimer?.invalidate()
        guard !radarBusy, let next = radarNext else { return }
        let date = radarError == nil ? next : Date().addingTimeInterval(60)
        if date <= .now { checkRadar(); return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkRadar() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        radarTimer = timer
    }

    func checkRadar() {
        guard !radarBusy else { return }
        radarTimer?.invalidate()
        if radarError != nil {
            do { radar = try store.radarArchive(); radarError = nil }
            catch { scheduleRadar(); return }
        }
        radarBusy = true
        radarTask = Task { [weak self] in
            guard let self else { return }
            defer {
                radarBusy = false
                radarTask = nil
                if !Task.isCancelled { scheduleRadar() }
            }
            do {
                let result = try await RadarScan.read(previous: radar)
                try Task.checkCancellation()
                receive(result)
            } catch {
                guard !Task.isCancelled else { return }
                var next = radar
                next.failure(at: .now)
                _ = commitRadar(next)
            }
        }
    }

    func receive(_ scan: RadarScan) {
        now = .now
        var next = radar
        let messages = next.ingest(scan, at: now, minutes: settings.radarInterval)
        // Persist first, so the next poll, relaunch or mirror switch cannot replay an alert.
        guard commitRadar(next) else { return }
        for item in messages where radarAlerts { services.sendRadar(item) }
        let ids = Set(messages.filter(\.confirmsReset).map(\.id))
        if !ids.isEmpty { verifyRadar(ids) }
    }

    @discardableResult
    private func commitRadar(_ next: RadarArchive) -> Bool {
        do {
            try store.saveRadar(next)
            radar = next
            radarError = nil
            return true
        } catch {
            radarError = "无法写入 X 历史，已暂停推送以避免重复。请检查磁盘与权限。"
            return false
        }
    }

    func forgetRadarAccount(_ id: UUID) {
        var next = radar
        guard next.checks.values.contains(where: { $0.outcomes[id] != nil }) else { return }
        for key in next.checks.keys { next.checks[key]?.outcomes[id] = nil }
        commitRadar(next)
    }

    /// Reuse the official, identity-checked reader. A request that was already
    /// running at the time of an announcement is never the post-event reading.
    func verifyRadar(_ ids: Set<String>) {
        let targets = profiles.prefix(2).map(\.id)
        let before = Dictionary(uniqueKeysWithValues: targets.compactMap { id -> (UUID, Snapshot)? in
            guard let state = accounts[id], !state.isCached, let snapshot = state.snapshot else { return nil }
            return (id, snapshot)
        })
        let previous = verificationTask
        let active = targets.compactMap { refreshTasks[$0] }
        verifying.formUnion(ids)
        verificationTask = Task {
            defer { verifying.subtract(ids) }
            await previous?.value
            for read in active { await read.value }
            guard !Task.isCancelled else { return }
            let began = Date()
            for id in targets where accounts[id] != nil { refresh(id) }
            while !Task.isCancelled, targets.contains(where: { accounts[$0]?.inProgress == true }),
                  let read = refreshTasks.values.first {
                await read.value
            }
            guard !Task.isCancelled else { return }
            var outcomes = [UUID: RadarCheck.Outcome]()
            for id in targets {
                guard let state = accounts[id] else { continue }
                let after = state.snapshot.flatMap { !state.isCached && $0.date >= began ? $0 : nil }
                outcomes[id] = RadarCheck.compare(before: before[id], after: after)
            }
            guard !ids.isEmpty, radarError == nil else { return }
            var next = radar
            for id in ids where next.items.contains(where: { $0.id == id }) {
                next.checks[id] = RadarCheck(date: .now, outcomes: outcomes)
            }
            commitRadar(next)
        }
    }
}
