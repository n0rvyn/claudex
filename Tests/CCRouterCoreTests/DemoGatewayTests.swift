import Foundation
import Testing
@testable import CCRouterCore

private struct DemoRejectRealAuth: SubscriptionSessionProviding {
    func loadCurrent() async throws -> SubscriptionCredentials { throw SIWCError.signInRequired }
}

struct DemoGatewayTests {
    @Test func demoClientRejectsRealCredentialsAndModels() async throws {
        let client = DemoResponsesClient()
        await #expect(throws: (any Error).self) {
            _ = try await client.perform(request: JSONObject.from(["model": .string("demo-small")]), credentials: SubscriptionCredentials(accessToken: "not-real", accountID: "ordinary-account"))
        }
        await #expect(throws: (any Error).self) {
            _ = try await client.perform(request: JSONObject.from(["model": .string("real-model")]), credentials: DemoGatewaySession().loadCurrent())
        }
    }

    @Test func loopbackDemoRoutesAuthMappingTrafficAndPause() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudexDemoTest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = DemoGateway.configuration(directory: directory, port: Int.random(in: 45000...55000))
        let daemon = GatewayDaemon(configuration: config, auth: DemoRejectRealAuth(), demo: true)
        try await daemon.start()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func send(_ path: String, token: String?, stream: Bool = false) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: URL(string: config.endpoint + path)!)
            request.timeoutInterval = 2
            if path != "/health" {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(UUID().uuidString, forHTTPHeaderField: "x-claude-code-session-id")
                if let token { request.setValue(token, forHTTPHeaderField: "x-api-key") }
                request.httpBody = Data("{\"model\":\"claude-demo\",\"stream\":\(stream),\"max_tokens\":256,\"messages\":[{\"role\":\"user\",\"content\":\"test\"}]}".utf8)
            }
            let (data, response) = try await session.data(for: request)
            return (data, try #require(response as? HTTPURLResponse))
        }
        do {
            var ready = false
            for _ in 0..<40 {
                if let (_, response) = try? await send("/health", token: nil), response.statusCode == 200 { ready = true; break }
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(ready)
            let (_, unauthorized) = try await send("/v1/messages", token: nil)
            #expect(unauthorized.statusCode == 401)
            let (data, response) = try await send("/v1/messages", token: config.gatewayAuthToken)
            #expect(response.statusCode == 200)
            #expect(String(decoding: data, as: UTF8.self).contains("Demo — simulated response"))
            #expect(String(decoding: data, as: UTF8.self).contains("demo-small"))
            let route = ModelRoute(upstreamModel: "demo-large", reasoningEffort: "medium", textVerbosity: "low")
            await daemon.applyRoutingUpdate(table: ModelRoutingTable(rules: [], fallback: route, singleModelMode: true), advisorRoute: route)
            let (changed, _) = try await send("/v1/messages", token: config.gatewayAuthToken)
            #expect(String(decoding: changed, as: UTF8.self).contains("demo-large"))
            let (sse, streamingResponse) = try await send("/v1/messages", token: config.gatewayAuthToken, stream: true)
            #expect(streamingResponse.statusCode == 200)
            #expect(String(decoding: sse, as: UTF8.self).contains("event: message_stop"))
            let (tokens, tokenResponse) = try await send("/v1/messages/count_tokens", token: config.gatewayAuthToken)
            #expect(tokenResponse.statusCode == 200)
            #expect(String(decoding: tokens, as: UTF8.self).contains("input_tokens"))
            let snapshot = await daemon.snapshot()
            #expect(snapshot.traffic?.successes == 3)
            #expect(snapshot.traffic?.errors == 1)
            #expect(snapshot.tracePath.hasPrefix(directory.path))
            #expect(!FileManager.default.fileExists(atPath: config.subscriptionAuthFilePath))
            #expect(!FileManager.default.fileExists(atPath: config.configurationPath))
            await daemon.stop()
            #expect(await daemon.snapshot().daemonState == "stopped")
            await #expect(throws: (any Error).self) { _ = try await send("/health", token: nil) }
        } catch {
            await daemon.stop()
            throw error
        }
    }
}
