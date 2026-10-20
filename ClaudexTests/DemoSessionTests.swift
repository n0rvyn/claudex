import Foundation
import SwiftUI
import AppKit
import Testing
@testable import Claudex
import CCRouterCore

@MainActor
struct DemoSessionTests {
    @Test func signedOutDemoSampleAndExitPreserveOrdinaryState() async throws {
        let ordinary = AppModel.visualFixture("signedOut")
        let originalConfig = ordinary.currentConfiguration
        if ProcessInfo.processInfo.environment["CLAUDEX_RENDER_FIXTURES"] == "1" { try render(ordinary, name: "signed-out") }
        let session = AppSession(model: ordinary)
        #expect(ordinary.chatGPTAccounts.isEmpty)
        #expect(!ordinary.isUpstreamReady)
        #expect(ordinary.switchSession != nil)
        session.enterDemo()
        try await waitUntil { session.model.demoMode }
        let demo = session.model
        #expect(demo.currentConfiguration.configurationPath != originalConfig.configurationPath)
        #expect(demo.currentConfiguration.gatewayAuthToken != originalConfig.gatewayAuthToken)
        #expect(demo.isUpstreamReady)
        #expect(demo.availableChatGPTModels.count == 2)
        #expect(demo.currentConfiguration.port == 4318)
        demo.startDaemon()
        try await waitUntil { demo.daemonIsRunning }
        demo.runDemoSample()
        try await waitUntil { !demo.demoSampleRunning }
        #expect(demo.demoSampleResult.contains("simulated response"))
        #expect(demo.traffic?.successes == 1)
        if ProcessInfo.processInfo.environment["CLAUDEX_RENDER_FIXTURES"] == "1" { try render(demo, name: "demo-sample") }
        demo.settingsTab = .diagnostics
        if ProcessInfo.processInfo.environment["CLAUDEX_RENDER_FIXTURES"] == "1" { try render(demo, name: "demo-activity") }
        demo.fallbackRouteDraft.upstreamModel = "demo-large"
        await demo.saveRoutingAndApply()
        #expect(demo.routingSaveError == nil)
        demo.runDemoSample()
        try await waitUntil { !demo.demoSampleRunning }
        #expect(demo.demoSampleResult.contains("demo-large"))
        // Real account actions cannot operate on demo state.
        demo.beginChatGPTSignIn()
        demo.signOutChatGPT("ordinary-account")
        #expect(!demo.isSigningIn)
        #expect(demo.chatGPTAccounts.first?.id == DemoGateway.accountID)
        session.leaveDemo()
        try await waitUntil { !session.model.demoMode }
        #expect(session.model === ordinary)
        #expect(ordinary.chatGPTAccounts.isEmpty)
        #expect(!ordinary.isUpstreamReady)
        #expect(ordinary.currentConfiguration.gatewayAuthToken == originalConfig.gatewayAuthToken)
        #expect(ordinary.currentConfiguration.routingTable == originalConfig.routingTable)
        #expect(!FileManager.default.fileExists(atPath: demo.currentConfiguration.configurationPath))
    }
    private func render(_ model: AppModel, name: String) throws {
        let directory = URL(fileURLWithPath: "/tmp/claudex-demo-review")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let hosting = NSHostingView(rootView: DoctorSettingsView(model: model).environmentObject(DockIconPreference.shared).frame(width: 820, height: 760))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 820, height: 760), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent(name + ".png"))
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
        #expect(condition())
    }
}
