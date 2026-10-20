import Foundation
import Combine
import SwiftUI
import CCRouterCore

@MainActor
final class DemoConfigurationStore: ConfigurationStoring {
    private var value: RouterConfiguration
    init(_ value: RouterConfiguration) { self.value = value }
    func loadOrCreate() -> RouterConfiguration { value }
    func save(configuration: RouterConfiguration) -> RouterConfiguration { value = configuration; return value }
    func regenerateGatewayToken(from configuration: RouterConfiguration) -> RouterConfiguration { configuration }
}

/// Swap complete models so demo mappings, tokens and traffic cannot overwrite real settings.
@MainActor
final class AppSession: ObservableObject {
    @Published private(set) var model: AppModel
    private let ordinaryModel: AppModel
    private var directory: URL?
    private var switching = false
    init(model initialModel: AppModel? = nil) {
        let model = initialModel ?? AppModel()
        self.model = model; ordinaryModel = model
        model.switchSession = { [weak self] in self?.enterDemo() }
    }
    func enterDemo() {
        guard !switching, !model.demoMode else { return }
        switching = true
        Task {
            await ordinaryModel.suspendSession()
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Claudex-Demo-" + UUID().uuidString)
            self.directory = directory
            let config = DemoGateway.configuration(directory: directory)
            let demo = AppModel(configurationStore: DemoConfigurationStore(config), subscriptionRefresherFactory: { _, _ in DemoGatewaySession() }, modelCatalog: SIWCModelCatalog(directory: directory.appendingPathComponent("Catalog"), loader: { DemoGateway.catalog().models }), automaticallyLoadCatalog: false, demoMode: true)
            demo.installDemoCatalog()
            demo.switchSession = { [weak self] in self?.leaveDemo() }
            model = demo; switching = false
        }
    }
    func leaveDemo() {
        guard !switching, model.demoMode else { return }
        switching = true
        Task {
            await model.suspendSession()
            if let directory { try? FileManager.default.removeItem(at: directory) }
            directory = nil
            model = ordinaryModel; ordinaryModel.resumeSession(); switching = false
        }
    }
}

struct DemoBanner: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Demo · simulated responses").font(.headline)
            Text("No live AI inference. Sample models and usage are simulated; gateway requests and timing are real.").font(.caption)
            HStack {
                Button(model.demoSampleRunning ? "Running sample…" : "Run sample request") { model.runDemoSample() }
                    .disabled(!model.daemonIsRunning || model.demoSampleRunning)
                Button("Exit Demo") { model.switchSession?() }.disabled(model.demoSampleRunning)
            }
            if !model.daemonIsRunning { Text("Select Start to enable the local demo gateway.").font(.caption) }
            if !model.demoSampleResult.isEmpty { Text(model.demoSampleResult).font(.caption).textSelection(.enabled) }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(MBColor.brandSoft)
    }
}
