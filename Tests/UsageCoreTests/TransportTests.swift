import Foundation
import Testing
@testable import UsageCore

// This script stands in for a broken local stdio peer in unit tests only.
// The application always goes through the signed-executable verification path.
private func withPeer<T>(script: String, timeout: Double = 3, _ body: (RPCSession) throws -> T) throws -> T {
    try withStore { store in
        let url = store.root.appendingPathComponent("unit-test.sh")
        let preamble = """
        #!/bin/sh
        set -eu
        read -r request
        printf '%s\\n' '{"method":"ignored","params":{}}' '{"id":1,"result":{}}'
        read -r initialized

        """
        try Data((preamble + script + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let session = try RPCSession(executable: url, home: store.root, isolated: true, flag: StopFlag(), timeout: timeout)
        defer { session.close() }
        return try body(session)
    }
}

@Test func fragmentedTransport() throws {
    try withPeer(script: #"""
        read -r msg
        printf '%s' '{"id":2,'
        printf '%s\n' '"result":{"answer":7}}'
        read -r msg
        printf '%s\n' '{"method":"account/login/completed","params":{"loginId":"test","success":true}}' '{"id":3,"result":{"loginId":"test","authUrl":"https://auth.openai.com/test"}}'
        read -r msg || true
        """#) { session in
        let data = try session.call("test")
        #expect(data["answer"] as? Int == 7)
        try session.login { url in #expect(url.host == "auth.openai.com") }
    }
}

@Test func timeoutAndEOF() {
    #expect(throws: MonitorError.timedOut) {
        try withPeer(script: "read -r msg; printf 'partial'; read -r more", timeout: 0.33) { session in
            _ = try session.call("test")
        }
    }
    #expect(throws: MonitorError.interrupted) {
        try withPeer(script: "read -r msg; exit 0") { session in _ = try session.call("test") }
    }
    #expect(throws: MonitorError.invalidResponse) {
        try withPeer(script: "read -r msg; echo malformed") { session in _ = try session.call("test") }
    }
}

@Test func unexpectedIdentityDuringRead() {
    #expect(throws: MonitorError.changedIdentity) {
        try withPeer(script: #"""
            read -r msg
            echo '{"id":2,"result":{"userId":"one","account":{"type":"chatgpt","planType":"test"}}}'
            read -r msg
            echo '{"id":3,"result":{"accountId":"test","rateLimits":{"primary":{"usedPercent":22}}}}'
            read -r msg
            echo '{"id":4,"result":{"userId":"two","account":{"type":"chatgpt","planType":"test"}}}'
            """#) { session in
            _ = try CodexClient.read(session, salt: "s", bound: nil, daily: false)
        }
    }
}

@Test func unsupportedActivityKeepsVerifiedQuota() throws {
    try withPeer(script: #"""
        read -r msg
        echo '{"id":2,"result":{"userId":"one","account":{"type":"chatgpt"}}}'
        read -r msg
        echo '{"id":3,"result":{"accountId":"test","rateLimits":{"secondary":{"usedPercent":11}}}}'
        read -r msg
        echo '{"id":4,"result":{"userId":"one","account":{"type":"chatgpt"}}}'
        read -r msg
        echo '{"id":5,"error":{"code":-32601,"message":"unsupported"}}'
        """#) { session in
        let result = try CodexClient.read(session, salt: "test", bound: nil, daily: true)
        #expect(result.activity == nil)
        #expect(result.snapshot.windows.first?.remaining == 89)
    }
}

@Test func neverLogoutOrReloginDefaultProfile() async throws {
    let store = try LocalStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let client = CodexClient(store: store)
    let p = Profile(name: "local", isDefault: true)
    await #expect(throws: MonitorError.unsafePath) { try await client.logout(p) }
    await #expect(throws: MonitorError.unsafePath) { try await client.login(p) { _ in } }
}
