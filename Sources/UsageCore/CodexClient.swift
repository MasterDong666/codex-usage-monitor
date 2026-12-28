import Foundation
import Security
import Darwin

enum Executable {
    static func resolve() throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = ["/Applications", home.appendingPathComponent("Applications").path].flatMap { apps in
            [apps + "/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
             apps + "/Codex.app/Contents/Resources/codex",
             apps + "/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"]
        } + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", home.appendingPathComponent(".local/bin/codex").path]
        var found = false
        for path in paths where FileManager.default.isExecutableFile(atPath: path) {
            found = true
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            if trusted(url) { return url }
        }
        throw found ? MonitorError.untrustedCLI : MonitorError.missingCLI
    }
    static func trusted(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        let rule = #"anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2" and identifier "codex""#
        return SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess
            && SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess
            && code != nil && requirement != nil
            && SecStaticCodeCheckValidity(code!, flags, requirement) == errSecSuccess
    }
}

// The blocking pipe reader always runs on a worker queue. Cancellation is polled even
// when the peer never writes a newline, including during a browser sign-in.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func stop() { lock.withLock { stopped = true } }
    var cancelled: Bool { lock.withLock { stopped } }
}

final class RPCSession {
    typealias Object = [String: Any]
    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let flag: StopFlag
    private var buffer = Data()
    private var nextId = 0
    private var pending: [Object] = []
    private var closed = false
    private var deadline: TimeInterval = 0
    private var time: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(executable: URL, home: URL, isolated: Bool, flag: StopFlag, timeout: TimeInterval = 25) throws {
        self.flag = flag
        deadline = time + timeout
        child.executableURL = executable
        var args = ["app-server", "-c", "analytics.enabled=false", "-c", "feedback.enabled=false",
                    "-c", #"chatgpt_base_url="https://chatgpt.com/backend-api/""#]
        if isolated { args += ["-c", #"cli_auth_credentials_store="keyring""#] }
        child.arguments = args
        let sys = ProcessInfo.processInfo.environment
        var values = sys.filter { ["HOME", "USER", "TMPDIR", "LOGNAME", "LANG"].contains($0.key) }
        values["CODEX_HOME"] = home.path
        values["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        child.environment = values
        child.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw MonitorError.launch }
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            _ = try call("initialize", ["clientInfo": ["name": "codex_usage_monitor", "title": "Codex Radar", "version": "1.0.0"]])
            try send(["method": "initialized", "params": Object()])
        } catch { close(); throw error }
    }
    func limitRemainingTime(to seconds: TimeInterval) { deadline = min(deadline, time + seconds) }
    func close() {
        if closed { return }
        closed = true
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        for _ in 0..<20 where child.isRunning { usleep(15_000) }
        if child.isRunning { child.terminate() }
        for _ in 0..<20 where child.isRunning { usleep(15_000) }
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }
    deinit { close() }

    private func send(_ payload: Object) throws {
        guard child.isRunning else { throw MonitorError.interrupted }
        var bytes = try JSONSerialization.data(withJSONObject: payload)
        bytes.append(0x0A)
        do { try input.fileHandleForWriting.write(contentsOf: bytes) }
        catch { throw MonitorError.interrupted }
    }
    private func receive() throws -> Object {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            if flag.cancelled { throw MonitorError.loginCancelled }
            guard time < deadline else { throw MonitorError.timedOut }
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                if line.isEmpty { continue }
                guard let message = try? JSONSerialization.jsonObject(with: line) as? Object else { throw MonitorError.invalidResponse }
                return message
            }
            guard buffer.count < 4_194_304 else { throw MonitorError.invalidResponse }
            var pollFD = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let status = poll(&pollFD, 1, 200)
            if status == 0 || (status < 0 && errno == EINTR) { continue }
            guard status > 0 else { throw MonitorError.interrupted }
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw MonitorError.interrupted }
            buffer.append(chunk, count: count)
        }
    }
    static func error(_ payload: Object) -> MonitorError {
        let msg = (payload["message"] as? String ?? "").lowercased()
        if msg.contains("keyring") || msg.contains("keychain") { return .keyring }
        if msg.contains("401") || msg.contains("unauthorized") || msg.contains("not logged") || msg.contains("sign in") { return .notSignedIn }
        if msg.contains("429") || msg.contains("too many requests") { return .busy }
        if payload["code"] as? Int == -32601 { return .invalidResponse }
        return .connection
    }
    func call(_ method: String, _ params: Object = [:]) throws -> Object {
        nextId += 1
        try send(["id": nextId, "method": method, "params": params])
        while true {
            let message = try receive()
            if let name = message["method"] as? String {
                if name == "account/login/completed", let p = message["params"] as? Object, pending.count < 4 { pending.append(p) }
                continue
            }
            guard message["id"] as? Int == nextId else { continue }
            if let failure = message["error"] as? Object { throw Self.error(failure) }
            guard let result = message["result"] as? Object else { throw MonitorError.invalidResponse }
            return result
        }
    }
    func decode<T: Decodable>(_ type: T.Type, _ method: String, _ params: Object = [:]) throws -> T {
        let payload = try call(method, params)
        do { return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: payload)) }
        catch { throw MonitorError.invalidResponse }
    }
    static func loginURL(_ string: String) throws -> URL {
        guard let url = URL(string: string), url.scheme == "https", url.host?.lowercased() == "auth.openai.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { throw MonitorError.loginFailed }
        return url
    }
    func login(open: @Sendable (URL) -> Void) throws {
        let result = try call("account/login/start", ["type": "chatgpt"])
        guard let id = result["loginId"] as? String, let address = result["authUrl"] as? String else { throw MonitorError.loginFailed }
        do {
            let url = try Self.loginURL(address)
            open(url)
            deadline = time + 300
            while true {
                let p: Object
                if !pending.isEmpty { p = pending.removeFirst() }
                else {
                    let message = try receive()
                    guard message["method"] as? String == "account/login/completed", let params = message["params"] as? Object else { continue }
                    p = params
                }
                guard p["loginId"] as? String == id else { continue }
                guard p["success"] as? Bool == true else {
                    if (p["error"] as? String)?.lowercased().contains("keyring") == true { throw MonitorError.keyring }
                    throw MonitorError.loginFailed
                }
                deadline = time + 25
                return
            }
        } catch {
            try? send(["id": nextId + 1, "method": "account/login/cancel", "params": ["loginId": id]])
            throw error
        }
    }
}

