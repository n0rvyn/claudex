import AppKit
import Combine
import CCRouterCore
import ServiceManagement
import SwiftUI

// MARK: - AppModel test-seam dependencies

protocol ConfigurationStoring {
    func loadOrCreate() -> RouterConfiguration
    @discardableResult
    func save(configuration: RouterConfiguration) -> RouterConfiguration
    func saveVerified(configuration: RouterConfiguration) throws -> RouterConfiguration
    func regenerateGatewayToken(from configuration: RouterConfiguration) -> RouterConfiguration
}

extension ConfigurationStoring {
    func saveVerified(configuration: RouterConfiguration) throws -> RouterConfiguration {
        let saved = save(configuration: configuration)
        let persisted = loadOrCreate()
        guard persisted.routingTable == saved.routingTable,
              persisted.advisorRoute == saved.advisorRoute,
              persisted.upstreamMode == saved.upstreamMode,
              persisted.inactiveRouting == saved.inactiveRouting else {
            throw NSError(domain: "Claudex.Configuration", code: 1, userInfo: [NSLocalizedDescriptionKey: "Settings could not be saved. Your last saved mapping remains active."])
        }
        return saved
    }
}

extension RouterConfigurationStore: ConfigurationStoring {
    func saveVerified(configuration: RouterConfiguration) throws -> RouterConfiguration { try saveChecked(configuration: configuration) }
}

// MARK: - Routing Insight Row

/// One row in the Dashboard Routing insights section.
struct RoutingInsightRow: Equatable {
    let claudeModelKey: String
    let displayName: String
    let currentRouteLabel: String
    let metrics: ClaudeModelMetrics?
}

struct RoutingRuleDraft: Identifiable, Equatable {
    let id: UUID
    var keyword: String
    var upstreamModel: String
    var effort: String
    var verbosity: String
    var defaultClientEffort: String
    var maxAllowedEffort: String

    init(
        id: UUID = UUID(),
        keyword: String,
        upstreamModel: String,
        effort: String,
        verbosity: String,
        defaultClientEffort: String = "",
        maxAllowedEffort: String = ""
    ) {
        self.id = id
        self.keyword = keyword
        self.upstreamModel = upstreamModel
        self.effort = effort
        self.verbosity = verbosity
        self.defaultClientEffort = defaultClientEffort
        self.maxAllowedEffort = maxAllowedEffort
    }
}

struct RouteDraft: Equatable {
    var upstreamModel: String
    var effort: String
    var verbosity: String
    var defaultClientEffort: String = ""
    var maxAllowedEffort: String = ""

    var route: ModelRoute {
        ModelRoute(upstreamModel: upstreamModel, reasoningEffort: effort, textVerbosity: verbosity,
                   defaultClientEffort: defaultClientEffort.isEmpty ? nil : defaultClientEffort,
                   maxAllowedEffort: maxAllowedEffort.isEmpty ? nil : maxAllowedEffort)
    }
}

enum RoutingOptions {
    static let verbosities = ["low", "medium", "high"]
}

