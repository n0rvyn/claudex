import CryptoKit
import Foundation
import LocalAuthentication
import Security

public enum UpstreamMode: String, Codable, Sendable {
    case chatGPTSubscription
    case openAIAPIKey
}

public enum OpenAIAPIKeyError: LocalizedError, Sendable, Equatable {
    case missing, invalid, denied, storage, noCompatibleModels
    case modelsHTTP(Int), route(String)

    public var errorDescription: String? {
        switch self {
        case .missing: "Add an OpenAI API key in Account & model."
        case .invalid: "OpenAI did not accept this API key."
        case .denied: "This API key needs permission to list OpenAI models."
        case .storage: "Claudex could not access the API key in macOS Keychain."
        case .noCompatibleModels: "This key did not return any OpenAI models supported by Claudex."
        case .route(let message): message
        case .modelsHTTP(let status): "OpenAI model discovery failed (HTTP \(status))."
        }
    }
}

public actor OpenAIAPIKeySession: SubscriptionSessionProviding {
    private let environmentKey: String?
    private let keychainService: String
    private let session: URLSession
    private var cached: SIWCModelCatalogSnapshot?

    public init(environmentKey: String? = nil) {
        self.init(environmentKey: environmentKey, keychainService: "com.90percent.Claudex.OpenAIAPIKey",
                  session: URLSession(configuration: .ephemeral, delegate: SIWCNoRedirects(), delegateQueue: nil))
    }

    init(environmentKey: String? = nil, keychainService: String, session: URLSession) {
        self.environmentKey = environmentKey
        self.keychainService = keychainService
        self.session = session
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "OpenAI"]
    }

    private var noninteractiveKeychainQuery: [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = keychainQuery
        query[kSecUseAuthenticationContext as String] = context
        return query
    }

    public func loadCurrent() throws -> SubscriptionCredentials {
        if let environmentKey { return try Self.credentials(for: environmentKey) }
        var query = noninteractiveKeychainQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { throw OpenAIAPIKeyError.missing }
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else { throw OpenAIAPIKeyError.storage }
        return try Self.credentials(for: key)
    }

    public func saveVerifiedKey(_ key: String) async throws -> SIWCModelCatalogSnapshot {
        let credentials = try Self.credentials(for: key)
        let snapshot = try await fetchModels(credentials)
        let attributes = [kSecValueData as String: Data(credentials.accessToken.utf8)]
        var status = SecItemUpdate(noninteractiveKeychainQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = keychainQuery.merging(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw OpenAIAPIKeyError.storage }
        cached = snapshot
        return snapshot
    }

    public func removeKey() throws {
        let status = SecItemDelete(noninteractiveKeychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OpenAIAPIKeyError.storage }
        cached = nil
    }

    public func modelCatalog(force: Bool = false) async throws -> SIWCModelCatalogSnapshot {
        try await modelCatalog(for: loadCurrent(), force: force)
    }

    func modelCatalog(for credentials: SubscriptionCredentials, force: Bool = false) async throws -> SIWCModelCatalogSnapshot {
        if !force, let cached, cached.accountID == credentials.accountID, cached.isFresh() { return cached }
        let snapshot = try await fetchModels(credentials)
        // A refresh that finishes after a credential change cannot replace the current catalog.
        if (try? loadCurrent().accountID) == credentials.accountID { cached = snapshot }
        return snapshot
    }

    private static func credentials(for value: String) throws -> SubscriptionCredentials {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIAPIKeyError.missing }
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw OpenAIAPIKeyError.invalid }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return SubscriptionCredentials(accessToken: key, accountID: "openai-api:" + digest)
    }

    private func fetchModels(_ credentials: SubscriptionCredentials) async throws -> SIWCModelCatalogSnapshot {
        struct ModelList: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!, timeoutInterval: 20)
        request.setValue("Bearer " + credentials.accessToken, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        switch status {
        case 200: break
        case 401: throw OpenAIAPIKeyError.invalid
        case 403: throw OpenAIAPIKeyError.denied
        default: throw OpenAIAPIKeyError.modelsHTTP(status)
        }
        let ids = Set(try JSONDecoder().decode(ModelList.self, from: data).data.map(\.id))
        let models = ids.sorted().compactMap { Self.model(id: $0, accountID: credentials.accountID) }
        guard !models.isEmpty else { throw OpenAIAPIKeyError.noCompatibleModels }
        return SIWCModelCatalogSnapshot(accountID: credentials.accountID, fetchedAt: Date(), models: models)
    }

    // /v1/models supplies IDs, not tool or reasoning capabilities. Expose only
    // account-listed models whose Responses function calling and effort are documented.
    static func model(id: String, accountID: String) -> SIWCModelSummary? {
        let family = id.replacingOccurrences(of: #"-\d{4}-\d{2}-\d{2}$"#, with: "", options: .regularExpression)
        let classic = ["none", "low", "medium", "high", "xhigh"]
        let full = classic + ["max"]
        let efforts: [String]
        let defaultEffort: String?
        let context: Int
        switch family {
        case "gpt-6.2-astra", "gpt-6.2-sol":
            efforts = EffortPolicy.levels; context = 1_050_000; defaultEffort = nil
        case "gpt-6-luna", "gpt-6.1-terra", "gpt-5.6", "gpt-5.6-sol":
            efforts = full; context = 1_050_000; defaultEffort = "medium"
        case "gpt-5.5":
            efforts = classic; context = 1_050_000; defaultEffort = "medium"
        case "gpt-5.4":
            efforts = classic; context = 1_050_000; defaultEffort = "none"
        case "gpt-5.4-mini", "gpt-5.4-nano":
            efforts = classic; context = 400_000; defaultEffort = "none"
        default:
            return nil
        }
        var details = JSONObject.from([
            "supported_reasoning_levels": .array(efforts.map { .object(JSONObject.from(["effort": .string($0)])) }),
            "context_window": .number(Double(context)),
            "source": .string("OpenAI API model list and public model documentation")
        ])
        if let defaultEffort { details["default_reasoning_level"] = .string(defaultEffort) }
        return SIWCModelSummary(id: id, label: id, accountID: accountID, details: details)
    }
}