public struct CodexClient: Sendable {
    public let store: LocalStore
    public init(store: LocalStore) { self.store = store }

    func run<T: Sendable>(_ profile: Profile, _ body: @escaping @Sendable (RPCSession) throws -> T) async throws -> T {
        let flag = StopFlag()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { cont in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        let path = try Executable.resolve()
                        let home = try store.home(profile)
                        if flag.cancelled { throw MonitorError.loginCancelled }
                        let session = try RPCSession(executable: path, home: home, isolated: !profile.isDefault, flag: flag)
                        let value: T
                        do { value = try body(session) }
                        catch { session.close(); throw error }
                        session.close()
                        cont.resume(returning: value)
                    } catch { cont.resume(throwing: error) }
                }
            }
        }, onCancel: { flag.stop() })
    }

    public func read(_ profile: Profile, salt: String, bound: AccountBinding?, daily: Bool) async throws -> Reading {
        try await run(profile) { session in
            try Self.read(session, salt: salt, bound: bound, daily: daily)
        }
    }
    static func read(_ session: RPCSession, salt: String, bound: AccountBinding?, daily: Bool) throws -> Reading {
        let account = try session.decode(AccountInfo.self, "account/read", ["refreshToken": false])
        let principal = try account.principal(salt: salt)
        if let previous = bound?.principal, previous != principal {
            throw principal == nil ? MonitorError.noIdentity : MonitorError.changedIdentity
        }
        let limits = try session.decode(QuotaResponse.self, "account/rateLimits/read", ["excludeResetCreditDetails": true])
        let identity = try AccountBinding(principal: principal, workspaceId: limits.accountId, salt: salt)
        try bound?.validate(identity)
        let snapshot = limits.snapshot(plan: account.account?.planType)
        let ending = try session.decode(AccountInfo.self, "account/read", ["refreshToken": false])
        guard try ending.principal(salt: salt) == principal else { throw MonitorError.changedIdentity }
        var activity: Activity?
        if daily {
            // Losing the optional activity endpoint must not invalidate a confirmed quota.
            session.limitRemainingTime(to: 8)
            if let dailyResult = try? session.decode(Activity.self, "account/usage/read"),
               let final = try? session.decode(AccountInfo.self, "account/read", ["refreshToken": false]) {
                guard try final.principal(salt: salt) == principal else { throw MonitorError.changedIdentity }
                activity = dailyResult
            }
        }
        return Reading(binding: identity, snapshot: snapshot, activity: activity)
    }
    public func login(_ profile: Profile, open: @escaping @Sendable (URL) -> Void) async throws {
        guard !profile.isDefault else { throw MonitorError.unsafePath }
        try await run(profile) { try $0.login(open: open) }
    }
    public func logout(_ profile: Profile) async throws {
        guard !profile.isDefault else { throw MonitorError.unsafePath }
        try await run(profile) { session in
            _ = try session.call("account/logout")
            let after = try session.decode(AccountInfo.self, "account/read", ["refreshToken": false])
            guard after.account == nil else { throw MonitorError.cleanup }
        }
    }
}
