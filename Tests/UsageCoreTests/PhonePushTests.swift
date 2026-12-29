import Foundation
import Testing
@testable import UsageCore

private let worker = "https://radar.example.workers.dev"
private let sampleSecret = String(repeating: "ab09", count: 16)

@Test func phonePairingValidatesRawOriginAndSecret() throws {
    for address in [
        "http://radar.example.workers.dev", "https://example.workers.dev", "https://workers.dev",
        "https://owner:password@radar.example.workers.dev", "https://radar.example.workers.dev@evil.test",
        "https://%72adar.example.workers.dev", "https://radar.example.workers.dev.evil.test",
        "https://radar.exampleworkers.dev", "https://radar.example.workers.dev.",
        "https://radar.-example.workers.dev", "https://radar-.example.workers.dev",
        "https://radar..workers.dev", "https://radar.preview.example.workers.dev",
        "https://xn--test.example.workers.dev", "https://radar.ｅxample.workers.dev",
        "https://" + String(repeating: "a", count: 64) + ".example.workers.dev",
        "https://radar.example.workers.dev\\@evil.test",
        worker + ":443", worker + "?", worker + "#", worker + "/v1/status",
        worker + "//", worker + "/../", worker + "%2f", worker + "/?key=1", worker + "/#fragment",
        worker + "\n", " " + worker, worker + "\0"
    ] {
        #expect(throws: PhonePushError.address) { try PhonePairing(address: address, secret: sampleSecret) }
    }
    for secret in ["", String(sampleSecret.dropLast()), sampleSecret + "a", sampleSecret.uppercased(),
                   "g" + sampleSecret.dropFirst(), " " + sampleSecret, sampleSecret + "\n"] {
        #expect(throws: PhonePushError.secret) { try PhonePairing(address: worker, secret: secret) }
    }
}

@Test func phoneRequestsOnlySendThePairingHeaderToTheBoundOrigin() throws {
    let pairing = try PhonePairing(address: worker + "/", secret: sampleSecret)
    #expect(pairing.address == worker)
    #expect(!String(reflecting: pairing).contains(sampleSecret))
    #expect(!String(describing: pairing).contains(sampleSecret))
    for action in [PhonePairing.Action.status, .test] {
        let request = pairing.request(action)
        #expect(request.httpMethod == (action == .status ? "GET" : "POST"))
        #expect(request.url?.absoluteString == worker + (action == .status ? "/v1/status" : "/v1/test"))
        #expect(request.httpBody == nil && request.httpBodyStream == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + sampleSecret)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }
}

@Test func phoneHTTPFailuresNeverDecodeOrTrustRemoteErrorText() throws {
    let request = try PhonePairing(address: worker, secret: sampleSecret).request(.status)
    func check(_ code: Int, url: URL? = nil, mime: String = "application/json", length: Int = 127) throws {
        let result = HTTPURLResponse(url: url ?? request.url!, statusCode: code, httpVersion: nil,
                                     headerFields: ["Content-Type": mime, "Content-Length": String(length)])!
        try PhonePairing.validate(result, for: request)
    }
    try check(200, mime: "application/json; charset=utf-8")
    #expect(throws: PhonePushError.response) { try check(200, url: URL(string: "https://other.example.workers.dev/v1/status")) }
    #expect(throws: PhonePushError.response) { try check(200, mime: "text/html") }
    #expect(throws: PhonePushError.response) { try check(200, length: 8193) }
    #expect(throws: PhonePushError.response) { try check(302) }
    #expect(throws: PhonePushError.unauthorized) { try check(401) }
    #expect(throws: PhonePushError.rateLimited) { try check(429) }
    #expect(throws: PhonePushError.rejected) { try check(502) }
    #expect(throws: PhonePushError.notConfigured) { try check(503) }
}

@Test func phoneStatusUsesWorkerTimeAndNeverInventsSuccess() throws {
    let fixture = """
        {"ok":true,"configured":true,"lastAttempt":1798502401000,"lastSuccess":1798502400000,
         "lastPush":null,"lastTest":null,"source":"tibo","failures":0,"pending":0,"error":null,"intervalMinutes":5}
        """
    func decode(_ from: String, _ to: String) throws -> PhonePushStatus {
        try PhonePushStatus.decode(Data(fixture.replacingOccurrences(of: from, with: to).utf8))
    }
    let status = try PhonePushStatus.decode(Data(fixture.utf8))
    let now = Date(timeIntervalSince1970: 1798502400)
    #expect(status.lastSuccess == now)
    #expect(status.lastPush == nil && status.lastTest == nil)
    #expect(status.source == .tibo)
    #expect(status.health(at: now) == .running)
    #expect(status.health(at: now.addingTimeInterval(901)) == .stale)
    #expect(status.health(at: now.addingTimeInterval(-301)) == .stale)
    #expect(try decode("1798502400000", "null").health(at: now) == .waiting)
    #expect(try decode("configured\":true", "configured\":false").health(at: now) == .unconfigured)
    #expect(try decode("error\":null", "error\":\"feed\"").health(at: now) == .feedIssue)
    #expect(try decode("pending\":0", "pending\":1").health(at: now) == .pushIssue)
    #expect(try decode("error\":null", "error\":\"push\"").health(at: now) == .pushIssue)
    #expect(throws: PhonePushError.response) { try decode("ok\":true", "ok\":false") }
    #expect(throws: PhonePushError.response) { try decode("Minutes\":5", "Minutes\":0") }
    #expect(throws: PhonePushError.response) { try decode("tibo", "untrusted") }
    #expect(throws: PhonePushError.response) { try decode("1798502400000", "1e280") }
}
