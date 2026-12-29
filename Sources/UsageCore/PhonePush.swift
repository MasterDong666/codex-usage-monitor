import Foundation

public enum PhonePushError: LocalizedError {
    case address, secret, originConflict, unauthorized, rateLimited, notConfigured, rejected, response, offline, keychain

    public var errorDescription: String? {
        switch self {
        case .address: "请填写自己的 HTTPS Worker 根地址，不含端口、路径或参数。"
        case .secret: "配对密钥应为 64 个小写十六进制字符。请使用部署时生成的密钥。"
        case .originConflict: "此 Mac 已配对其他 Worker，请重新打开面板并先移除原配对。"
        case .unauthorized: "认证失败。请核对 Worker 地址和配对密钥。"
        case .rateLimited: "请求过于频繁，请稍后再试。"
        case .notConfigured: "云端服务未就绪，请检查部署和 Worker 密钥。"
        case .rejected: "云端暂时无法完成请求，请检查 Worker 和 Bark 配置。"
        case .response: "Worker 响应无效。请检查地址和服务版本。"
        case .offline: "无法连接 Worker，请检查网络和部署状态。"
        case .keychain: "无法访问本机钥匙串，请解锁并允许 Codex Radar 访问。"
        }
    }
}

/// One immutable origin per secret. The caller cannot supply a destination to an
/// authenticated request. Never restore just the secret into an editable form.
public struct PhonePairing: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let address: String
    let secret: String

    public var description: String { "PhonePairing(<redacted>)" }
    public var debugDescription: String { description }

    public init(address: String, secret: String) throws {
        // Validate raw input before Foundation can normalize escapes, Unicode
        // lookalikes, URL separators or userinfo into a different origin.
        let label = #"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"#
        let pattern = #"\Ahttps://\#(label)\.\#(label)\.workers\.dev/?\z"#
        guard address.utf8.count <= 148, address.utf8.allSatisfy({ $0 < 128 }),
              address.range(of: pattern, options: .regularExpression) != nil,
              !address.contains("://xn--"), !address.contains(".xn--") else { throw PhonePushError.address }
        guard secret.utf8.count == 64, secret.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw PhonePushError.secret }
        self.address = address.hasSuffix("/") ? String(address.dropLast()) : address
        self.secret = secret
    }

    public enum Action: Sendable { case status, test }

    func request(_ action: Action) -> URLRequest {
        let path = action == .test ? "/v1/test" : "/v1/status"
        var request = URLRequest(url: URL(string: address + path)!)
        request.httpMethod = action == .test ? "POST" : "GET"
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    public func fetch(_ action: Action) async throws -> PhonePushStatus {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: PhonePushNoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let request = request(action)
        do {
            let (stream, response) = try await session.bytes(for: request)
            try Self.validate(response, for: request)
            var data = Data()
            for try await byte in stream {
                guard data.count < Self.byteLimit else { throw PhonePushError.response }
                data.append(byte)
            }
            try Task.checkCancellation()
            return try PhonePushStatus.decode(data)
        } catch let error as PhonePushError {
            throw error
        } catch {
            // Keep networking errors and remote bodies out of the UI and logs.
            throw PhonePushError.offline
        }
    }

    static let byteLimit = 8192
    static func validate(_ response: URLResponse, for request: URLRequest) throws {
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw PhonePushError.response }
        switch http.statusCode {
        case 200:
            guard http.mimeType == "application/json", http.expectedContentLength <= byteLimit
            else { throw PhonePushError.response }
        case 401, 403: throw PhonePushError.unauthorized
        case 429: throw PhonePushError.rateLimited
        case 503: throw PhonePushError.notConfigured
        case 500...599: throw PhonePushError.rejected
        default: throw PhonePushError.response
        }
    }
}

private final class PhonePushNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct PhonePushStatus: Decodable, Sendable {
    public enum Failure: String, Decodable, Sendable { case feed, push }

    private let ok: Bool
    public let configured: Bool
    public let lastAttempt: Date?
    public let lastSuccess: Date?
    public let lastPush: Date?
    public let lastTest: Date?
    public let source: RadarSource?
    public let failures: Int
    public let pending: Int
    public let error: Failure?
    public let intervalMinutes: Int

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let status = try? decoder.decode(Self.self, from: data), status.ok,
              (1...1440).contains(status.intervalMinutes), status.failures >= 0, status.pending >= 0,
              [status.lastAttempt, status.lastSuccess, status.lastPush, status.lastTest]
                .compactMap({ $0 }).allSatisfy({ (0...253402300799).contains($0.timeIntervalSince1970) })
        else { throw PhonePushError.response }
        return status
    }

    public enum Health: Equatable, Sendable { case unconfigured, waiting, feedIssue, pushIssue, stale, running }

    public func health(at now: Date) -> Health {
        if !configured { return .unconfigured }
        if error == .push || pending > 0 { return .pushIssue }
        if error == .feed || failures > 0 { return .feedIssue }
        guard let lastSuccess else { return .waiting }
        let age = now.timeIntervalSince(lastSuccess)
        guard (-300...Double(intervalMinutes * 3 * 60)).contains(age) else { return .stale }
        return .running
    }
}
