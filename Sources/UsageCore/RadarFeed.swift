import Foundation

public struct RadarPost: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let published: Date
    public let isReply: Bool

    public init(id: String, text: String, published: Date, isReply: Bool) {
        self.id = id
        self.text = text
        self.published = published
        self.isReply = isReply
    }

    // Neither a feed link nor an archived value can select the destination host.
    public static func url(for id: String) -> URL? {
        guard (15...20).contains(id.utf8.count), !id.hasPrefix("0"),
              id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://x.com/thsottiaux/status/\(id)")
    }

    public var url: URL { Self.url(for: id) ?? URL(string: "https://x.com/thsottiaux")! }
}

public enum RadarSource: String, CaseIterable, Codable, Sendable {
    case fx, tibo, nitter

    public var name: String {
        switch self {
        case .fx: "FxEmbed"
        case .tibo: "TiboSay RSS"
        case .nitter: "Nitter RSS"
        }
    }

    private var endpoint: URL {
        switch self {
        case .fx: URL(string: "https://api.fxtwitter.com/2/profile/thsottiaux/statuses?with_replies=true&count=20")!
        case .tibo: URL(string: "https://tibosay.com/api/codex/rss")!
        // The mizuki.st instance has a permanent HTTPS redirect to ruf.st.
        case .nitter: URL(string: "https://ruf.st/thsottiaux/with_replies/rss")!
        }
    }

    private static let limit = 1_048_576

    public func fetch() async throws -> [RadarPost] {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 18
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint)
        request.setValue("CodexRadar/1.0 (personal RSS reader)", forHTTPHeaderField: "User-Agent")
        request.setValue(self == .fx ? "application/json" : "application/rss+xml, application/xml, text/xml",
                         forHTTPHeaderField: "Accept")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Self.limit else { throw FeedError.invalid }
        if let age = http.value(forHTTPHeaderField: "Age").flatMap(Int.init), age > 3600 {
            throw FeedError.stale
        }
        if let header = http.value(forHTTPHeaderField: "Date"),
           let date = Self.feedDates().date(from: header),
           !(-300...3600).contains(Date().timeIntervalSince(date)) {
            throw FeedError.stale
        }
        // Bound decoded bytes as well as Content-Length (compressed or chunked bodies).
        var body = Data()
        for try await byte in stream {
            guard body.count < Self.limit else { throw FeedError.invalid }
            body.append(byte)
        }
        try Task.checkCancellation()
        return try decode(body, now: Date())
    }

    public func decode(_ data: Data, now: Date) throws -> [RadarPost] {
        guard !data.isEmpty, data.count <= Self.limit else { throw FeedError.invalid }
        let posts: [RadarPost]
        if self == .fx {
            posts = try Self.fxPosts(data)
        } else {
            posts = try RadarRSS(source: self).read(data, now: now)
        }
        var ids = Set<String>()
        let valid = posts.filter {
            RadarPost.url(for: $0.id) != nil && !$0.text.isEmpty && $0.text.utf8.count <= 32_768
                && $0.published.timeIntervalSince(now) <= 300 && ids.insert($0.id).inserted
        }.sorted { $0.published > $1.published }

        // A quiet account is not a stale HTTP response. Keep old posts for history.
        guard !valid.isEmpty else { throw FeedError.invalid }
        return Array(valid.prefix(200))
    }

    fileprivate static func feedDates() -> DateFormatter {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return dates
    }

    private static func fxPosts(_ data: Data) throws -> [RadarPost] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["code"] as? Int == 200, let results = json["results"] as? [[String: Any]] else {
            throw FeedError.invalid
        }
        // The profile endpoint mixes other authors' parent posts with the timeline.
        // Only top-level text belongs to this author. Never inspect quote/raw_text.
        return results.compactMap { row in
            guard row["type"] as? String == "status",
                  let author = row["author"] as? [String: Any],
                  (author["screen_name"] as? String)?.lowercased() == "thsottiaux",
                  row["reposted_by"] == nil || row["reposted_by"] is NSNull,
                  let id = row["id"] as? String,
                  let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.hasPrefix("RT @"),
                  let time = row["created_timestamp"] as? Int, time > 0 else { return nil }
            return RadarPost(id: id, text: text, published: Date(timeIntervalSince1970: Double(time)),
                             isReply: row["replying_to"] is [String: Any])
        }
    }
}

private enum FeedError: Error { case invalid, stale }

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class RadarRSS: NSObject, XMLParserDelegate {
    private let source: RadarSource
    private let dates = RadarSource.feedDates()
    private var path: [String] = []
    private var fields: [String: String] = [:]
    private var buildDate = ""
    private var posts: [RadarPost] = []

    init(source: RadarSource) {
        self.source = source
        super.init()
    }

    func read(_ data: Data, now: Date) throws -> [RadarPost] {
        guard let xml = String(data: data, encoding: .utf8), !xml.utf8.contains(0),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw FeedError.invalid }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil else { throw FeedError.invalid }
        if !buildDate.isEmpty {
            guard let build = dates.date(from: buildDate.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (-300...3600).contains(now.timeIntervalSince(build)) else { throw FeedError.stale }
        }
        return posts
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        path.append(elementName)
        if path.count > 32 { parser.abortParsing() }
        if path == ["rss", "channel", "item"] { fields.removeAll(keepingCapacity: true) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if path == ["rss", "channel", "lastBuildDate"] {
            buildDate += string
        } else if path.count == 4, path[2] == "item" {
            fields[path[3], default: ""] += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if path == ["rss", "channel", "item"], let result = item() { posts.append(result) }
        if !path.isEmpty { path.removeLast() }
    }

    private func item() -> RadarPost? {
        let fields = fields.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let link = fields["link"].flatMap(URLComponents.init(string:)),
              link.user == nil, link.password == nil, link.port == nil,
              ["http", "https"].contains(link.scheme?.lowercased() ?? ""),
              let host = link.host?.lowercased(),
              host == "x.com" || (source == .nitter && ["nitter.mizuki.st", "ruf.st"].contains(host)),
              let published = fields["pubDate"].flatMap(dates.date(from:)) else { return nil }
        let path = link.percentEncodedPath.components(separatedBy: "/")
        guard path.count == 4, path[0].isEmpty, path[1].lowercased() == "thsottiaux",
              path[2] == "status", RadarPost.url(for: path[3]) != nil else { return nil }
        let title = fields["title"] ?? ""
        let author = fields["dc:creator"] ?? fields["author"]
        guard !title.hasPrefix("RT "), author == nil || author?.lowercased() == "@thsottiaux" else { return nil }
        let text: String
        let reply: Bool
        if source == .nitter {
            // Nitter appends quoted posts and media to HTML descriptions. Its
            // plain title contains just the author's text plus the reply marker.
            guard author != nil else { return nil }
            let prefix = title.range(of: #"^R to @[a-zA-Z0-9_]+:\s*"#, options: .regularExpression)
            reply = prefix != nil
            text = prefix.map { String(title[$0.upperBound...]) } ?? title
        } else {
            // TiboSay's titles are third-party predictions. Strip parent context
            // and the service footer before the local classifier sees the text.
            guard let body = fields["description"] else { return nil }
            let marker = "💬 Replying to:"
            reply = body.contains(marker) || body.hasPrefix("@")
            text = body.components(separatedBy: marker)[0]
                .components(separatedBy: "📊 Live Dashboard:")[0]
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.hasPrefix("RT @") else { return nil }
        return RadarPost(id: path[3], text: text, published: published, isReply: reply)
    }
}
