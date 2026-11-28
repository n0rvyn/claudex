import Foundation

public actor GatewayDaemon {
    private let configuration: RouterConfiguration
    private let traceLogger: TraceLogger
    private let bridge: SIWCBridge
    private var server: LocalHTTPServer?
    private var startedAt: Date?

    public init(configuration: RouterConfiguration = RouterConfiguration(), auth: any SubscriptionSessionProviding = SIWCAuth.shared, demo: Bool = false,
                apiKeySession: OpenAIAPIKeySession = OpenAIAPIKeySession()) {
        self.configuration = configuration
        self.traceLogger = demo ? TraceLogger(fileURL: URL(fileURLWithPath: configuration.configurationPath).deletingLastPathComponent().appendingPathComponent("demo-trace.jsonl")) : .shared
        let replay = SIWCReplayStore(directory: URL(fileURLWithPath: configuration.configurationPath).deletingLastPathComponent().appendingPathComponent("Replay"))
        if demo {
            self.bridge = SIWCBridge(configuration: configuration, auth: DemoGatewaySession(), client: DemoResponsesClient(), replayStore: replay, simulation: true, catalogProvider: { _ in DemoGateway.catalog() })
        } else if configuration.upstreamMode == .openAIAPIKey {
            self.bridge = SIWCBridge(configuration: configuration, auth: apiKeySession,
                                     client: ResponsesClient(redactUpstreamErrors: true), replayStore: replay,
                                     apiKeySession: apiKeySession)
        } else {
            self.bridge = SIWCBridge(configuration: configuration, auth: auth, replayStore: replay)
        }
    }

    public func start() throws {
        guard configuration.configurationWarning?.contains("configuration_load_failed:") != true else {
            throw SIWCError.unsupported("configuration_load_failed: Existing configuration is invalid; gateway start is disabled")
        }
        guard server == nil else { return }

        let bridge = self.bridge
        let traceLogger = self.traceLogger
        let server = LocalHTTPServer(configuration: configuration) { [configuration] request in
            await ClassifierDiagnostics.$logger.withValue(traceLogger) {
                await GatewayDaemon.route(request: request, configuration: configuration, bridge: bridge)
            }
        }
        try server.start()
        self.server = server
        self.startedAt = Date()
    }

    public func stop() {
        server?.stop()
        server = nil
        startedAt = nil
    }

    public func snapshot() async -> DoctorSnapshot {
        let auth = await bridge.doctorStatus()
        let tracePath = await traceLogger.path
        let traceSnapshot = await traceLogger.diagnosticSnapshot(tailLimit: 8, diagnosticLimit: 64)
        let recentTraceLines = traceSnapshot.lines
        let traceDiagnostics = traceSnapshot.diagnostics
        var snapshot = DoctorSnapshot(
            host: configuration.host,
            port: configuration.port,
            daemonState: server == nil ? "stopped" : "running",
            startedAt: startedAt,
            anthropicMessagesPath: configuration.messagesPath,
            countTokensPath: configuration.countTokensPath,
            messagesImplemented: true,
            countTokensImplemented: true,
            countTokensStrategy: "cl100k-bpe",
            responsesURL: configuration.responsesURL,
            executorModel: configuration.executorModel,
            advisorModel: configuration.advisorModel,
            gatewayAuthHeader: configuration.gatewayAuthHeader,
            gatewayAuthTokenSuffix: configuration.gatewayAuthTokenSuffix,
            configurationPath: configuration.configurationPath,
            configurationWarning: configuration.configurationWarning,
            subscriptionAuthFilePath: configuration.subscriptionAuthFilePath,
            authState: auth.authState,
            chatGPTAuthenticated: auth.chatGPTAuthenticated,
            accountIDSuffix: auth.accountIDSuffix,
            authError: auth.authError,
            lastRefresh: auth.lastRefresh,
            hasRefreshToken: auth.hasRefreshToken,
            accessTokenPreview: auth.accessTokenPreview,
            tracePath: tracePath,
            recentTraceLines: recentTraceLines,
            traceDiagnostics: traceDiagnostics,
            pendingToolTurnsCount: await bridge.pendingToolTurnsCount()
        )
        snapshot.traffic = await bridge.trafficSnapshot()
        snapshot.upstreamMode = configuration.upstreamMode
        return snapshot
    }

    public func applyRoutingUpdate(table: ModelRoutingTable, advisorRoute: ModelRoute) async {
        await bridge.updateRouting(table: table, advisorRoute: advisorRoute)
    }

    private static func route(
        request: HTTPRequest,
        configuration: RouterConfiguration,
        bridge: SIWCBridge
    ) async -> HTTPResponse {
        await ClassifierDiagnostics.observe(request) {
            await routeWithoutDiagnostics(request: request, configuration: configuration, bridge: bridge)
        }
    }

    private static func routeWithoutDiagnostics(request: HTTPRequest, configuration: RouterConfiguration, bridge: SIWCBridge) async -> HTTPResponse {
        switch (request.method, request.path) {
        case ("HEAD", "/"):
            return HTTPResponse(statusCode: 200, reasonPhrase: "OK")

        case ("GET", configuration.healthPath):
            return try! HTTPResponse.json(value: ["status": "running", "service": "Claudex"])

        case ("POST", configuration.countTokensPath):
            if let response = await rejectIfUnauthorized(request: request, configuration: configuration) {
                return response
            }
            return await bridge.handleCountTokens(request)

        case ("POST", configuration.messagesPath):
            if let response = await rejectIfUnauthorized(request: request, configuration: configuration) {
                await bridge.recordLocalAuthRejection()
                return response
            }
            return await bridge.handleMessages(request)

        default:
            fputs("Unhandled route \(request.method) \(request.path)\n", stderr)
            let error = ErrorEnvelope(error: "route not found")
            return try! HTTPResponse.json(
                statusCode: 404,
                reasonPhrase: "Not Found",
                value: error
            )
        }
    }

    private static func rejectIfUnauthorized(
        request: HTTPRequest,
        configuration: RouterConfiguration
    ) async -> HTTPResponse? {
        let provided = LocalGatewayAuthorization.providedToken(from: request.headers)
        guard provided != configuration.gatewayAuthToken else { return nil }

        await ClassifierDiagnostics.logger.log(
            JSONObject.from([
                "stage": .string("local_auth_reject"),
                "path": .string(request.path),
                "provided_header": .string(LocalGatewayAuthorization.expectedHeader),
                "authenticated": .bool(false),
                
            ])
        )
        return LocalGatewayAuthorization.unauthorizedResponse(
            providedSuffix: "<redacted>",
            expectedSuffix: "<redacted>"
        )
    }
}

private struct ErrorEnvelope: Codable, Sendable {
    let error: String
}