// MARK: - AppModel

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var daemonState = "stopped"
    @Published private(set) var endpoint = "http://127.0.0.1:4317"
    @Published private(set) var statusText = "Claudex daemon stopped"
    @Published private(set) var authState: SubscriptionAuthState?
    @Published private(set) var authText = "Auth unknown"
    @Published private(set) var gatewayTokenText = "Token unknown"
    @Published private(set) var configurationPath = ""
    @Published private(set) var configurationWarning: String?
    @Published private(set) var subscriptionAuthFilePath = ""
    @Published private(set) var envSnippet = ""
    @Published private(set) var connectionCheckCommand = ""
    @Published private(set) var tracePath = UserHomeResolver.defaultTraceLogFilePath()
    @Published private(set) var recentTraceLines: [String] = []
    @Published private(set) var doctorNotes: [String] = []
    @Published private(set) var traceStageCounts: [String: Int] = [:]
    @Published private(set) var recentFunctionCallNames: [String] = []
    @Published private(set) var recentConnectorNames: [String] = []
    @Published private(set) var recentRejectedPaths: [String] = []
    @Published private(set) var activeRequestCount: Int?
    @Published private(set) var traffic: SIWCTrafficSnapshot?
    @Published private(set) var recentRequestCount = 0
    @Published private(set) var recentSuccessCount = 0
    @Published private(set) var recentFailureCount = 0
    @Published private(set) var requestsPerMinute = 0.0
    @Published private(set) var lastRequestOutcome = "No recent request"
    @Published private(set) var lastLatencyMilliseconds: Int?
    @Published private(set) var p50LatencyMilliseconds: Int?
    @Published private(set) var p95LatencyMilliseconds: Int?
    @Published private(set) var recentErrorReasons: [String] = []
    @Published private(set) var doctorSnapshot: DoctorSnapshot?
    @Published private(set) var launchAtLoginText = "Launch at login unknown"
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var launchAtLoginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var currentConfiguration: RouterConfiguration

    @Published var gatewayHostDraft: String
    @Published var gatewayPortDraft: String
    @Published var responsesURLDraft: String
    @Published var subscriptionAuthFilePathDraft: String
    @Published var routingRulesDraft: [RoutingRuleDraft] = []
    @Published var fableRouteDraft: RouteDraft
    @Published var fallbackRouteDraft: RouteDraft
    @Published var settingsTab: SettingsTab = .upstream
    @Published var advisorRouteDraft: RouteDraft
    @Published var useAdvancedRouting = false
    @Published var allowClaudeAdjustment = false
    @Published var showConnectionInstructions = false
    @Published var routingSaveError: String?
    @Published private(set) var mappingSaveStatus = "Changes save automatically"
    private var mappingSaveTask: Task<Void, Never>?
    private var mappingEditGeneration = 0
    private var mappingAutosaveSubscriptions: Set<AnyCancellable> = []
    private var isSyncingRoutingDrafts = false
    @Published var isRefreshingToken = false
    @Published var tokenRefreshError: String?

    let demoMode: Bool
    var switchSession: (() -> Void)?
    private var sessionActive = true
    @Published var demoSampleResult = ""
    @Published var demoSampleRunning = false
    private let offlinePreview: Bool
    private let configurationStore: any ConfigurationStoring
    private let launchAtLoginController = LaunchAtLoginController()
    private var daemon: GatewayDaemon
    private var refreshCancellable: AnyCancellable?
    private var subscriptionAuthBookmarkDataDraft: Data?
    private let subscriptionRefresherFactory: @Sendable (URL, Data?) -> any SubscriptionSessionProviding
    private let modelCatalog: SIWCModelCatalog
    private let apiKeySession: OpenAIAPIKeySession
    private var modelCatalogLease = UUID()
    private var catalogAccountID: String?
    private let routingUpdateApplier: (@Sendable (ModelRoutingTable, ModelRoute) async -> Void)?

    init(
        configurationStore: any ConfigurationStoring = RouterConfigurationStore(),
        subscriptionRefresherFactory: @escaping @Sendable (URL, Data?) -> any SubscriptionSessionProviding = { url, bookmark in
            SIWCAuth.shared
        },
        routingUpdateApplier: (@Sendable (ModelRoutingTable, ModelRoute) async -> Void)? = nil,
        modelCatalog: SIWCModelCatalog = SIWCModelCatalog(),
        apiKeySession: OpenAIAPIKeySession = OpenAIAPIKeySession(),
        automaticallyLoadCatalog: Bool = true,
        offlinePreview: Bool = false,
        demoMode: Bool = false
    ) {
        self.offlinePreview = offlinePreview
        self.demoMode = demoMode
        self.configurationStore = configurationStore
        self.modelCatalog = modelCatalog
        self.apiKeySession = apiKeySession
        self.subscriptionRefresherFactory = subscriptionRefresherFactory
        self.routingUpdateApplier = routingUpdateApplier
        let configuration = configurationStore.loadOrCreate()
        self.currentConfiguration = configuration
        self.upstreamPane = configuration.upstreamMode
        self.gatewayHostDraft = configuration.host
        self.gatewayPortDraft = String(configuration.port)
        self.responsesURLDraft = configuration.responsesURL
        self.subscriptionAuthFilePathDraft = configuration.subscriptionAuthFilePath
        self.fallbackRouteDraft = RouteDraft(
            upstreamModel: configuration.routingTable.fallback.upstreamModel,
            effort: configuration.routingTable.fallback.reasoningEffort,
            verbosity: configuration.routingTable.fallback.textVerbosity,
            defaultClientEffort: configuration.routingTable.fallback.defaultClientEffort ?? "",
            maxAllowedEffort: configuration.routingTable.fallback.maxAllowedEffort ?? ""
        )
        self.fableRouteDraft = RouteDraft(upstreamModel: configuration.routingTable.effectiveFableRoute.upstreamModel, effort: configuration.routingTable.effectiveFableRoute.reasoningEffort, verbosity: configuration.routingTable.effectiveFableRoute.textVerbosity, defaultClientEffort: configuration.routingTable.effectiveFableRoute.defaultClientEffort ?? "", maxAllowedEffort: configuration.routingTable.effectiveFableRoute.maxAllowedEffort ?? "")
        self.advisorRouteDraft = RouteDraft(
            upstreamModel: configuration.advisorRoute.upstreamModel,
            effort: configuration.advisorRoute.reasoningEffort,
            verbosity: configuration.advisorRoute.textVerbosity
        )
        self.subscriptionAuthBookmarkDataDraft = configuration.subscriptionAuthBookmarkData
        self.daemon = GatewayDaemon(configuration: configuration, auth: subscriptionRefresherFactory(URL(fileURLWithPath: configuration.subscriptionAuthFilePath), configuration.subscriptionAuthBookmarkData), demo: demoMode, apiKeySession: apiKeySession)
        applyConfigurationStatus(configuration)
        syncDrafts(configuration)
        if offlinePreview { return }
        if !demoMode { refreshLaunchAtLogin() }
        if automaticallyLoadCatalog && !demoMode { Task { await loadUpstreamAccounts() } }
        refresh()
        refreshCancellable = Timer
            .publish(every: 2.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refresh()
            }
    }

    func installDemoCatalog() {
        let snapshot = DemoGateway.catalog()
        modelCatalogSnapshot = snapshot; availableChatGPTModels = snapshot.models; modelCatalogError = nil
        chatGPTAccounts = [SIWCAccountSummary(id: DemoGateway.accountID, label: "Demo — no real account", clientID: "demo", active: true, authorized: true)]
        authState = .ready; authText = "Demo — simulated responses"
    }

    func suspendSession() async {
        await flushPendingMappingSave()
        sessionActive = false
        cancelPendingMappingSave()
        modelCatalogLease = UUID()
        if isSigningIn { await chatGPTSignIn.cancel(); isSigningIn = false }
        await daemon.stop()
        daemonState = "stopped"
    }

    func resumeSession() { sessionActive = true; refresh() }

    func runDemoSample() {
        guard demoMode, daemonIsRunning, !demoSampleRunning else { return }
        demoSampleRunning = true; demoSampleResult = "Sending sample through the local gateway…"
        let config = currentConfiguration
        Task {
            defer { demoSampleRunning = false }
            do {
                var request = URLRequest(url: URL(string: config.endpoint + config.messagesPath)!)
                request.httpMethod = "POST"; request.timeoutInterval = 15
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(config.gatewayAuthToken, forHTTPHeaderField: "x-api-key")
                request.setValue("demo-sample-" + UUID().uuidString, forHTTPHeaderField: "x-claude-code-session-id")
                request.httpBody = Data(#"{"model":"claude-demo","max_tokens":256,"stream":false,"messages":[{"role":"user","content":"Show me how the local gateway works."}]}"#.utf8)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw SIWCError.remote("Demo request failed. Check Activity and Gateway settings.") }
                let json = try JSONDecoder().decode(JSONObject.self, from: data)
                demoSampleResult = (json.array("content") ?? []).compactMap { $0.objectValue?.string("text") }.joined(separator: "\n")
                await refreshSnapshot(runningText: "Demo sample completed · simulated response")
            } catch { demoSampleResult = error.localizedDescription }
        }
    }

    // MARK: Derived state

    var daemonIsRunning: Bool { daemonState == "running" }

    var isUpstreamReady: Bool {
        authState?.isReady == true
    }

    var requiresAuthAttention: Bool {
        guard let authState else { return false }
        return !authState.isReady
    }

    var canStartDaemon: Bool {
        daemonIsRunning || (!isChangingUpstream && isUpstreamReady && savedRoutingCatalogError == nil)
    }

    var primaryActionLabel: String {
        if daemonIsRunning { return "Pause" }
        switch authState {
        case .authorizationRequired?:
            return "Authorize"
        case .bookmarkResolutionFailed?:
            return "Reauthorize"
        case .ready?:
            return "Start"
        case .none:
            return "Checking"
        default:
            return "Fix auth"
        }
    }

    var primaryActionSystemImage: String {
        if daemonIsRunning { return "pause.fill" }
        switch authState {
        case .authorizationRequired?, .bookmarkResolutionFailed?:
            return "key.horizontal"
        case .ready?:
            return "play.fill"
        case .none:
            return "hourglass"
        default:
            return "exclamationmark.triangle"
        }
    }

    var authResolutionLabel: String {
        switch authState {
        case .authorizationRequired?:
            return "Authorize"
        case .bookmarkResolutionFailed?:
            return "Reauthorize"
        case .ready?:
            return "Authorized"
        case .none:
            return "Checking"
        default:
            return "Continue with ChatGPT"
        }
    }

    var authResolutionSystemImage: String {
        switch authState {
        case .authorizationRequired?, .bookmarkResolutionFailed?, .none:
            return "key.horizontal"
        case .ready?:
            return "checkmark.circle"
        default:
            return "folder.badge.questionmark"
        }
    }

    var authActionTitle: String {
        if usesAPIKey, requiresAuthAttention { return "OpenAI API key needed" }
        switch authState {
        case .authorizationRequired?:
            return "Authorize upstream auth"
        case .bookmarkResolutionFailed?:
            return "Reauthorize upstream auth"
        case .authFileMissing?:
            return "Auth file is missing"
        case .authFileUnreadable?:
            return "Auth file could not be read"
        case .authFileInvalid?:
            return "Auth file is invalid"
        case .missingAccessToken?:
            return "Auth file is missing access token"
        case .missingAccountID?:
            return "Auth file is missing account id"
        case .unknownFailure?:
            return "Auth check failed"
        case .ready?:
            return "Upstream auth ready"
        case .none:
            return "Checking upstream auth"
        }
    }

    var authInstructionText: String {
        "Continue with ChatGPT to authorize Claudex. Existing Codex credentials are not imported."
    }

    var headerDotState: MBDot.State {
        if authState == nil { return .idle }
        if requiresAuthAttention { return .warn }
        if !daemonIsRunning { return .idle }
        if !isUpstreamReady { return .warn }
        if recentFailureCount > 0 { return .warn }
        return .live
    }

    var headerStatusText: String {
        switch authState {
        case .none:
            return "Checking upstream auth"
        case .authorizationRequired?:
            return "Authorize auth file to enable gateway"
        case .bookmarkResolutionFailed?:
            return "Reauthorize auth file"
        case .authFileMissing?:
            return "Auth file missing"
        case .authFileUnreadable?:
            return "Auth file unreadable"
        case .authFileInvalid?:
            return "Auth file invalid"
        case .missingAccessToken?:
            return "Auth file missing access token"
        case .missingAccountID?:
            return "Auth file missing account id"
        case .unknownFailure?:
            return "Auth check failed"
        case .ready?:
            break
        }
        if !daemonIsRunning { return "Gateway paused" }
        if recentFailureCount > 0 { return "Gateway running · recent failures" }
        return "Gateway running"
    }

    var errorRate: Double {
        let completed = recentSuccessCount + recentFailureCount
        guard completed > 0 else { return 0 }
        return Double(recentFailureCount) / Double(completed)
    }

    var successRate: Double { 1 - errorRate }

    var endpointShortLabel: String {
        endpoint.replacingOccurrences(of: "http://", with: "")
    }

    var billingSourceName: String {
        if demoMode { return "None (Demo)" }
        return usesAPIKey ? "OpenAI API key" : "ChatGPT subscription"
    }

    var upstreamHostLabel: String {
        URL(string: currentConfiguration.responsesURL)?.host ?? currentConfiguration.responsesURL
    }

    var appVersion: String {
        let dict = Bundle.main.infoDictionary
        let short = dict?["CFBundleShortVersionString"] as? String
        let build = dict?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (s?, b?): return "v\(s) (\(b))"
        case let (s?, _):  return "v\(s)"
        case let (_, b?):  return "build \(b)"
        default:           return "dev"
        }
    }

    var formattedRequestsPerMinute: String {
        String(format: "%.1f", requestsPerMinute)
    }

    var latencySummary: String {
        let p50 = p50LatencyMilliseconds.map { "\($0) ms" } ?? "n/a"
        let p95 = p95LatencyMilliseconds.map { "\($0) ms" } ?? "n/a"
        return "\(p50) / \(p95)"
    }

    var routingInsights: [RoutingInsightRow] {
        let modelKeys: [(key: String, display: String)] = [
            ("opus", "Opus"),
            ("sonnet", "Sonnet"),
            ("haiku", "Haiku"),
        ]
        let metricsMap = doctorSnapshot?.traceDiagnostics.perClaudeModelMetrics ?? [:]
        return modelKeys.map { key, display in
            let resolved = currentConfiguration.routingTable.resolveWithMatch(for: "claude-\(key)-probe")
            let label = "\(resolved.route.upstreamModel) · \(resolved.route.reasoningEffort)"
            // Match full model name (e.g. "claude-opus-4-7") containing the keyword.
            let metrics = metricsMap.first { $0.key.lowercased().contains(key) }?.value
            return RoutingInsightRow(
                claudeModelKey: key,
                displayName: display,
                currentRouteLabel: label,
                metrics: metrics
            )
        }
    }

    var diagnosticsSummary: String {
        [
            "Daemon: \(daemonState)",
            "Endpoint: \(endpoint)",
            "Auth: \(authText)",
            "Last request: \(lastRequestOutcome)",
            "Requests: \(recentRequestCount)",
            "Successes: \(recentSuccessCount)",
            "Failures: \(recentFailureCount)",
            "Requests/min: \(formattedRequestsPerMinute)",
            "Latency p50/p95: \(latencySummary)",
            "Connectors: \(recentConnectorNames.joined(separator: ", "))",
            "Function calls: \(recentFunctionCallNames.joined(separator: ", "))",
            "Errors: \(recentErrorReasons.joined(separator: " | "))",
            "Trace: \(tracePath)",
        ].joined(separator: "\n")
    }

    // MARK: Actions

    func startDaemon() {
        guard canStartDaemon else {
            if isUpstreamReady { statusText = savedRoutingCatalogError ?? "Refresh models before starting" }
            else { resolveAuthBlockingState(for: "starting the gateway") }
            return
        }
        if offlinePreview { daemonState = "running"; statusText = "Gateway running"; showConnectionInstructions = true; return }
        Task {
            do {
                try await daemon.start()
                await refreshSnapshot(runningText: "Gateway running")
                showConnectionInstructions = true
            } catch {
                statusText = "Failed to start daemon: \(error.localizedDescription)"
            }
        }
    }

    func stopDaemon() {
        if offlinePreview { daemonState = "stopped"; statusText = "Gateway paused"; return }
        Task {
            await daemon.stop()
            await refreshSnapshot(runningText: "Claudex daemon stopped")
        }
    }

    func toggleDaemon() {
        if daemonIsRunning {
            stopDaemon()
        } else {
            startDaemon()
        }
    }

    func restartDaemon() {
        guard !offlinePreview else { return }
        guard canStartDaemon else {
            resolveAuthBlockingState(for: "restarting the gateway")
            return
        }
        Task {
            await daemon.stop()
            daemon = GatewayDaemon(configuration: currentConfiguration, auth: subscriptionRefresherFactory(URL(fileURLWithPath: currentConfiguration.subscriptionAuthFilePath), currentConfiguration.subscriptionAuthBookmarkData), demo: demoMode, apiKeySession: apiKeySession)
            do {
                try await daemon.start()
                await refreshSnapshot(runningText: "Claudex daemon restarted")
            } catch {
                statusText = "Failed to restart daemon: \(error.localizedDescription)"
            }
        }
    }

    func refresh() {
        guard !offlinePreview, sessionActive else { return }
        Task {
            await refreshSnapshot(runningText: statusText)
        }
    }

    func copyEnvSnippet() {
        guard isUpstreamReady else {
            resolveAuthBlockingState(for: "copying the Claude environment")
            return
        }
        copyToPasteboard(claudeLaunchSnippet)
        statusText = "Claude environment copied"
    }

    func copyGatewayToken() {
        copyToPasteboard(currentConfiguration.gatewayAuthToken)
        statusText = "Gateway token copied"
    }

    func copyEndpoint() {
        copyToPasteboard(endpoint)
        statusText = "Gateway endpoint copied"
    }

    func copyDiagnosticsSummary() {
        copyToPasteboard(diagnosticsSummary)
        statusText = "Diagnostics summary copied"
    }

    func openConfigurationLocation() { revealPath(configurationPath) }
    func openSubscriptionAuthLocation() { revealPath(subscriptionAuthFilePath) }
    func openTraceLocation() { revealPath(tracePath) }

    func updateSubscriptionAuthFilePathDraft(_ path: String) {
        subscriptionAuthFilePathDraft = path
        if path != currentConfiguration.subscriptionAuthFilePath {
            subscriptionAuthBookmarkDataDraft = nil
        }
    }

    @Published var modelCatalogSnapshot: SIWCModelCatalogSnapshot?
    @Published var availableChatGPTModels: [SIWCModelSummary] = []
    @Published var modelCatalogError: String?
    @Published var isLoadingModelCatalog = false
    @Published var chatGPTAccounts: [SIWCAccountSummary] = []
    @Published var signInError: String?
    @Published var isSigningIn = false
    @Published private(set) var upstreamPane: UpstreamMode
    @Published private(set) var apiKeyAccountID: String?
    @Published private(set) var apiKeyError: String?
    @Published private(set) var isChangingUpstream = false
    private var apiKeyRejected = false

    var usesAPIKey: Bool { currentConfiguration.upstreamMode == .openAIAPIKey }
    var hasAPIKey: Bool { apiKeyAccountID != nil }
    var apiKeyConnectionStatus: String {
        if apiKeyRejected { return "Verification needed" }
        if usesAPIKey && modelCatalogSnapshot?.accountID == apiKeyAccountID && modelCatalogSnapshot != nil {
            return "Verified · In use"
        }
        return usesAPIKey ? "Saved · In use" : "Saved"
    }
    var isShowingActiveUpstream: Bool { upstreamPane == currentConfiguration.upstreamMode }

    private var activeCatalogID: String? {
        usesAPIKey ? apiKeyAccountID : chatGPTAccounts.first(where: { $0.active && $0.authorized })?.id
    }

    var canRefreshUpstreamModels: Bool { activeCatalogID != nil && !isLoadingModelCatalog && !isChangingUpstream }

    func loadUpstreamAccounts() async {
        guard !demoMode, !offlinePreview, sessionActive, !isChangingUpstream else { return }
        do {
            let accountID = try await apiKeySession.loadCurrent().accountID
            guard sessionActive, !isChangingUpstream else { return }
            apiKeyAccountID = accountID
        } catch {
            guard sessionActive, !isChangingUpstream else { return }
            apiKeyAccountID = nil
            apiKeyError = (error as? OpenAIAPIKeyError) == .missing ? nil : error.localizedDescription
        }
        if usesAPIKey { await refreshUpstreamModels(force: false) }
        else { await loadChatGPTAccounts() }
    }

    func selectUpstreamPane(_ mode: UpstreamMode) async {
        guard !demoMode, sessionActive, !isChangingUpstream else { return }
        upstreamPane = mode
        apiKeyError = nil
        guard mode != currentConfiguration.upstreamMode, mode == .chatGPTSubscription || hasAPIKey else { return }
        isChangingUpstream = true
        defer { isChangingUpstream = false }
        do { try await activateUpstream(mode) }
        catch {
            upstreamPane = currentConfiguration.upstreamMode
            statusText = "Failed to change connection: " + error.localizedDescription
        }
    }

    @discardableResult
    func saveAndVerifyAPIKey(_ key: String) async -> Bool {
        guard !demoMode, !offlinePreview, sessionActive, !isChangingUpstream else { return false }
        isChangingUpstream = true
        apiKeyError = nil
        defer { isChangingUpstream = false }
        if usesAPIKey { await pauseForUpstreamChange() }
        do {
            let snapshot = try await apiKeySession.saveVerifiedKey(key)
            apiKeyAccountID = snapshot.accountID
            apiKeyRejected = false
            if usesAPIKey {
                resetUpstreamCatalog()
                installCatalog(snapshot)
                await refreshSnapshot(runningText: "Gateway paused after API key change")
            } else {
                try await activateUpstream(.openAIAPIKey, apiCatalog: snapshot)
            }
            return true
        } catch {
            apiKeyError = error.localizedDescription
            return false
        }
    }

    func removeAPIKey() async {
        guard !demoMode, !offlinePreview, sessionActive, !isChangingUpstream else { return }
        isChangingUpstream = true
        apiKeyError = nil
        defer { isChangingUpstream = false }
        if usesAPIKey { await pauseForUpstreamChange() }
        do {
            try await apiKeySession.removeKey()
            apiKeyAccountID = nil
            apiKeyRejected = false
            if usesAPIKey {
                resetUpstreamCatalog()
                await refreshSnapshot(runningText: "API key removed")
            }
        } catch { apiKeyError = error.localizedDescription }
    }

    private func activateUpstream(_ mode: UpstreamMode, apiCatalog: SIWCModelCatalogSnapshot? = nil) async throws {
        await pauseForUpstreamChange()
        // Preserve a valid edit that is still waiting for the autosave debounce.
        if modelCatalogUsable {
            await flushPendingMappingSave()
        }
        let saved = try configurationStore.saveVerified(configuration: currentConfiguration.selectingUpstream(mode))
        cancelPendingMappingSave()
        mappingSaveStatus = ""
        routingSaveError = nil
        resetUpstreamCatalog()
        syncRoutingDraftsFromConfiguration(saved)
        upstreamPane = mode
        await replaceDaemon(with: saved, restartIfRunning: false)
        if let apiCatalog { installCatalog(apiCatalog) }
        else if !offlinePreview {
            if mode == .chatGPTSubscription { await loadChatGPTAccounts() }
            else { await refreshUpstreamModels(force: false) }
        }
        statusText = "Gateway paused after connection change"
    }

    private func pauseForUpstreamChange() async {
        if !offlinePreview { await daemon.stop() }
        daemonState = "stopped"
        showConnectionInstructions = false
    }

    private func resetUpstreamCatalog() {
        catalogAccountID = nil
        modelCatalogLease = UUID()
        isLoadingModelCatalog = false
        modelCatalogSnapshot = nil
        availableChatGPTModels = []
        modelCatalogError = nil
    }

    private func installCatalog(_ snapshot: SIWCModelCatalogSnapshot) {
        modelCatalogSnapshot = snapshot
        availableChatGPTModels = snapshot.models
        modelCatalogError = nil
    }

    func refreshUpstreamModels(force: Bool = true) async {
        guard usesAPIKey else { await loadChatGPTModelCatalog(force: force); return }
        guard !offlinePreview, let expected = apiKeyAccountID, !isLoadingModelCatalog,
              force || !modelCatalogUsable else { return }
        let lease = UUID()
        modelCatalogLease = lease
        isLoadingModelCatalog = true
        defer { if modelCatalogLease == lease { isLoadingModelCatalog = false } }
        do {
            let snapshot = try await apiKeySession.modelCatalog(force: force)
            guard modelCatalogLease == lease, apiKeyAccountID == snapshot.accountID, expected == snapshot.accountID else { return }
            apiKeyError = nil
            apiKeyRejected = false
            installCatalog(snapshot)
            await refreshSnapshot(runningText: statusText)
        } catch {
            guard modelCatalogLease == lease else { return }
            modelCatalogError = error.localizedDescription
            if let failure = error as? OpenAIAPIKeyError {
                switch failure {
                case .invalid, .denied:
                    apiKeyError = failure.localizedDescription
                    apiKeyRejected = true
                    await pauseForUpstreamChange()
                    await refreshSnapshot(runningText: "Gateway paused after API key rejection")
                default:
                    break
                }
            }
        }
    }
    private let chatGPTSignIn = SIWCSignIn()

    func beginChatGPTSignIn(accountID: String? = nil) {
        guard !demoMode, sessionActive else { return }
        if offlinePreview { isSigningIn = true; signInError = nil; return }
        isSigningIn = true; signInError = nil
        chatGPTSignIn.onCompletion = { [weak self] result in
            guard let self else { return }
            self.isSigningIn = false
            if case .failure(let error) = result { self.signInError = error.localizedDescription }
            let succeeded = (try? result.get()) != nil
            Task { await self.loadChatGPTAccounts(forceCatalogRefresh: succeeded); self.refresh() }
        }
        Task {
            do {
                let url = try await chatGPTSignIn.start(accountID: accountID)
                guard NSWorkspace.shared.open(url) else { throw SIWCError.remote("browser_unavailable") }
            } catch {
                await chatGPTSignIn.cancel(); isSigningIn = false; signInError = error.localizedDescription
            }
        }
    }
    func cancelChatGPTSignIn() {
        if offlinePreview { isSigningIn = false; return }
        Task { await chatGPTSignIn.cancel(); isSigningIn = false }
    }
    var modelCatalogUsable: Bool {
        if demoMode { return modelCatalogSnapshot != nil }
        guard let snapshot = modelCatalogSnapshot,
              snapshot.accountID == activeCatalogID,
              snapshot.isFresh(), modelCatalogError == nil else { return false }
        return true
    }
    var modelCatalogStatus: String {
        if demoMode { return "Sample models · simulated · no account required" }
        if isLoadingModelCatalog { return "Updating account models…" }
        if let error = modelCatalogError { return (modelCatalogSnapshot == nil ? "Models unavailable: " : "Using last verified model list; refresh failed: ") + error }
        guard let snapshot = modelCatalogSnapshot else { return usesAPIKey ? "Verify the API key or refresh its model list." : "Sign in or refresh the account model list." }
        let stamp = snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened)
        return modelCatalogUsable ? "Account models · updated " + stamp + " · cache valid for 1 hour"
            : "Model list stale · last updated " + stamp + " · refresh to discover changes"
    }
    func routingCatalogError(_ routes: [ModelRoute], followClientEffort: Bool? = nil) -> String? {
        guard modelCatalogUsable, let snapshot = modelCatalogSnapshot else { return "Refresh the selected account's model list before saving new routing choices." }
        return routes.compactMap { snapshot.validationError(for: $0, followClientEffort: followClientEffort ?? allowClaudeAdjustment) }.first
    }
    private var savedExecutorRoutes: [ModelRoute] {
        (currentConfiguration.routingTable.singleModelMode == true ? [] : currentConfiguration.routingTable.rules.map(\.route) + [currentConfiguration.routingTable.effectiveFableRoute]) + [currentConfiguration.routingTable.fallback]
    }
    var claudeCompactionWindow: Int? {
        guard let snapshot = modelCatalogSnapshot,
              snapshot.accountID == activeCatalogID else { return nil }
        return snapshot.claudeCompactionWindow(for: savedExecutorRoutes)
    }
    var claudeLaunchSnippet: String {
        guard let window = claudeCompactionWindow else { return envSnippet }
        return envSnippet + "\nexport CLAUDE_CODE_AUTO_COMPACT_WINDOW=\(window)"
    }
    var savedRoutingCatalogError: String? {
        if usesAPIKey && !modelCatalogUsable {
            return hasAPIKey ? "Refresh the API key’s models before starting." : "Add an OpenAI API key before starting."
        }
        if usesAPIKey && savedExecutorRoutes.contains(where: { $0.upstreamModel.isEmpty }) {
            return "Choose and save a model for Claude Code."
        }
        guard let snapshot = modelCatalogSnapshot,
              snapshot.accountID == activeCatalogID else { return nil }
        let executorError = savedExecutorRoutes.compactMap {
            snapshot.validationError(for: $0, followClientEffort: currentConfiguration.routingTable.allowClientEffort == true)
        }.first
        guard usesAPIKey, executorError == nil else { return executorError }
        if currentConfiguration.advisorRoute.upstreamModel.isEmpty { return "Choose and save a model for Advisor." }
        return snapshot.validationError(for: currentConfiguration.advisorRoute).map { "Advisor · " + $0 }
    }
    func loadChatGPTModelCatalog(force: Bool = true) async {
        if demoMode { installDemoCatalog(); return }
        guard !usesAPIKey else { return }
        guard let expectedAccount = chatGPTAccounts.first(where: { $0.active && $0.authorized })?.id,
              !isLoadingModelCatalog else { return }
        let lease = UUID(); modelCatalogLease = lease
        isLoadingModelCatalog = true
        defer { if modelCatalogLease == lease { isLoadingModelCatalog = false } }
        do {
            let snapshot = try await modelCatalog.load(accountID: expectedAccount, force: force)
            guard modelCatalogLease == lease,
                  chatGPTAccounts.first(where: { $0.active && $0.authorized })?.id == expectedAccount else { return }
            modelCatalogSnapshot = snapshot; availableChatGPTModels = snapshot.models; modelCatalogError = nil
        } catch {
            guard modelCatalogLease == lease else { return }
            modelCatalogSnapshot = try? await modelCatalog.cached(accountID: expectedAccount)
            availableChatGPTModels = modelCatalogSnapshot?.models ?? []
            modelCatalogError = error.localizedDescription
            if SIWCModelCatalog.isAuthorizationFailure(error) { authState = .authorizationRequired }
        }
    }
    func loadChatGPTAccounts(forceCatalogRefresh: Bool = false) async {
        guard !demoMode, !usesAPIKey, sessionActive else { return }
        guard !offlinePreview else { return }
        do {
            let accounts = try await SIWCAuth.shared.accounts()
            guard sessionActive, !usesAPIKey else { return }
            chatGPTAccounts = accounts
            let active = accounts.first(where: { $0.active && $0.authorized })?.id
            if catalogAccountID != active {
                catalogAccountID = active; modelCatalogLease = UUID(); isLoadingModelCatalog = false
                availableChatGPTModels = []; modelCatalogSnapshot = nil; modelCatalogError = nil
                if daemonIsRunning { await daemon.stop(); await refreshSnapshot(runningText: "Gateway paused after account change") }
                if active != nil { await loadChatGPTModelCatalog(force: forceCatalogRefresh) }
            } else if forceCatalogRefresh { await loadChatGPTModelCatalog(force: true) }
        } catch {
            guard !usesAPIKey else { return }
            chatGPTAccounts = []; availableChatGPTModels = []; modelCatalogSnapshot = nil
            modelCatalogLease = UUID(); isLoadingModelCatalog = false; catalogAccountID = nil
            signInError = error.localizedDescription; modelCatalogError = error.localizedDescription
        }
    }
    func selectChatGPTAccount(_ id: String) {
        guard !demoMode else { return }
        cancelPendingMappingSave()
        mappingSaveStatus = "Refresh models for the selected account before editing"
        if offlinePreview { daemonState = "stopped"; modelCatalogSnapshot = nil; availableChatGPTModels = []; modelCatalogError = "Account changed. Refresh models to continue."; return }
        Task {
            do { try await SIWCAuth.shared.select(id); await loadChatGPTAccounts(forceCatalogRefresh: true); refresh() }
            catch { signInError = error.localizedDescription }
        }
    }
    func signOutChatGPT(_ id: String) {
        guard !demoMode else { return }
        if offlinePreview { chatGPTAccounts = []; authState = .authorizationRequired; modelCatalogSnapshot = nil; availableChatGPTModels = []; daemonState = "stopped"; return }
        Task {
            do {
                let revoked = try await SIWCAuth.shared.signOut(id)
                signInError = revoked ? nil : "Signed out locally. Remote revocation was not confirmed; disconnect Claudex in ChatGPT Settings."
                await loadChatGPTAccounts(); refresh()
            } catch { signInError = error.localizedDescription }
        }
    }

    func openApplicationSupportDirectory() {
        let directory = URL(fileURLWithPath: configurationPath).deletingLastPathComponent().path
        revealPath(directory)
    }

    func saveGatewaySettings() {
        guard let port = Int(gatewayPortDraft), (1...65_535).contains(port) else {
            statusText = "Port must be between 1 and 65535"
            return
        }
        guard canPersistDraftAuthPath() else { return }
        persistConfiguration(
            host: gatewayHostDraft,
            port: port,
            responsesURL: responsesURLDraft,
            executorModel: currentConfiguration.executorModel,
            advisorModel: currentConfiguration.advisorModel,
            subscriptionAuthFilePath: subscriptionAuthFilePathDraft,
            subscriptionAuthBookmarkData: subscriptionAuthBookmarkDataDraft,
            statusMessage: "Gateway settings saved"
        )
    }

    func saveLegacyUpstreamSettings() {
        guard let port = Int(gatewayPortDraft), (1...65_535).contains(port) else {
            statusText = "Port must be between 1 and 65535"
            return
        }
        guard canPersistDraftAuthPath() else { return }
        persistConfiguration(
            host: gatewayHostDraft,
            port: port,
            responsesURL: responsesURLDraft,
            executorModel: currentConfiguration.executorModel,
            advisorModel: currentConfiguration.advisorModel,
            subscriptionAuthFilePath: subscriptionAuthFilePathDraft,
            subscriptionAuthBookmarkData: subscriptionAuthBookmarkDataDraft,
            statusMessage: "Upstream settings saved"
        )
    }

    func addRoutingRule() {
        routingRulesDraft.append(
            RoutingRuleDraft(keyword: "", upstreamModel: fallbackRouteDraft.upstreamModel, effort: fallbackRouteDraft.effort, verbosity: fallbackRouteDraft.verbosity, defaultClientEffort: fallbackRouteDraft.defaultClientEffort, maxAllowedEffort: fallbackRouteDraft.maxAllowedEffort)
        )
    }

    func removeRoutingRule(id: UUID) {
        routingRulesDraft.removeAll { $0.id == id }
    }

    func moveRoutingRule(from source: IndexSet, to destination: Int) {
        routingRulesDraft.move(fromOffsets: source, toOffset: destination)
    }

    func enableMappingAutosave() {
        guard mappingAutosaveSubscriptions.isEmpty else { return }
        Publishers.MergeMany([
            $routingRulesDraft.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            $fableRouteDraft.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            $fallbackRouteDraft.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            $advisorRouteDraft.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            $useAdvancedRouting.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            $allowClaudeAdjustment.dropFirst().map { _ in () }.eraseToAnyPublisher()
        ]).sink { [weak self] in
            guard let self, !self.isSyncingRoutingDrafts else { return }
            self.scheduleMappingSave()
        }.store(in: &mappingAutosaveSubscriptions)
    }

    func scheduleMappingSave() {
        cancelPendingMappingSave()
        let generation = mappingEditGeneration
        mappingSaveStatus = "Saving…"
        mappingSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !Task.isCancelled, generation == self.mappingEditGeneration else { return }
            await self.savePendingMapping(generation: generation)
        }
    }

    private func cancelPendingMappingSave() {
        mappingSaveTask?.cancel()
        mappingSaveTask = nil
        mappingEditGeneration += 1
    }

    private func flushPendingMappingSave() async {
        guard mappingSaveTask != nil else { return }
        cancelPendingMappingSave()
        await savePendingMapping(generation: mappingEditGeneration)
    }

    private func savePendingMapping(generation: Int) async {
        mappingSaveTask = nil
        await saveRoutingAndApply(syncSavedDrafts: false, onlyRouting: true)
        guard generation == mappingEditGeneration else { return }
        mappingSaveStatus = routingSaveError == nil ? "Saved" : "Not saved · last saved mapping remains active"
    }

    func saveRoutingAndApply(syncSavedDrafts: Bool = true, onlyRouting: Bool = false) async {
        guard let port = onlyRouting ? currentConfiguration.port : Int(gatewayPortDraft), (1...65_535).contains(port) else {
            routingSaveError = "Port must be between 1 and 65535"
            statusText = routingSaveError ?? statusText
            return
        }
        guard onlyRouting || canPersistDraftAuthPath() else { return }

        let trimmedRules = routingRulesDraft.map { draft in
            RoutingRuleDraft(
                id: draft.id,
                keyword: draft.keyword.trimmingCharacters(in: .whitespacesAndNewlines),
                upstreamModel: draft.upstreamModel,
                effort: draft.effort,
                verbosity: draft.verbosity,
                defaultClientEffort: draft.defaultClientEffort,
                maxAllowedEffort: draft.maxAllowedEffort
            )
        }
        guard !useAdvancedRouting || trimmedRules.allSatisfy({ !$0.keyword.isEmpty }) else {
            routingSaveError = "Routing rule keywords cannot be empty"
            statusText = routingSaveError ?? statusText
            return
        }

        routingSaveError = nil
        let table = ModelRoutingTable(
            rules: trimmedRules.map { draft in
                ModelRoutingRule(
                    match: draft.keyword,
                    route: ModelRoute(
                        upstreamModel: draft.upstreamModel,
                        reasoningEffort: draft.effort,
                        textVerbosity: draft.verbosity,
                        defaultClientEffort: draft.defaultClientEffort.isEmpty ? nil : draft.defaultClientEffort,
                        maxAllowedEffort: draft.maxAllowedEffort.isEmpty ? nil : draft.maxAllowedEffort
                    )
                )
            },
            fallback: ModelRoute(
                upstreamModel: fallbackRouteDraft.upstreamModel,
                reasoningEffort: fallbackRouteDraft.effort,
                textVerbosity: fallbackRouteDraft.verbosity,
                defaultClientEffort: fallbackRouteDraft.defaultClientEffort.isEmpty ? nil : fallbackRouteDraft.defaultClientEffort,
                maxAllowedEffort: fallbackRouteDraft.maxAllowedEffort.isEmpty ? nil : fallbackRouteDraft.maxAllowedEffort
            ),
            singleModelMode: !useAdvancedRouting,
            allowClientEffort: allowClaudeAdjustment,
            fableRoute: fableRouteDraft.route
        )
        let advisor = ModelRoute(
            upstreamModel: advisorRouteDraft.upstreamModel,
            reasoningEffort: advisorRouteDraft.effort,
            textVerbosity: advisorRouteDraft.verbosity
        )
        if let error = routingCatalogError((useAdvancedRouting ? table.rules.map(\.route) + [table.effectiveFableRoute] : []) + [table.fallback]) ?? (advisor == currentConfiguration.advisorRoute ? nil : routingCatalogError([advisor], followClientEffort: false)) {
            routingSaveError = error; statusText = error; return
        }

        let saved: RouterConfiguration
        do { saved = try configurationStore.saveVerified(
            configuration: RouterConfiguration(
                host: onlyRouting ? currentConfiguration.host : gatewayHostDraft,
                port: port,
                healthPath: currentConfiguration.healthPath,
                messagesPath: currentConfiguration.messagesPath,
                countTokensPath: currentConfiguration.countTokensPath,
                responsesURL: onlyRouting ? currentConfiguration.responsesURL : responsesURLDraft,
                routingTable: table,
                advisorRoute: advisor,
                upstreamMode: currentConfiguration.upstreamMode,
                inactiveRouting: currentConfiguration.inactiveRouting,
                pendingToolTurnTTLSeconds: currentConfiguration.pendingToolTurnTTLSeconds,
                advisorContextMessageLimit: currentConfiguration.advisorContextMessageLimit,
                gatewayAuthToken: currentConfiguration.gatewayAuthToken,
                gatewayAuthHeader: currentConfiguration.gatewayAuthHeader,
                subscriptionAuthFilePath: onlyRouting ? currentConfiguration.subscriptionAuthFilePath : subscriptionAuthFilePathDraft,
                subscriptionAuthBookmarkData: onlyRouting ? currentConfiguration.subscriptionAuthBookmarkData : subscriptionAuthBookmarkDataDraft,
                configurationPath: currentConfiguration.configurationPath,
                configurationWarning: currentConfiguration.configurationWarning
            )
        )
        } catch {
            routingSaveError = error.localizedDescription
            return
        }
        currentConfiguration = saved
        applyConfigurationStatus(saved)
        if syncSavedDrafts { syncDrafts(saved) }
        if let routingUpdateApplier {
            await routingUpdateApplier(table, advisor)
        } else if !offlinePreview {
            await daemon.applyRoutingUpdate(table: table, advisorRoute: advisor)
        }
        await refreshSnapshot(runningText: "Routing and upstream settings saved")
    }

    func refreshTokenNow() async {
        guard !demoMode, !usesAPIKey else { return }
        guard !offlinePreview else { return }
        guard !isRefreshingToken else { return }
        isRefreshingToken = true
        tokenRefreshError = nil
        defer { isRefreshingToken = false }

        do {
            let refresher = subscriptionRefresherFactory(
                URL(fileURLWithPath: currentConfiguration.subscriptionAuthFilePath),
                currentConfiguration.subscriptionAuthBookmarkData
            )
            _ = try await refresher.refreshAndReload()
            await refreshSnapshot(runningText: "Subscription token refreshed")
        } catch {
            tokenRefreshError = error.localizedDescription
            statusText = "Token refresh failed: \(error.localizedDescription)"
        }
    }

    func startTokenStatusPolling() async {
        guard !offlinePreview else { return }
        while !Task.isCancelled && sessionActive {
            await refreshSnapshot(runningText: statusText)
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func regenerateGatewayToken() {
        guard !offlinePreview else { return }
        Task {
            let wasRunning = daemonIsRunning
            let saved = configurationStore.regenerateGatewayToken(from: currentConfiguration)
            await replaceDaemon(with: saved, restartIfRunning: wasRunning)
            syncDrafts(saved)
            statusText = "Gateway token regenerated"
        }
    }

    func reloadPersistedConfiguration() {
        cancelPendingMappingSave()
        mappingSaveStatus = "Restored saved mapping"; routingSaveError = nil
        let configuration = configurationStore.loadOrCreate()
        if configuration.upstreamMode != currentConfiguration.upstreamMode {
            Task {
                await pauseForUpstreamChange()
                upstreamPane = configuration.upstreamMode
                resetUpstreamCatalog()
                syncDrafts(configuration)
                await replaceDaemon(with: configuration, restartIfRunning: false)
                await loadUpstreamAccounts()
            }
            return
        }
        applyConfigurationStatus(configuration)
        syncDrafts(configuration)
        if !offlinePreview && !demoMode { refreshLaunchAtLogin() }
        statusText = "Configuration reloaded"
        refresh()
    }

    func toggleLaunchAtLogin() {
        guard !demoMode else { return }
        guard !offlinePreview else { return }
        do {
            try launchAtLoginController.setEnabled(!launchAtLoginEnabled)
            refreshLaunchAtLogin()
            statusText = launchAtLoginText
        } catch {
            statusText = "Launch at login update failed: \(error.localizedDescription)"
        }
    }

    func stopForTermination() async {
        await flushPendingMappingSave()
        await daemon.stop()
    }
    func quit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: Private

    private func persistConfiguration(
        host: String,
        port: Int,
        responsesURL: String,
        executorModel: String,
        advisorModel: String,
        subscriptionAuthFilePath: String,
        subscriptionAuthBookmarkData: Data?,
        statusMessage: String
    ) {
        Task {
            let wasRunning = daemonIsRunning
            // Update only the fallback upstream model + advisor upstream model from the UI drafts;
            // preserve existing routing rules so a Settings save does not wipe the defaultTable.
            let existingTable = currentConfiguration.routingTable
            let updatedTable = ModelRoutingTable(
                rules: existingTable.rules,
                fallback: ModelRoute(
                    upstreamModel: executorModel,
                    reasoningEffort: existingTable.fallback.reasoningEffort,
                    textVerbosity: existingTable.fallback.textVerbosity,
                    defaultClientEffort: existingTable.fallback.defaultClientEffort,
                    maxAllowedEffort: existingTable.fallback.maxAllowedEffort
                ),
                singleModelMode: existingTable.singleModelMode,
                allowClientEffort: existingTable.allowClientEffort,
                fableRoute: existingTable.fableRoute
            )
            let existingAdvisor = currentConfiguration.advisorRoute
            let updatedAdvisor = ModelRoute(
                upstreamModel: advisorModel,
                reasoningEffort: existingAdvisor.reasoningEffort,
                textVerbosity: existingAdvisor.textVerbosity
            )
            let saved = configurationStore.save(
                configuration: RouterConfiguration(
                    host: host,
                    port: port,
                    healthPath: currentConfiguration.healthPath,
                    messagesPath: currentConfiguration.messagesPath,
                    countTokensPath: currentConfiguration.countTokensPath,
                    responsesURL: responsesURL,
                    routingTable: updatedTable,
                    advisorRoute: updatedAdvisor,
                    upstreamMode: currentConfiguration.upstreamMode,
                    inactiveRouting: currentConfiguration.inactiveRouting,
                    gatewayAuthToken: currentConfiguration.gatewayAuthToken,
                    gatewayAuthHeader: currentConfiguration.gatewayAuthHeader,
                    subscriptionAuthFilePath: subscriptionAuthFilePath,
                    subscriptionAuthBookmarkData: subscriptionAuthBookmarkData,
                    configurationPath: currentConfiguration.configurationPath,
                    configurationWarning: currentConfiguration.configurationWarning
                )
            )
            await replaceDaemon(with: saved, restartIfRunning: wasRunning)
            syncDrafts(saved)
            statusText = wasRunning ? "\(statusMessage); daemon restarted" : statusMessage
        }
    }

    private func persistSubscriptionAuthAuthorization(path: String, bookmarkData: Data) async {
        let wasRunning = daemonIsRunning
        // Auth-file authorization does not change routing; preserve the existing routingTable + advisorRoute.
        let saved = configurationStore.save(
            configuration: RouterConfiguration(
                host: currentConfiguration.host,
                port: currentConfiguration.port,
                healthPath: currentConfiguration.healthPath,
                messagesPath: currentConfiguration.messagesPath,
                countTokensPath: currentConfiguration.countTokensPath,
                responsesURL: currentConfiguration.responsesURL,
                routingTable: currentConfiguration.routingTable,
                advisorRoute: currentConfiguration.advisorRoute,
                upstreamMode: currentConfiguration.upstreamMode,
                inactiveRouting: currentConfiguration.inactiveRouting,
                gatewayAuthToken: currentConfiguration.gatewayAuthToken,
                gatewayAuthHeader: currentConfiguration.gatewayAuthHeader,
                subscriptionAuthFilePath: path,
                subscriptionAuthBookmarkData: bookmarkData,
                configurationPath: currentConfiguration.configurationPath,
                configurationWarning: currentConfiguration.configurationWarning
            )
        )
        await replaceDaemon(with: saved, restartIfRunning: wasRunning)
        syncDrafts(saved)
        statusText = wasRunning
            ? "Auth file authorized; daemon restarted"
            : "Auth file authorized"
    }

    private func replaceDaemon(with configuration: RouterConfiguration, restartIfRunning: Bool) async {
        if restartIfRunning {
            await daemon.stop()
        }
        currentConfiguration = configuration
        applyConfigurationStatus(configuration)
        daemon = GatewayDaemon(configuration: configuration, auth: subscriptionRefresherFactory(URL(fileURLWithPath: configuration.subscriptionAuthFilePath), configuration.subscriptionAuthBookmarkData), demo: demoMode, apiKeySession: apiKeySession)
        if restartIfRunning {
            do {
                try await daemon.start()
            } catch {
                statusText = "Saved, but failed to restart daemon: \(error.localizedDescription)"
            }
        }
        await refreshSnapshot(runningText: statusText)
    }

    private func refreshSnapshot(runningText: String) async {
        guard !offlinePreview, sessionActive else { return }
        let observedDaemon = daemon
        let snapshot = await observedDaemon.snapshot()
        guard sessionActive, observedDaemon === daemon else { return }
        daemonState = snapshot.daemonState
        endpoint = "http://\(snapshot.host):\(snapshot.port)"
        statusText = runningText
        tracePath = snapshot.tracePath
        recentTraceLines = snapshot.recentTraceLines
        configurationPath = snapshot.configurationPath
        configurationWarning = snapshot.configurationWarning
        subscriptionAuthFilePath = snapshot.subscriptionAuthFilePath
        authState = usesAPIKey && apiKeyRejected ? .authorizationRequired : snapshot.authState
        gatewayTokenText = "Configured · hidden"
        traceStageCounts = snapshot.traceDiagnostics.recentStageCounts
        recentFunctionCallNames = snapshot.traceDiagnostics.recentFunctionCallNames
        recentConnectorNames = snapshot.traceDiagnostics.recentConnectorNames
        recentRejectedPaths = snapshot.traceDiagnostics.recentRejectedPaths
        recentRequestCount = snapshot.traceDiagnostics.recentRequestCount
        recentSuccessCount = snapshot.traceDiagnostics.recentSuccessCount
        recentFailureCount = snapshot.traceDiagnostics.recentFailureCount
        requestsPerMinute = snapshot.traceDiagnostics.requestsPerMinute
        lastRequestOutcome = humanizeOutcome(snapshot.traceDiagnostics.lastRequestOutcome)
        lastLatencyMilliseconds = snapshot.traceDiagnostics.lastLatencyMilliseconds
        p50LatencyMilliseconds = snapshot.traceDiagnostics.p50LatencyMilliseconds
        p95LatencyMilliseconds = snapshot.traceDiagnostics.p95LatencyMilliseconds
        recentErrorReasons = snapshot.traceDiagnostics.recentErrorReasons
        doctorSnapshot = snapshot
        activeRequestCount = snapshot.pendingToolTurnsCount
        traffic = snapshot.traffic
        if let traffic {
            recentRequestCount = traffic.requests
            recentSuccessCount = traffic.successes
            recentFailureCount = traffic.errors
            lastRequestOutcome = traffic.lastOutcome ?? "No completed request"
            p50LatencyMilliseconds = traffic.p50LatencyMilliseconds
            p95LatencyMilliseconds = traffic.p95LatencyMilliseconds
            requestsPerMinute = Double(traffic.requests) / 5
            lastLatencyMilliseconds = traffic.lastLatencyMilliseconds
            recentErrorReasons = traffic.lastError.map { [$0] } ?? []
        }
        if usesAPIKey {
            authText = apiKeyRejected ? (apiKeyError ?? "OpenAI API key rejected")
                : snapshot.authError ?? "OpenAI API key configured"
        } else if snapshot.chatGPTAuthenticated {
            authText = "ChatGPT auth ready (\(snapshot.accountIDSuffix ?? "unknown"))"
        } else {
            authText = snapshot.authError ?? "ChatGPT auth missing"
        }
        if demoMode { authText = "Demo — simulated responses; no real account connected" }
        doctorNotes = makeDoctorNotes(configurationWarning: snapshot.configurationWarning)
    }

    private func applyConfigurationStatus(_ configuration: RouterConfiguration) {
        currentConfiguration = configuration
        endpoint = configuration.endpoint
        envSnippet = configuration.claudeEnvironmentSnippet
        connectionCheckCommand = configuration.claudeConnectionCheckCommand
        configurationPath = configuration.configurationPath
        configurationWarning = configuration.configurationWarning
        subscriptionAuthFilePath = configuration.subscriptionAuthFilePath
        gatewayTokenText = "Configured · hidden"
        doctorNotes = makeDoctorNotes(configurationWarning: configuration.configurationWarning)
    }

    private func syncDrafts(_ configuration: RouterConfiguration) {
        gatewayHostDraft = configuration.host
        gatewayPortDraft = String(configuration.port)
        responsesURLDraft = configuration.responsesURL
        subscriptionAuthFilePathDraft = configuration.subscriptionAuthFilePath
        subscriptionAuthBookmarkDataDraft = configuration.subscriptionAuthBookmarkData
        syncRoutingDraftsFromConfiguration(configuration)
    }

    func syncRoutingDraftsFromConfiguration(_ configuration: RouterConfiguration? = nil) {
        let configuration = configuration ?? currentConfiguration
        isSyncingRoutingDrafts = true
        defer { isSyncingRoutingDrafts = false }
        allowClaudeAdjustment = configuration.routingTable.allowClientEffort == true
        useAdvancedRouting = configuration.routingTable.singleModelMode.map { !$0 } ?? true
        routingRulesDraft = configuration.routingTable.rules.map { rule in
            RoutingRuleDraft(
                keyword: rule.match,
                upstreamModel: rule.route.upstreamModel,
                effort: rule.route.reasoningEffort,
                verbosity: rule.route.textVerbosity,
                defaultClientEffort: rule.route.defaultClientEffort ?? "",
                maxAllowedEffort: rule.route.maxAllowedEffort ?? ""
            )
        }
        fallbackRouteDraft = RouteDraft(
            upstreamModel: configuration.routingTable.fallback.upstreamModel,
            effort: configuration.routingTable.fallback.reasoningEffort,
            verbosity: configuration.routingTable.fallback.textVerbosity,
            defaultClientEffort: configuration.routingTable.fallback.defaultClientEffort ?? "",
            maxAllowedEffort: configuration.routingTable.fallback.maxAllowedEffort ?? ""
        )
        fableRouteDraft = RouteDraft(upstreamModel: configuration.routingTable.effectiveFableRoute.upstreamModel, effort: configuration.routingTable.effectiveFableRoute.reasoningEffort, verbosity: configuration.routingTable.effectiveFableRoute.textVerbosity, defaultClientEffort: configuration.routingTable.effectiveFableRoute.defaultClientEffort ?? "", maxAllowedEffort: configuration.routingTable.effectiveFableRoute.maxAllowedEffort ?? "")
        advisorRouteDraft = RouteDraft(
            upstreamModel: configuration.advisorRoute.upstreamModel,
            effort: configuration.advisorRoute.reasoningEffort,
            verbosity: configuration.advisorRoute.textVerbosity
        )
    }

    func prepareClaudeModelRows() {
        for keyword in ["opus", "sonnet", "haiku"] where !routingRulesDraft.contains(where: { $0.keyword.lowercased() == keyword }) {
            routingRulesDraft.append(RoutingRuleDraft(keyword: keyword, upstreamModel: fallbackRouteDraft.upstreamModel, effort: fallbackRouteDraft.effort, verbosity: fallbackRouteDraft.verbosity, defaultClientEffort: fallbackRouteDraft.defaultClientEffort, maxAllowedEffort: fallbackRouteDraft.maxAllowedEffort))
        }
    }

    var hasFableOverrides: Bool {
        routingRulesDraft.contains { rule in ["fable", "claude-fable-5", "claude-fable-5-1"].contains { $0.contains(rule.keyword.lowercased()) } }
    }

    var hasCustomRoutingRules: Bool {
        routingRulesDraft.contains { !["opus", "sonnet", "haiku"].contains($0.keyword.lowercased()) } ||
        ["opus", "sonnet", "haiku"].contains { keyword in routingRulesDraft.filter { $0.keyword.lowercased() == keyword }.count > 1 }
    }

    private func makeDoctorNotes(configurationWarning: String?) -> [String] {
        var notes = [
            "Claude Code uses ANTHROPIC_BASE_URL and ANTHROPIC_AUTH_TOKEN from this app.",
            "Claudex forwards Anthropic Messages to api.openai.com/v1/responses.",
            "Ingress auth is enforced through x-api-key.",
            "Settings changes restart the daemon automatically when it is already running.",
        ]
        if let configurationWarning, !configurationWarning.isEmpty {
            notes.append(configurationWarning)
        }
        return notes
    }

    private func refreshLaunchAtLogin() {
        launchAtLoginEnabled = launchAtLoginController.isEnabled
        launchAtLoginText = launchAtLoginController.statusText
        launchAtLoginStatus = launchAtLoginController.status
    }

    private func canPersistDraftAuthPath() -> Bool {
        let authPathChanged = subscriptionAuthFilePathDraft != currentConfiguration.subscriptionAuthFilePath
        if authPathChanged && subscriptionAuthBookmarkDataDraft == nil {
            statusText = "Use Choose to authorize the auth file before saving this path"
            return false
        }
        return true
    }

    private func resolveAuthBlockingState(for action: String) {
        guard let authState else {
            statusText = "Checking auth state before \(action)"
            refresh()
            return
        }
        switch authState {
        case .ready:
            return
        case .authorizationRequired, .bookmarkResolutionFailed,
             .authFileMissing, .authFileUnreadable, .authFileInvalid,
             .missingAccessToken, .missingAccountID:
            if usesAPIKey {
                settingsTab = .upstream
                statusText = "Verify an OpenAI API key before \(action)"
            } else {
                statusText = "Fix upstream auth before \(action)"
                beginChatGPTSignIn()
            }
        case .unknownFailure:
            statusText = "Resolve upstream auth failure before \(action)"
            refresh()
        }
    }

    private func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func revealPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func humanizeOutcome(_ outcome: String?) -> String {
        switch outcome {
        case "initial":                return "Last request completed"
        case "advisor_or_tools":       return "Tool or advisor path active"
        case "continuation":           return "Continuation completed"
        case "responses_http_error":   return "Upstream HTTP error"
        case "subscription_error":     return "Subscription auth error"
        case "decode_or_bridge_error": return "Gateway request error"
        case "auth_rejected":          return "Local auth rejected"
        case nil:                      return "No recent request"
        default:                       return outcome ?? "No recent request"
        }
    }
}

#if DEBUG
private final class PreviewConfigurationStore: ConfigurationStoring {
    var value: RouterConfiguration
    init(_ value: RouterConfiguration) { self.value = value }
    func loadOrCreate() -> RouterConfiguration { value }
    func save(configuration: RouterConfiguration) -> RouterConfiguration { value = configuration; return value }
    func regenerateGatewayToken(from configuration: RouterConfiguration) -> RouterConfiguration { configuration }
}

extension AppModel {
    static func visualFixture(_ state: String, traffic: SIWCTrafficSnapshot? = nil, storeFactory: ((RouterConfiguration) -> any ConfigurationStoring)? = nil) -> AppModel {
        let route = ModelRoute(upstreamModel: state == "retired" ? "retired-model" : "gpt-6-luna", reasoningEffort: state == "unsupported" ? "ultra" : "low", textVerbosity: "low")
        let config = RouterConfiguration(host: "127.0.0.1", port: 4317, healthPath: "/health", messagesPath: "/v1/messages", countTokensPath: "/v1/messages/count_tokens", responsesURL: "https://api.openai.com/v1/responses", routingTable: ModelRoutingTable(rules: [], fallback: route, singleModelMode: false), advisorRoute: route, gatewayAuthToken: "fixture-only-not-a-credential", gatewayAuthHeader: "x-mb-token", subscriptionAuthFilePath: "/tmp/claudex-ui/fixture-auth-unused", configurationPath: "/tmp/claudex-ui/fixture-config-unused", configurationWarning: nil)
        let catalog = SIWCModelCatalog(directory: URL(fileURLWithPath: "/tmp/claudex-ui/catalog-fixture"), loader: { throw SIWCError.remote("Fixture catalog unavailable. Try refreshing.") })
        let usesFixtureAPIKey = state == "apiKeyVerified" || state == "dashboardAPI"
        let fixtureConfig = usesFixtureAPIKey ? config.selectingUpstream(.openAIAPIKey) : config
        let model = AppModel(configurationStore: storeFactory?(fixtureConfig) ?? PreviewConfigurationStore(fixtureConfig), modelCatalog: catalog, automaticallyLoadCatalog: false, offlinePreview: true)
        model.tracePath = "/tmp/claudex-ui/fixture-trace-unused"
        model.traffic = traffic
        if state == "dashboardAPI", traffic == nil {
            var sample = SIWCTrafficSnapshot()
            sample.startedAt = Date().addingTimeInterval(-300)
            sample.requests = 58; sample.errors = 4; sample.modelCalls = 66
            sample.inputTokens = 5_200_000; sample.outputTokens = 100_000
            sample.advisorTokens = 771_000; sample.usageReported = true
            sample.buckets = [7, 14, 19, 12, 6]
            sample.lastOutcome = "Last request completed"; sample.lastLatencyMilliseconds = 2400
            model.traffic = sample
        }
        model.authState = .ready; model.authText = "ChatGPT connected"; model.statusText = "Gateway paused"
        model.chatGPTAccounts = [SIWCAccountSummary(id: "demo-account", label: "Alex · Personal workspace", clientID: "fixture-client", active: true, authorized: true)]
        var json = """
        {"accountID":"demo-account","fetchedAt":\(Date().timeIntervalSinceReferenceDate),"models":[{"id":"gpt-6-luna","label":"GPT-6 Luna","accountID":"demo-account","details":{"default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"},{"effort":"high"}],"supports_parallel_tool_calls":true,"support_verbosity":true}},{"id":"gpt-6-sol","label":"GPT-6 Sol","accountID":"demo-account","details":{"default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"},{"effort":"high"},{"effort":"xhigh"}]}}]}
        """
        if state == "longMetadata" {
            let note = String(data: try! JSONEncoder().encode(String(repeating: "LONG_METADATA_WORD_", count: 600)), encoding: .utf8)!
            json = json.replacingOccurrences(of: "\"supports_parallel_tool_calls\":true", with: "\"fixture_note\":" + note + ",\"supports_parallel_tool_calls\":true")
        }
        let snapshot = try! JSONDecoder().decode(SIWCModelCatalogSnapshot.self, from: Data(json.utf8))
        model.modelCatalogSnapshot = snapshot; model.availableChatGPTModels = snapshot.models
        switch state {
        case "apiKeyEntry":
            model.upstreamPane = .openAIAPIKey
        case "apiKeyVerified", "dashboardAPI":
            let apiCatalogJSON = """
            {"accountID":"openai-api:fixture","fetchedAt":\(Date().timeIntervalSinceReferenceDate),"models":[{"id":"gpt-6-luna","label":"gpt-6-luna","accountID":"openai-api:fixture","details":{"supported_reasoning_levels":[{"effort":"none"},{"effort":"low"}]}}]}
            """
            model.apiKeyAccountID = "openai-api:fixture"
            model.installCatalog(try! JSONDecoder().decode(SIWCModelCatalogSnapshot.self, from: Data(apiCatalogJSON.utf8)))
            model.authText = "OpenAI API key configured"
            if state == "dashboardAPI" {
                model.daemonState = "running"; model.statusText = "Gateway running"; model.activeRequestCount = 1
            }
        case "signedOut": model.chatGPTAccounts = []; model.authState = .authorizationRequired; model.modelCatalogSnapshot = nil; model.availableChatGPTModels = []
        case "signingIn": model.chatGPTAccounts = []; model.authState = .authorizationRequired; model.modelCatalogSnapshot = nil; model.availableChatGPTModels = []; model.isSigningIn = true
        case "authError": model.chatGPTAccounts = []; model.authState = .authorizationRequired; model.modelCatalogSnapshot = nil; model.availableChatGPTModels = []; model.signInError = "Connection was interrupted. Connect ChatGPT to try again."
        case "loading": model.modelCatalogSnapshot = nil; model.availableChatGPTModels = []; model.isLoadingModelCatalog = true
        case "catalogError", "switched": model.modelCatalogSnapshot = nil; model.availableChatGPTModels = []; model.modelCatalogError = "Could not load models for this account. Refresh to try again."
        case "running": model.daemonState = "running"; model.statusText = "Gateway running"; model.activeRequestCount = 1
        case "idle": model.daemonState = "running"; model.statusText = "Gateway running"; model.activeRequestCount = 0
        case "gatewayError": model.statusText = "Failed to start gateway: port 4317 is already in use. Pause the other gateway or change the port in Gateway settings."
        default: break
        }
        return model
    }
}
#endif

// MARK: - Menu bar popover

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func showSettings(_ tab: SettingsTab) {
        model.settingsTab = tab
        openSettings()
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
            NSApplication.shared.windows.first {
                $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window"
            }?.makeKeyAndOrderFront(nil)
        }
    }

    private var trafficWindow: String {
        guard let start = model.traffic?.startedAt, Date().timeIntervalSince(start) < 300 else { return "Last 5 min" }
        return "Since " + start.formatted(date: .omitted, time: .shortened)
    }
    private func number(_ value: Int) -> String { value.formatted(.number.notation(.compactName)) }
    private var error: String? {
        let connectionError = model.usesAPIKey ? model.apiKeyError : model.signInError ?? model.tokenRefreshError
        if let value = connectionError ?? model.doctorSnapshot?.authError { return value }
        if model.statusText.hasPrefix("Failed") { return model.statusText }
        if !model.isUpstreamReady {
            return model.usesAPIKey ? "OpenAI API key needed" : model.isSigningIn ? "Connecting ChatGPT…" : "ChatGPT connection needed"
        }
        if !model.daemonIsRunning, let value = model.savedRoutingCatalogError { return value }
        return nil
    }
    private var requestTitle: String {
        guard model.daemonIsRunning else { return "Not accepting requests" }
        guard let count = model.activeRequestCount else { return "Active requests unavailable" }
        switch count {
        case 0: return "Idle"
        case 1: return "1 active request"
        default: return "\(count) active requests"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.demoMode { DemoBanner(model: model) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MBDot(state: error != nil ? .fault : (model.daemonIsRunning ? .live : .idle), size: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.daemonIsRunning ? "Gateway running" : "Gateway paused")
                        .font(.system(size: 15, weight: .semibold))
                    Text(model.billingSourceName).font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                }
            }
            requestCard
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(MBFont.caption).foregroundStyle(MBColor.faultInk).lineLimit(2).help(error)
            }
            if let traffic = model.traffic {
                trafficRow(traffic)
                Divider().overlay(MBColor.rule)
                usageRow(traffic)
            } else {
                Label("No traffic data yet", systemImage: "chart.bar.xaxis")
                    .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                    .padding(.vertical, 4)
            }
            actions
        }
        .font(MBFont.label).foregroundStyle(MBColor.ink).tint(MBColor.brand)
        .padding(13).frame(width: 320).background(MBColor.paper)
    }

    private var requestCard: some View {
        let isActive = model.daemonIsRunning && (model.activeRequestCount ?? 0) > 0
        let traffic = model.traffic
        let failed = traffic?.lastOutcome != nil && traffic?.lastOutcome == traffic?.lastError
        let latency = traffic?.lastLatencyMilliseconds.map {
            (Double($0) / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
        }
        return MBCard(padding: 11, cornerRadius: 8, background: MBColor.paperAlt) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(requestTitle).font(.system(size: 13, weight: .medium))
                    Text(traffic?.lastOutcome ?? "No recent result")
                        .font(MBFont.caption).foregroundStyle(failed ? MBColor.warnInk : MBColor.inkDim)
                }
                Spacer(minLength: 0)
                if isActive {
                    Image(systemName: "waveform").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PopoverTrafficBars.ink).accessibilityHidden(true)
                } else if let latency {
                    Text(latency).font(MBFont.caption).monospacedDigit().foregroundStyle(MBColor.inkDim)
                        .accessibilityLabel("Last request: \(latency)")
                }
            }
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: requestTitle)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: traffic?.lastOutcome)
        }
    }

    private func trafficRow(_ traffic: SIWCTrafficSnapshot) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(trafficWindow).font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                metric(number(traffic.requests), unit: "requests")
            }
            Spacer(minLength: 0)
            PopoverTrafficBars(buckets: traffic.buckets)
            Spacer(minLength: 0)
            metric(number(traffic.errors), unit: "failed", ink: traffic.errors > 0 ? MBColor.warnInk : MBColor.inkDim)
        }
    }

    private func usageRow(_ traffic: SIWCTrafficSnapshot) -> some View {
        let tokens = number(traffic.inputTokens + traffic.outputTokens) + (traffic.usageIncomplete ? "+" : "")
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                if traffic.usageReported {
                    metric(tokens, unit: "tokens")
                        .help("Provider-reported input + output tokens. Includes Advisor; + means some calls did not report usage. Not remaining plan quota.")
                    if traffic.advisorTokens > 0 {
                        Text("\(number(traffic.advisorTokens)) Advisor incl.")
                            .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                    }
                } else {
                    Text("Tokens not reported").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                }
            }
            Spacer(minLength: 8)
            metric(number(traffic.modelCalls), unit: "model calls")
        }
    }

    private func metric(_ value: String, unit: String, ink: Color = MBColor.ink) -> some View {
        let number = Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
        let label = Text(unit).font(MBFont.caption)
        return Text("\(number) \(label)").foregroundStyle(ink)
    }

    private var actions: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        return HStack(spacing: 0) {
            actionButton("Activity") { showSettings(.diagnostics) }
            actionDivider
            actionButton("Settings") { showSettings(.upstream) }
            actionDivider
            actionButton(model.daemonIsRunning ? "Pause" : "Start") { model.toggleDaemon() }
                .disabled(!model.canStartDaemon)
            actionDivider
            actionButton("Quit", action: model.quit).keyboardShortcut("q")
        }
        .buttonStyle(.borderless).controlSize(.small)
        .background(MBColor.paperDim, in: shape)
        .overlay { shape.strokeBorder(MBColor.rule, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel("Gateway actions")
    }

    private var actionDivider: some View {
        Rectangle().fill(MBColor.rule).frame(width: 1, height: 15).accessibilityHidden(true)
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(MBFont.caption).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 27)
                .contentShape(Rectangle())
        }
    }
}

