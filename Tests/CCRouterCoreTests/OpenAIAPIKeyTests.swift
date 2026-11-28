import Foundation
import Testing
@testable import CCRouterCore

struct OpenAIAPIKeyTests {
    @Test func providerSwitchPersistsBothRoutesAndDefaultsLegacyFilesToSubscription() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        let store = RouterConfigurationStore(environment: ["CC_ROUTER_CONFIG_PATH": url.path])
        let subscription = store.loadOrCreate()
        #expect(subscription.upstreamMode == .chatGPTSubscription)
        let selection = subscription.selectingUpstream(.openAIAPIKey)
        #expect(selection.routingTable.fallback.upstreamModel.isEmpty)
        #expect(selection.advisorRoute.upstreamModel.isEmpty)

        var serialized = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(selection)) as? [String: Any])
        let apiRoute = ["upstreamModel": "gpt-6-luna", "reasoningEffort": "none", "textVerbosity": ""]
        serialized["routingTable"] = ["rules": [], "fallback": apiRoute, "singleModelMode": true]
        serialized["advisorRoute"] = ["upstreamModel": "gpt-5.4-mini", "reasoningEffort": "low", "textVerbosity": ""]
        let savedAPI = try store.saveChecked(configuration: JSONDecoder().decode(RouterConfiguration.self, from: JSONSerialization.data(withJSONObject: serialized)))
        let reopenedAPI = store.loadOrCreate()
        #expect(reopenedAPI == savedAPI)
        let restoredSubscription = try store.saveChecked(configuration: reopenedAPI.selectingUpstream(.chatGPTSubscription))
        #expect(restoredSubscription.routingTable == subscription.routingTable)
        #expect(restoredSubscription.advisorRoute == subscription.advisorRoute)
        let restoredAPI = store.loadOrCreate().selectingUpstream(.openAIAPIKey)
        #expect(restoredAPI.routingTable == savedAPI.routingTable)
        #expect(restoredAPI.advisorRoute == savedAPI.advisorRoute)
        #expect(restoredAPI.gatewayAuthToken == subscription.gatewayAuthToken)
    }

    @Test func modelDiscoveryFiltersIncompatibleModelsAndScopesCapabilitiesToTheKey() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenAIModelsFixture.self]
        let urlSession = URLSession(configuration: configuration)
        let provider = OpenAIAPIKeySession(environmentKey: "fixture-only", keychainService: "unused", session: urlSession)
        let credentials = try await provider.loadCurrent()
        #expect(credentials.accountID.hasPrefix("openai-api:"))
        #expect(!credentials.accountID.contains(credentials.accessToken))
        let catalog = try await provider.modelCatalog()
        #expect(catalog.accountID == credentials.accountID)
        #expect(catalog.models.map(\.id) == ["gpt-5.4-mini", "gpt-6-luna"])
        let route = ModelRoute(upstreamModel: "gpt-5.4-mini", reasoningEffort: "none", textVerbosity: "", maxAllowedEffort: "low")
        #expect(catalog.validationError(for: route) == nil)
        #expect(catalog.validationError(for: route, followClientEffort: true) == nil)
        #expect(try EffortPolicy.resolve(route: route, requested: nil, thinking: nil, catalog: catalog, accountID: credentials.accountID).reasoningEffort == "none")
        #expect(throws: SIWCError.self) {
            try EffortPolicy.resolve(route: route, requested: "medium", thinking: nil, catalog: catalog, accountID: credentials.accountID)
        }
    }

    @Test func keychainRoundTripKeepsLastVerifiedKeyWhenReplacementFails() async throws {
        guard ProcessInfo.processInfo.environment["CLAUDEX_VERIFY_KEYCHAIN"] == "1" else { return }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenAIModelsFixture.self]
        let service = "com.90percent.Claudex.KeychainTest." + UUID().uuidString
        let writer = OpenAIAPIKeySession(keychainService: service, session: URLSession(configuration: configuration))
        let reader = OpenAIAPIKeySession(keychainService: service, session: URLSession(configuration: configuration))
        do {
            _ = try await writer.saveVerifiedKey("fixture-only")
            let stored = try await reader.loadCurrent()
            #expect(stored.accessToken == "fixture-only")
            await #expect(throws: OpenAIAPIKeyError.invalid) { try await writer.saveVerifiedKey("fixture-rejected") }
            #expect(try await reader.loadCurrent() == stored)
            _ = try await writer.saveVerifiedKey("fixture-replacement")
            #expect(try await reader.loadCurrent().accessToken == "fixture-replacement")
        } catch {
            try? await writer.removeKey()
            throw error
        }
        try await writer.removeKey()
        await #expect(throws: OpenAIAPIKeyError.missing) { try await reader.loadCurrent() }
    }
}

private final class OpenAIModelsFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let expectedURL = request.url?.absoluteString == "https://api.openai.com/v1/models"
        let authorized = ["Bearer fixture-only", "Bearer fixture-replacement"].contains(request.value(forHTTPHeaderField: "Authorization"))
        let response = HTTPURLResponse(url: request.url!, statusCode: expectedURL && authorized ? 200 : 401, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"data":[{"id":"gpt-6-luna"},{"id":"gpt-5.4-mini"},{"id":"gpt-realtime"},{"id":"gpt-6-luna"}]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
