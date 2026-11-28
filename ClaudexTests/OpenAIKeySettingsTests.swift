import AppKit
import CCRouterCore
import SwiftUI
import Testing
@testable import Claudex

@MainActor
struct OpenAIKeySettingsTests {
    @Test func openingKeySetupDoesNotSwitchBilling() async {
        let model = AppModel.visualFixture("connected")
        let before = model.currentConfiguration
        await model.selectUpstreamPane(.openAIAPIKey)
        #expect(model.upstreamPane == .openAIAPIKey)
        #expect(!model.isShowingActiveUpstream)
        #expect(model.currentConfiguration == before)
        #expect(model.billingSourceName == "ChatGPT subscription")
        #expect(model.modelCatalogUsable)
        await model.selectUpstreamPane(.chatGPTSubscription)
        #expect(model.isShowingActiveUpstream)
        #expect(model.currentConfiguration == before)
    }

    @Test func verifiedKeyAndSubscriptionSwitchPreserveRoutesAndLeaveGatewayPaused() async {
        let model = AppModel.visualFixture("apiKeyVerified")
        let initial = model.currentConfiguration
        #expect(model.apiKeyConnectionStatus == "Verified · In use")
        #expect(model.billingSourceName == "OpenAI API key")
        #expect(!model.canStartDaemon)
        model.fallbackRouteDraft = .init(upstreamModel: "gpt-6-luna", effort: "none", verbosity: "")
        model.advisorRouteDraft = .init(upstreamModel: "gpt-6-luna", effort: "low", verbosity: "")
        await model.saveRoutingAndApply()
        #expect(model.canStartDaemon)
        let configured = model.currentConfiguration

        await model.selectUpstreamPane(.chatGPTSubscription)
        #expect(model.billingSourceName == "ChatGPT subscription")
        #expect(model.currentConfiguration.routingTable == initial.inactiveRouting?.table)
        #expect(model.currentConfiguration.advisorRoute == initial.inactiveRouting?.advisor)
        #expect(!model.daemonIsRunning)
        await model.selectUpstreamPane(.openAIAPIKey)
        #expect(model.billingSourceName == "OpenAI API key")
        #expect(model.currentConfiguration.routingTable == configured.routingTable)
        #expect(model.currentConfiguration.advisorRoute == configured.advisorRoute)
        #expect(!model.daemonIsRunning)
    }

    @Test func quittingBeforeAutosaveKeepsAPIRoutesOnReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let environment = ["CC_ROUTER_CONFIG_PATH": directory.appendingPathComponent("config.json").path]
        let store = RouterConfigurationStore(environment: environment)
        let original = store.loadOrCreate()
        _ = try store.saveChecked(configuration: original.selectingUpstream(.openAIAPIKey))
        let model = AppModel.visualFixture("apiKeyVerified") { _ in store }
        model.enableMappingAutosave()
        model.fallbackRouteDraft = .init(upstreamModel: "gpt-6-luna", effort: "none", verbosity: "")
        model.advisorRouteDraft = .init(upstreamModel: "gpt-6-luna", effort: "low", verbosity: "")
        #expect(model.mappingSaveStatus == "Saving…")

        await model.stopForTermination()

        let reopened = AppModel(configurationStore: RouterConfigurationStore(environment: environment),
                                automaticallyLoadCatalog: false, offlinePreview: true)
        #expect(reopened.usesAPIKey)
        #expect(reopened.fallbackRouteDraft == model.fallbackRouteDraft)
        #expect(reopened.advisorRouteDraft == model.advisorRouteDraft)
        #expect(reopened.currentConfiguration.inactiveRouting?.table == original.routingTable)
        #expect(reopened.currentConfiguration.inactiveRouting?.advisor == original.advisorRoute)
    }

    @Test func renderNativeConnectionStatesForReview() throws {
        guard let path = ProcessInfo.processInfo.environment["CLAUDEX_API_KEY_RENDER_DIR"] else { return }
        let directory = URL(fileURLWithPath: path)
        for state in ["connected", "apiKeyEntry", "apiKeyVerified"] {
            let model = AppModel.visualFixture(state)
            let view = DoctorSettingsView(model: model)
                .environmentObject(DockIconPreference.shared)
                .environment(\.colorScheme, .light)
                .frame(width: 820, height: 840)
            let hosting = NSHostingView(rootView: view)
            hosting.frame.size = NSSize(width: 820, height: 840)
            hosting.appearance = NSAppearance(named: .aqua)
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent(state + ".png"))
        }
    }
}
