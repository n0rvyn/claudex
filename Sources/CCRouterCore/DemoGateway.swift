import Foundation

/// Deliberately offline: no URLSession, real credential store or upstream client.
public enum DemoGateway {
    public static let accountID = "claudex-demo"
    public static let disclosure = "Demo · simulated responses · no live AI inference"
    public static func configuration(directory: URL, port: Int = 4318) -> RouterConfiguration {
        let route = ModelRoute(upstreamModel: "demo-small", reasoningEffort: "low", textVerbosity: "low")
        return RouterConfiguration(host: "127.0.0.1", port: port, healthPath: "/health", messagesPath: "/v1/messages", countTokensPath: "/v1/messages/count_tokens", responsesURL: "https://demo.invalid/never-used", routingTable: ModelRoutingTable(rules: [], fallback: route, singleModelMode: true), advisorRoute: route, gatewayAuthToken: UUID().uuidString, gatewayAuthHeader: "x-api-key", subscriptionAuthFilePath: directory.appendingPathComponent("no-account-file").path, configurationPath: directory.appendingPathComponent("memory-only-config").path, configurationWarning: nil)
    }
    public static func catalog() -> SIWCModelCatalogSnapshot {
        let models = ["demo-small", "demo-large"].map { id in
            SIWCModelSummary(id: id, label: id == "demo-small" ? "Demo Small (simulated)" : "Demo Large (simulated)", accountID: accountID, details: JSONObject.from([
                "default_reasoning_level": .string("low"),
                "supported_reasoning_levels": .array([.object(JSONObject.from(["effort": .string("low")])), .object(JSONObject.from(["effort": .string("medium")]))]),
                "context_window": .number(200000)
            ]))
        }
        return SIWCModelCatalogSnapshot(accountID: accountID, fetchedAt: Date(), models: models)
    }
}

public struct DemoGatewaySession: SubscriptionSessionProviding {
    public init() {}
    public func loadCurrent() async throws -> SubscriptionCredentials {
        SubscriptionCredentials(accessToken: "simulation-only-not-an-upstream-credential", accountID: DemoGateway.accountID)
    }
}

/// Fixed Responses events exercise the normal bridge, routing, SSE and traffic pipeline.
public struct DemoResponsesClient: ResponsesStreamingClient {
    public init() {}
    public func cancelRequest(_ requestID: UUID) async {}
    public func perform(request: JSONObject, credentials: SubscriptionCredentials) async throws -> [JSONObject] { try events(request, credentials) }
    public func streamEvents(request: JSONObject, credentials: SubscriptionCredentials) async throws -> AsyncThrowingStream<JSONObject, Error> {
        let result = try events(request, credentials)
        return AsyncThrowingStream { continuation in
            result.forEach { continuation.yield($0) }; continuation.finish()
        }
    }
    public func streamEvents(request: JSONObject, credentials: SubscriptionCredentials, requestID: UUID) async throws -> AsyncThrowingStream<JSONObject, Error> {
        try await streamEvents(request: request, credentials: credentials)
    }
    private func events(_ request: JSONObject, _ credentials: SubscriptionCredentials) throws -> [JSONObject] {
        guard credentials.accountID == DemoGateway.accountID,
              let model = request.string("model"), ["demo-small", "demo-large"].contains(model) else {
            throw SIWCError.unsupported("Demo accepts only isolated sample models and credentials")
        }
        let text = "Demo — simulated response. Your request reached the local Claudex gateway and was mapped to \(model). No live AI inference or external service was used. Change the model mapping and run the sample again, then inspect Activity."
        let item = JSONObject.from(["type": .string("message"), "id": .string("demo-message"), "role": .string("assistant"), "content": .array([.object(JSONObject.from(["type": .string("output_text"), "text": .string(text)]))])])
        return [JSONObject.from(["type": .string("response.output_item.done"), "item": .object(item)]),
                JSONObject.from(["type": .string("response.completed"), "response": .object(JSONObject.from(["usage": .object(JSONObject.from(["input_tokens": .number(0), "output_tokens": .number(0)]))]))])]
    }
}
