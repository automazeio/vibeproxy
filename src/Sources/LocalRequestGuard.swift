import Foundation

/// Rejects requests to the local proxy (port 8317) that a malicious web page could
/// make on the user's behalf.
///
/// The proxy has no authentication of its own: any process that can reach it can spend
/// the user's provider quota. Binding to loopback keeps the network out, but a browser
/// on the same machine can still be tricked into talking to it:
///
/// * **DNS rebinding** — an attacker domain re-resolves to 127.0.0.1, so the page can
///   read responses. The browser still sends `Host: attacker.example`, so in loopback
///   mode only loopback host names are accepted.
/// * **Cross-origin "simple" requests** — e.g. `fetch(..., {mode: "no-cors", method:
///   "POST", body: ...})` with `Content-Type: text/plain`. The response is opaque but the
///   request still runs. Browsers attach `Origin` to every non-GET request and
///   `Sec-Fetch-Site` to every request, so foreign origins are rejected.
///
/// Native clients (Claude Code, Codex, Factory, Amp CLI, curl, SDKs) send neither
/// `Origin` nor `Sec-Fetch-*` and use `Host: localhost:8317` / `127.0.0.1:8317`, so they
/// are unaffected. Browser-based clients served from loopback (any port) keep working.
struct LocalRequestGuard {
    enum Decision: Equatable {
        case allow
        case reject(statusCode: Int, reason: String)
    }

    /// When true (LAN access enabled) the proxy is intentionally reachable by name or IP
    /// from other machines, so the Host allowlist cannot apply. Origin checks still do.
    var allowsLANConnections: Bool

    static let loopbackHostNames: Set<String> = ["localhost", "127.0.0.1", "::1"]

    func evaluate(method: String, path: String, headers: [(String, String)]) -> Decision {
        if !Self.isSafePath(path) {
            return .reject(statusCode: 400, reason: "Invalid request path")
        }

        let hostHeader = Self.headerValue("host", in: headers)
        let requestHost = hostHeader.flatMap(Self.hostName(fromAuthority:))

        if !allowsLANConnections, let hostHeader {
            guard let requestHost, Self.isLoopback(requestHost) else {
                return .reject(statusCode: 403, reason: "Host '\(Self.sanitizedForLog(hostHeader))' is not allowed")
            }
        }

        if let origin = Self.headerValue("origin", in: headers) {
            guard Self.isAllowedOrigin(origin, requestHost: requestHost) else {
                return .reject(statusCode: 403, reason: "Cross-origin request from '\(Self.sanitizedForLog(origin))' is not allowed")
            }
        } else if let fetchSite = Self.headerValue("sec-fetch-site", in: headers)?.lowercased(),
                  fetchSite == "cross-site" {
            // No Origin but a browser marked it cross-site (e.g. a no-cors GET subresource).
            // Allow top-level navigations so redirects back from ampcode.com still land.
            let fetchMode = Self.headerValue("sec-fetch-mode", in: headers)?.lowercased()
            if fetchMode != "navigate" {
                return .reject(statusCode: 403, reason: "Cross-site browser request is not allowed")
            }
        }

        return .allow
    }

    // MARK: - Helpers

    static func headerValue(_ name: String, in headers: [(String, String)]) -> String? {
        headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    static func isLoopback(_ host: String) -> Bool {
        loopbackHostNames.contains(host.lowercased())
    }

    /// Extracts the host from an authority (`host`, `host:port`, `[v6]`, `[v6]:port`).
    static func hostName(fromAuthority authority: String) -> String? {
        let trimmed = authority.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("[") {
            guard let close = trimmed.firstIndex(of: "]") else { return nil }
            let host = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
            let rest = trimmed[trimmed.index(after: close)...]
            guard rest.isEmpty || (rest.hasPrefix(":") && rest.dropFirst().allSatisfy(\.isNumber)) else { return nil }
            return host.lowercased()
        }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.first, !host.isEmpty else { return nil }
        if parts.count == 2 && !parts[1].allSatisfy(\.isNumber) { return nil }
        return host.lowercased()
    }

    /// An Origin is allowed when it is served from loopback (any port) or is the same
    /// host the request was addressed to (e.g. Amp pages opened via a LAN IP).
    static func isAllowedOrigin(_ origin: String, requestHost: String?) -> Bool {
        guard let components = URLComponents(string: origin),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var originHost = components.host?.lowercased() else {
            return false // includes "null"
        }
        if originHost.hasPrefix("[") && originHost.hasSuffix("]") {
            originHost = String(originHost.dropFirst().dropLast())
        }
        if isLoopback(originHost) { return true }
        if let requestHost, originHost == requestHost { return true }
        return false
    }

    /// Rejects dot-segments (raw or percent-encoded), backslashes and non-origin-form targets.
    static func isSafePath(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let pathOnly = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path
        let decoded = pathOnly.removingPercentEncoding ?? pathOnly
        if decoded.contains("\\") || decoded.contains("\0") { return false }
        for segment in decoded.split(separator: "/", omittingEmptySubsequences: false) {
            if segment == "." || segment == ".." { return false }
        }
        return true
    }

    private static func sanitizedForLog(_ value: String) -> String {
        String(value.prefix(100).filter { $0.isASCII && !$0.isNewline })
    }
}