private struct PopoverTrafficBars: View {
    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 112 / 255, green: 148 / 255, blue: 224 / 255, alpha: 1)
            : NSColor(srgbRed: 51 / 255, green: 120 / 255, blue: 173 / 255, alpha: 1)
    })

    let buckets: [Int]

    var body: some View {
        let peak = max(1, buckets.max() ?? 1)
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(buckets.indices, id: \.self) { index in
                let count = buckets[index]
                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                    .fill(Self.ink)
                    .frame(width: 9, height: 24 * CGFloat(count) / CGFloat(peak))
                    .help("\(count) requests in minute \(index + 1) of the window")
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 24, alignment: .bottom)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Rectangle().fill(MBColor.rule).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Requests per minute, oldest first: " + buckets.map(String.init).joined(separator: ", "))
    }
}

// MARK: - Footer button

private struct FooterButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    var isDisabled = false

    var body: some View {
        Button(action: action) {
            FooterButtonLabel(systemImage: systemImage, label: label)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }
}

private struct FooterButtonLabel: View {
    let systemImage: String
    let label: String

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
            Text(label)
                .font(.system(size: 12, weight: .medium))
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(MBColor.ink)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovered ? MBColor.paperAlt : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(hovered ? MBColor.rule : Color.clear, lineWidth: 0.5)
        )
        .onHover { hovered = $0 }
    }
}
