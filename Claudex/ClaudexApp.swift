import SwiftUI
import CCRouterCore

@main
struct ClaudexApp: App {
    @NSApplicationDelegateAdaptor(ClaudexAppDelegate.self) private var appDelegate
    @StateObject private var dockIconPreference = DockIconPreference.shared
    @StateObject private var session: AppSession
    private var model: AppModel { session.model }
    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil {
            _session = StateObject(wrappedValue: AppSession(model: AppModel.visualFixture("connected"))); return
        }
        if let state = ProcessInfo.processInfo.environment["CLAUDEX_UI_FIXTURE"] {
            _session = StateObject(wrappedValue: AppSession(model: AppModel.visualFixture(state))); return
        }
        #endif
        _session = StateObject(wrappedValue: AppSession())
    }
    @AppStorage("claudex.appearance") private var appearanceRaw: Int = 0

    private var preferredColorScheme: ColorScheme? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CLAUDEX_UI_FIXTURE"] != nil {
            return ProcessInfo.processInfo.environment["CLAUDEX_UI_APPEARANCE"] == "light" ? .light : .dark
        }
        #endif
        switch appearanceRaw {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var body: some Scene {
        let _ = { appDelegate.model = model }()
        MenuBarExtra("Claudex", systemImage: "terminal.fill") {
            ContentView(model: model)
                .id(ObjectIdentifier(model))
                .preferredColorScheme(preferredColorScheme)
        }
        .menuBarExtraStyle(.window)

        Settings {
            DoctorSettingsView(model: model)
                .id(ObjectIdentifier(model))
                .environmentObject(dockIconPreference)
                .frame(minWidth: 680, idealWidth: 820, maxWidth: .infinity, minHeight: 520, idealHeight: 660, maxHeight: .infinity)
                .preferredColorScheme(preferredColorScheme)
        }
        .windowResizability(.contentMinSize)
    }
}
