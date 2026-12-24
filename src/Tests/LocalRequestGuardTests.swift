import XCTest
@testable import CLIProxyMenuBar

final class LocalRequestGuardTests: XCTestCase {
    private let loopbackGuard = LocalRequestGuard(allowsLANConnections: false)
    private let lanGuard = LocalRequestGuard(allowsLANConnections: true)

    private func isAllowed(_ guardian: LocalRequestGuard, method: String = "POST", path: String = "/v1/messages", _ headers: [(String, String)]) -> Bool {
        guardian.evaluate(method: method, path: path, headers: headers) == .allow
    }

    // MARK: Native clients

    func testNativeClientsOnLoopbackAreAllowed() {
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "localhost:8317"), ("Content-Type", "application/json")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [("host", "127.0.0.1:8317")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "[::1]:8317")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "LOCALHOST")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [])) // HTTP/1.0 without Host
    }

    // MARK: DNS rebinding

    func testForeignHostIsRejectedInLoopbackMode() {
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "attacker.example:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "localhost.attacker.example")]))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "127.0.0.1.nip.io:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "localhost:8317:evil")]))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "")]))
    }

    func testLANModeAcceptsAnyHostForNativeClients() {
        XCTAssertTrue(isAllowed(lanGuard, [("Host", "192.168.1.20:8317")]))
        XCTAssertTrue(isAllowed(lanGuard, [("Host", "my-mac.local:8317")]))
    }

    // MARK: Cross-origin browser requests

    func testCrossOriginBrowserRequestIsRejected() {
        let headers = [("Host", "localhost:8317"), ("Origin", "https://attacker.example"), ("Content-Type", "text/plain")]
        XCTAssertFalse(isAllowed(loopbackGuard, headers))
        XCTAssertFalse(isAllowed(lanGuard, headers))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "localhost:8317"), ("Origin", "null")]))
        XCTAssertFalse(isAllowed(loopbackGuard, [("Host", "localhost:8317"), ("Origin", "file://")]))
    }

    func testLoopbackAndSameOriginBrowserRequestsAreAllowed() {
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "localhost:8317"), ("Origin", "http://localhost:8317")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "127.0.0.1:8317"), ("Origin", "http://localhost:3000")]))
        XCTAssertTrue(isAllowed(loopbackGuard, [("Host", "localhost:8317"), ("Origin", "http://[::1]:5173")]))
        XCTAssertTrue(isAllowed(lanGuard, [("Host", "192.168.1.20:8317"), ("Origin", "http://192.168.1.20:8317")]))
        XCTAssertFalse(isAllowed(lanGuard, [("Host", "192.168.1.20:8317"), ("Origin", "http://192.168.1.99:8080")]))
    }

    func testCrossSiteFetchWithoutOriginIsRejectedButNavigationIsAllowed() {
        XCTAssertFalse(isAllowed(loopbackGuard, method: "GET", path: "/v1/models",
                                 [("Host", "localhost:8317"), ("Sec-Fetch-Site", "cross-site"), ("Sec-Fetch-Mode", "no-cors")]))
        XCTAssertTrue(isAllowed(loopbackGuard, method: "GET", path: "/threads",
                                [("Host", "localhost:8317"), ("Sec-Fetch-Site", "cross-site"), ("Sec-Fetch-Mode", "navigate")]))
        XCTAssertTrue(isAllowed(loopbackGuard, method: "GET", path: "/threads",
                                [("Host", "localhost:8317"), ("Sec-Fetch-Site", "same-origin"), ("Sec-Fetch-Mode", "cors")]))
    }

    // MARK: Paths

    func testDotSegmentPathsAreRejected() {
        XCTAssertFalse(isAllowed(loopbackGuard, path: "/v1/../v0/management/config", [("Host", "localhost:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, path: "/v1/%2e%2e/v0/management", [("Host", "localhost:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, path: "/v1/./messages", [("Host", "localhost:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, path: "/v1\\..\\x", [("Host", "localhost:8317")]))
        XCTAssertFalse(isAllowed(loopbackGuard, path: "http://evil/v1/messages", [("Host", "localhost:8317")]))
        XCTAssertTrue(isAllowed(loopbackGuard, path: "/v1/messages?beta=true", [("Host", "localhost:8317")]))
        XCTAssertTrue(isAllowed(loopbackGuard, path: "/api/provider/anthropic/v1/messages", [("Host", "localhost:8317")]))
    }
}

final class CredentialFileSecurityTests: XCTestCase {
    func testWritePrivatelyProducesOwnerOnlyFile() throws {
        try TestSupport.withTemporaryDirectory(prefix: "credential-security") { directoryURL in
            let fileURL = directoryURL.appendingPathComponent("claude-user.json")
            try Data("{}".utf8).write(to: fileURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)

            try CredentialFileSecurity.writePrivately(Data("{\"disabled\":true}".utf8), to: fileURL)

            XCTAssertEqual(try TestSupport.filePermissions(at: fileURL), 0o600)
        }
    }

    func testTightenExistingPermissionsFixesDirectoryAndFiles() throws {
        try TestSupport.withTemporaryDirectory(prefix: "credential-security") { root in
            let authDir = root.appendingPathComponent("auth")
            try FileManager.default.createDirectory(at: authDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o755])
            let looseFile = authDir.appendingPathComponent("codex-user.json")
            try Data("{}".utf8).write(to: looseFile)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: looseFile.path)

            CredentialFileSecurity.tightenExistingPermissions(in: authDir)

            XCTAssertEqual(try TestSupport.filePermissions(at: authDir), 0o700)
            XCTAssertEqual(try TestSupport.filePermissions(at: looseFile), 0o600)
        }
    }
}
