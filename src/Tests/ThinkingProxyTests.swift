import XCTest
import Network
@testable import CLIProxyMenuBar

final class ThinkingProxyTests: XCTestCase {
    func testThinkingSuffixOnChatCompletionsUsesReasoningEffort() throws {
        let body = #"{"model":"claude-haiku-4-5-20251001-thinking-2000"}"#
        let result = try XCTUnwrap(ThinkingProxy().processThinkingParameter(jsonString: body, path: "/v1/chat/completions"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.0.utf8)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-4-5-20251001")
        XCTAssertEqual(json["reasoning_effort"] as? String, "low")
        XCTAssertNil(json["thinking"])
        XCTAssertTrue(result.1)
    }

    func testVercelChatCompletionsUsesMessagesThinkingFormat() throws {
        let proxy = ThinkingProxy()
        proxy.vercelConfig = VercelGatewayConfig(enabled: true, apiKey: "test")
        let body = #"{"model":"claude-haiku-4-5-20251001-thinking-2000"}"#
        let upstream = proxy.prepareUpstreamRequest(method: "POST", path: "/v1/chat/completions", body: body)
        XCTAssertTrue(upstream.usesVercel)
        XCTAssertEqual(upstream.path, "/v1/messages")
        XCTAssertTrue(upstream.thinkingEnabled)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(upstream.body.utf8)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-4-5-20251001")
        let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "enabled")
        XCTAssertEqual(thinking["budget_tokens"] as? Int, 2000)
        XCTAssertNil(json["reasoning_effort"])
    }

    func testLoopbackListenerParametersBindIPv4LoopbackOnly() throws {
        let parameters = try XCTUnwrap(ThinkingProxy.loopbackListenerParameters(port: 8317))

        let endpoint = try XCTUnwrap(parameters.requiredLocalEndpoint)
        guard case .hostPort(let host, let port) = endpoint else {
            return XCTFail("Expected hostPort endpoint, got \(endpoint)")
        }
        guard case .ipv4(let address) = host else {
            return XCTFail("Expected an IPv4 host, got \(host)")
        }
        XCTAssertEqual(address.rawValue, Data([127, 0, 0, 1]))
        XCTAssertEqual(port.rawValue, 8317)
    }
}
