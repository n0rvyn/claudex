import AppKit
import CCRouterCore
import ServiceManagement
import SwiftUI

// MARK: - Settings window (native tabs)

struct DoctorSettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            if model.demoMode { DemoBanner(model: model) }
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Claudex", systemImage: "terminal.fill").font(MBFont.title).padding(.bottom, 20)
                    navigation("Account & model", icon: "person.crop.circle", tab: .upstream)
                    navigation("Claude Code", icon: "terminal", tab: .claudeCode)
                    navigation("Gateway", icon: "network", tab: .gateway)
                    navigation("Activity", icon: "waveform.path", tab: .diagnostics)
                    navigation("General", icon: "gearshape", tab: .general)
                    Spacer()
                }
                .padding(14).frame(width: 178).frame(maxHeight: .infinity).background(MBColor.paperDim)
                Divider()
                Group {
                    switch model.settingsTab {
                    case .general: GeneralSettingsTab(model: model)
                    case .gateway: GatewaySettingsTab(model: model)
                    case .claudeCode: ClaudeCodeSettingsTab(model: model)
                    case .upstream: UpstreamSettingsTab(model: model)
                    case .diagnostics: DiagnosticsSettingsTab(model: model)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            SettingsFooter(model: model)
        }.font(MBFont.label).tint(MBColor.brand).accentColor(MBColor.brand).background(MBColor.paper).tint(MBColor.brand)
        .background(SettingsWindowSizing())
        .disclosureGroupStyle(WholeRowDisclosureStyle())
        .onAppear {
            #if DEBUG
            switch ProcessInfo.processInfo.environment["CLAUDEX_UI_PANE"] {
            case "general": model.settingsTab = .general
            case "gateway": model.settingsTab = .gateway
            case "claudeCode": model.settingsTab = .claudeCode
            case "diagnostics": model.settingsTab = .diagnostics
            default: break
            }
            #endif
        }
    }
    private func navigation(_ title: String, icon: String, tab: SettingsTab) -> some View {
        Button { model.settingsTab = tab } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9).padding(.vertical, 8)
                .foregroundStyle(model.settingsTab == tab ? MBColor.ink : MBColor.inkDim)
                .background(model.settingsTab == tab ? MBColor.brandSoft : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

// MARK: - Settings footer

private struct SettingsFooter: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            MBDot(state: model.headerDotState, size: 6)
            Text(statusLine)
                .font(.system(size: 12))
                .foregroundStyle(MBColor.inkDim)
                .lineLimit(1)
                .truncationMode(.tail)
            Text("Billing · \(model.billingSourceName)")
                .font(MBFont.captionB)
                .foregroundStyle(MBColor.inkMid)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            Text(model.appVersion)
                .font(MBFont.monoSmall)
                .foregroundStyle(MBColor.inkFaint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(MBColor.paperDim)
        .overlay(
            Rectangle()
                .fill(MBColor.ruleSoft)
                .frame(height: 0.5),
            alignment: .top
        )
    }

    private var statusLine: String {
        if model.requiresAuthAttention { return model.authActionTitle }
        return model.daemonIsRunning ? "Gateway running" : "Gateway paused"
    }
}

enum SettingsTab: Hashable {
    case general, gateway, claudeCode, upstream, diagnostics
}

// MARK: - Shared tab chrome

private struct SettingsShell<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(MBColor.paper)
    }
}

// MARK: - General tab

private struct GeneralSettingsTab: View {
    @ObservedObject var model: AppModel
    @EnvironmentObject private var dockIconPreference: DockIconPreference
    @AppStorage("claudex.appearance") private var appearanceRaw: Int = 0

    var body: some View {
        SettingsShell {
            Text("General").font(MBFont.title).padding(.bottom, 20)
            MBSection(title: "Appearance") {
                MBField(
                    label: "Theme",
                    help: "Use system appearance or choose a theme."
                ) {
                    MBSeg(
                        value: $appearanceRaw,
                        options: [(0, "Auto"), (1, "Light"), (2, "Dark")]
                    )
                }
                MBField(
                    label: "Show Dock icon",
                    help: "Keep Claudex in the Dock. The menu bar stays available when hidden."
                ) {
                    Toggle("Show Dock icon", isOn: $dockIconPreference.showDockIcon)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("showDockIcon")
                }
            }

            .disabled(model.demoMode)

            MBSection(title: "Startup") {
                MBField(
                    label: "Launch at login",
                    help: "Open Claudex when you sign in."
                ) {
                    Toggle("", isOn: Binding(
                        get: { model.launchAtLoginEnabled },
                        set: { _ in model.toggleLaunchAtLogin() }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                launchAtLoginStatusView
            }

            .disabled(model.demoMode)

            MBSection(title: "Storage") {
                MBField(
                    label: "Config file",
                    help: "Edited by the app as you change settings.",
                    stacked: true,
                    chipText: "Plaintext",
                    chipTone: .warn
                ) {
                    HStack(spacing: 6) {
                        MBReadOnlyField(value: model.configurationPath, truncateMiddle: true)
                        Button(action: { model.openConfigurationLocation() }) {
                            Label("Reveal", systemImage: "folder")
                        }
                        Button(action: { copyConfigPath() }) {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                }

                MBField(
                    label: "App data folder",
                    help: "Trace logs and auxiliary state.",
                    stacked: true
                ) {
                    Button(action: { model.openApplicationSupportDirectory() }) {
                        Label("Reveal in Finder", systemImage: "folder.badge.gearshape")
                    }
                }
            }

            AboutSection(model: model)
        }
    }

    @ViewBuilder
    private var launchAtLoginStatusView: some View {
        switch model.launchAtLoginStatus {
        case .notFound:
            MBBanner(
                tone: .warn,
                title: "Launch at login needs the packaged app bundle.",
                message: "Install Claudex in Applications to enable launch at login."
            ) {
                Button(action: { revealApplicationsFolder() }) {
                    Label("Open /Applications", systemImage: "app.gift")
                }
            }
            .padding(.top, 4)

        case .requiresApproval:
            MBBanner(
                tone: .warn,
                title: "Login Items needs your approval.",
                message: "macOS hasn't authorized Claudex to start at login yet."
            ) {
                Button(action: { openLoginItemsSettings() }) {
                    Label("Open Login Items", systemImage: "gear")
                }
            }
            .padding(.top, 4)

        case .enabled:
            HStack(spacing: 6) {
                MBDot(state: .live, size: 8)
                Text("Will start automatically at login.")
                    .font(.system(size: 12))
                    .foregroundStyle(MBColor.inkMid)
            }
            .padding(.top, 6)

        case .notRegistered:
            EmptyView()

        @unknown default:
            EmptyView()
        }
    }

    private func copyConfigPath() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(model.configurationPath, forType: .string)
    }

    private func revealApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    private func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct AppInfoCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            MBBridgeBadge(size: 40, cornerRadius: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text("Claudex")
                    .font(MBFont.labelB)
                    .foregroundStyle(MBColor.ink)
                Text("Local Anthropic ↔ Codex bridge · \(model.appVersion)")
                    .font(.system(size: 12))
                    .foregroundStyle(MBColor.inkDim)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(MBColor.paperDim)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(MBColor.ruleSoft, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - About section

private struct AboutSection: View {
    @ObservedObject var model: AppModel

    private let privacyURL   = URL(string: "https://norvyn.com/claudex-privacy")
    private let termsURL     = URL(string: "https://prickly-pentagon-3b6.notion.site/Terms-of-Use-34dd945c7a9b81acb4b7e1cae6deb37d")
    private let supportURL   = URL(string: "https://norvyn.com/claudex-support")
    private let marketingURL = URL(string: "https://norvyn.com/claudex")

    var body: some View {
        MBSection(title: "About") {
            MBField(label: "Version") {
                HStack(spacing: 6) {
                    Text(model.appVersion)
                        .font(MBFont.mono)
                        .foregroundStyle(MBColor.inkMid)
                        .textSelection(.enabled)
                    Button(action: { copyVersion() }) {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
            }
            MBField(label: "Public pages", help: "Linked from the App Store Connect submission.") {
                HStack(spacing: 12) {
                    linkButton(title: "Privacy Policy", url: privacyURL)
                    linkButton(title: "Terms of Use",   url: termsURL)
                    linkButton(title: "Support",        url: supportURL)
                    linkButton(title: "Marketing",      url: marketingURL)
                }
            }
            MBField(label: "Quit") {
                Button(role: .destructive, action: { NSApplication.shared.terminate(nil) }) {
                    Label("Quit Claudex", systemImage: "power")
                }
            }
        }
    }

    @ViewBuilder
    private func linkButton(title: String, url: URL?) -> some View {
        if let url {
            Button(action: { NSWorkspace.shared.open(url) }) {
                Label(title, systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.link)
        } else {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(MBColor.inkFaint)
                .help("URL not configured")
        }
    }

    private func copyVersion() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(model.appVersion, forType: .string)
    }
}

// MARK: - Gateway tab

private struct GatewaySettingsTab: View {
    @ObservedObject var model: AppModel
    @State private var revealToken = false

    var body: some View {
        SettingsShell {
            Text("Gateway").font(MBFont.title).padding(.bottom, 20)
            HStack {
                Label(model.daemonIsRunning ? "Gateway running" : "Gateway paused", systemImage: model.daemonIsRunning ? "circle.fill" : "pause.circle")
                    .foregroundStyle(MBColor.inkDim)
                Spacer()
                Button(model.daemonIsRunning ? "Pause" : "Start") { model.toggleDaemon() }
                    .buttonStyle(.borderedProminent).disabled(!model.daemonIsRunning && !model.canStartDaemon)
            }.padding(.bottom, 20)
            MBSection(title: "Local listener") {
                MBField(
                    label: "Listener host",
                    help: "Where the local gateway binds. 127.0.0.1 keeps it loopback-only."
                ) {
                    TextField("127.0.0.1", text: $model.gatewayHostDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(MBFont.mono)
                        .frame(maxWidth: 220)
                }
                MBField(
                    label: "Listener port",
                    help: "Choose any free local port."
                ) {
                    TextField("4317", text: $model.gatewayPortDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(MBFont.mono)
                        .frame(maxWidth: 120)
                }
                MBField(label: "Current endpoint") {
                    HStack(spacing: 6) {
                        MBReadOnlyField(value: model.endpoint)
                        Button(action: { model.copyEndpoint() }) {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                }
            }

            MBSection(title: "Ingress token") {
                MBField(
                    label: "x-api-key",
                    help: "Used to gate requests reaching the local gateway. Regenerate to invalidate old copies.",
                    stacked: true
                ) {
                    HStack(spacing: 6) {
                        MBReadOnlyField(value: revealToken
                            ? model.currentConfiguration.gatewayAuthToken
                            : mask(model.currentConfiguration.gatewayAuthToken))
                        Button(action: { revealToken.toggle() }) {
                            Image(systemName: revealToken ? "eye.slash" : "eye")
                        }
                        Button(action: { model.copyGatewayToken() }) {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        Button(action: { model.regenerateGatewayToken() }) {
                            Label("Regenerate", systemImage: "arrow.clockwise")
                        }.disabled(model.demoMode)
                    }
                }
                MBField(label: "State") {
                    Text(model.gatewayTokenText)
                        .font(.system(size: 12))
                        .foregroundStyle(MBColor.inkMid)
                        .textSelection(.enabled)
                }
            }

            HStack {
                Spacer(minLength: 0)
                Button(action: { model.saveGatewaySettings() }) {
                    Label("Save gateway", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
    }

    private func mask(_ value: String) -> String {
        "••••••••••••••••"
    }
}

// MARK: - Claude Code tab

private struct ClaudeCodeSettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsShell {
            Text("Connect Claude Code").font(MBFont.title).padding(.bottom, 6)
            Text(model.demoMode ? "Use Run sample request above, or optionally connect Claude Code to the demo gateway. Responses are simulated." : "Copy the exports into your terminal, then launch Claude Code.").foregroundStyle(MBColor.inkDim).padding(.bottom, 20)
            MBSection(title: "Connection exports") {
                MBField(
                    label: "CLI snippet",
                    help: "Paste these exports into the shell that starts Claude Code.",
                    stacked: true
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        envSnippetBlock
                        HStack(spacing: 6) {
                            Button(action: { model.copyEnvSnippet() }) {
                                Label("Copy exports", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.borderedProminent)
                            Button(action: { model.copyEndpoint() }) {
                                Label("Copy base URL", systemImage: "link")
                            }
                            Button(action: { model.copyGatewayToken() }) {
                                Label("Copy token", systemImage: "key")
                            }
                        }
                    }
                }
            }

            if let window = model.claudeCompactionWindow {
                Text("Claude Code compaction window: \(window.formatted()) tokens, using the smallest verified window across saved executor routes. Restart Claude Code after changing routes or models to apply the copied exports.")
                    .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
            } else {
                Text("No verified context window is available for every saved route. Refresh models before generating a compaction limit.")
                    .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
            }

            DisclosureGroup("Optional connection check") {
                MBField(
                    label: "Optional manual check",
                    help: model.demoMode ? "Demo returns a fixed simulated response; no plan usage or live AI inference. Full coding workflows are not simulated." : "Running this command consumes plan usage. Full Claude Code sessions have not yet been validated.",
                    stacked: true
                ) {
                    MBReadOnlyField(value: model.connectionCheckCommand)
                }
            }
        }
    }

    private var envSnippetBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("$").foregroundStyle(MBColor.live)
                Text("export ").foregroundStyle(MBColor.termDim)
                + Text("ANTHROPIC_BASE_URL").foregroundStyle(MBColor.termInk)
                + Text("=").foregroundStyle(MBColor.termDim)
                + Text(model.endpoint).foregroundStyle(MBColor.termInk)
            }
            HStack(spacing: 8) {
                Text("$").foregroundStyle(MBColor.live)
                Text("export ").foregroundStyle(MBColor.termDim)
                + Text("ANTHROPIC_AUTH_TOKEN").foregroundStyle(MBColor.termInk)
                + Text("=").foregroundStyle(MBColor.termDim)
                + Text("<gateway-token>").foregroundStyle(MBColor.termInk)
            }
            if let window = model.claudeCompactionWindow {
                Text("export CLAUDE_CODE_AUTO_COMPACT_WINDOW=\(window)")
                    .foregroundStyle(MBColor.termInk)
            }
        }
        .font(MBFont.mono)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MBColor.term)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Upstream tab

private struct UpstreamSettingsTab: View {
    @ObservedObject var model: AppModel
    private var draftError: String? {
        guard model.isShowingActiveUpstream else { return nil }
        let route = model.fallbackRouteDraft.route
        if model.usesAPIKey && (route.upstreamModel.isEmpty || model.advisorRouteDraft.upstreamModel.isEmpty) { return nil }
        if !model.useAdvancedRouting, model.modelCatalogUsable {
            guard let selected = model.availableChatGPTModels.first(where: { $0.id == route.upstreamModel }) else {
                return "Saved model \(route.upstreamModel) is unavailable. Choose an account model; saved settings stay intact until you apply changes."
            }
            if !model.allowClaudeAdjustment && !selected.scalarReasoningEfforts.contains(route.reasoningEffort) {
                return "Saved effort \(route.reasoningEffort.isEmpty ? "(none)" : route.reasoningEffort) is unavailable. Choose a supported reasoning effort."
            }
        }
        return model.routingCatalogError((model.useAdvancedRouting ? model.routingRulesDraft.map { ModelRoute(upstreamModel: $0.upstreamModel, reasoningEffort: $0.effort, textVerbosity: $0.verbosity, defaultClientEffort: $0.defaultClientEffort.isEmpty ? nil : $0.defaultClientEffort, maxAllowedEffort: $0.maxAllowedEffort.isEmpty ? nil : $0.maxAllowedEffort) } + [model.fableRouteDraft.route] : []) + [route]) ?? model.routingCatalogError([model.advisorRouteDraft.route], followClientEffort: false)
    }
    var body: some View {
        ScrollViewReader { proxy in
        SettingsShell {
            Text("Account & model").font(MBFont.title).padding(.bottom, 6)
            Text(model.demoMode ? "Explore sample mappings, start the gateway, and run a simulated request." : "Connect OpenAI, map Claude models, then start the gateway.")
                .foregroundStyle(MBColor.inkDim).padding(.bottom, 22)
            MBSection(title: model.demoMode ? "1. Connect ChatGPT" : "1. Connect OpenAI") {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.demoMode {
                        Picker("Connection method", selection: Binding(
                            get: { model.upstreamPane },
                            set: { mode in Task { await model.selectUpstreamPane(mode) } }
                        )) {
                            Text("ChatGPT subscription").tag(UpstreamMode.chatGPTSubscription)
                            Text("OpenAI API key").tag(UpstreamMode.openAIAPIKey)
                        }.pickerStyle(.segmented).labelsHidden()
                            .disabled(model.isChangingUpstream || model.isSigningIn)
                    }
                    if !model.demoMode && model.upstreamPane == .openAIAPIKey {
                        OpenAIKeySettings(model: model)
                    } else {
                        ForEach(model.demoMode ? [] : model.chatGPTAccounts) { account in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "person.crop.circle").foregroundStyle(MBColor.inkDim)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(account.label).textSelection(.enabled)
                                    Text(account.active && account.authorized ? "Connected · selected account" : account.authorized ? "Connected" : "Authorization needed")
                                        .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if !account.active && account.authorized { Button("Use") { model.selectChatGPTAccount(account.id) } }
                                if account.authorized { Button("Sign out") { model.signOutChatGPT(account.id) } }
                            }
                        }
                        if model.demoMode {
                            Text("Demo uses isolated sample models. Exit Demo to connect a real account.")
                        } else if model.isSigningIn {
                            HStack { ProgressView().controlSize(.small); Text("Finish connecting in your browser"); Button("Cancel") { model.cancelChatGPTSignIn() } }
                            Text("You can cancel and try again without changing your routing.").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                        } else {
                            HStack {
                                Button(model.chatGPTAccounts.contains(where: { $0.authorized }) ? "Connect another account" : "Connect ChatGPT") { model.beginChatGPTSignIn() }
                                    .buttonStyle(.bordered)
                                Button("Try Demo") { model.switchSession?() }.buttonStyle(.bordered)
                            }
                            Text("Demo needs no account and uses clearly labelled simulated responses.").font(MBFont.caption)
                        }
                        if let error = model.signInError { Text(error).foregroundStyle(MBColor.faultInk).textSelection(.enabled) }
                    }
                }.padding(.vertical, 12)
            }
            MBSection(title: "2. Model mapping") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        if model.isLoadingModelCatalog { ProgressView().controlSize(.small) }
                        Text(model.isShowingActiveUpstream ? model.modelCatalogStatus : "Verify the API key to load its models.")
                            .font(MBFont.caption).foregroundStyle(MBColor.inkDim).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Refresh") { Task { await model.refreshUpstreamModels() } }
                            .disabled(!model.canRefreshUpstreamModels || !model.isShowingActiveUpstream)
                    }
                    if !model.isShowingActiveUpstream {
                        Toggle("Use the same model for all", isOn: .constant(true)).disabled(true)
                        Toggle("Allow Claude to adjust", isOn: .constant(false)).disabled(true)
                        MappingColumnHeader(adjustable: false)
                        MappingRouteRow(title: "All roles", draft: .constant(.unconfigured), onFocus: {}).environmentObject(model).disabled(true)
                    } else {
                        Toggle("Use the same model for all", isOn: Binding(
                            get: { !model.useAdvancedRouting },
                            set: { same in
                                model.useAdvancedRouting = !same
                                if !same { model.prepareClaudeModelRows() }
                            }
                        ))
                        Toggle("Allow Claude to adjust", isOn: $model.allowClaudeAdjustment)
                        Text(model.allowClaudeAdjustment ? "Explicit client effort is preserved. Missing / auto uses the target model default unless you select a fallback. An optional maximum rejects higher requests; unsupported effort and thinking budgets are rejected." : "Chosen model and effort are fixed. Claude’s effort and thinking settings are overridden.")
                            .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                        MappingColumnHeader(adjustable: model.allowClaudeAdjustment)
                        if !model.useAdvancedRouting {
                            MappingRouteRow(title: "All roles", draft: $model.fallbackRouteDraft, onFocus: { proxy.scrollTo("fallback", anchor: .center) }).environmentObject(model).id("fallback")
                        } else {
                            MappingRouteRow(title: "Fable", draft: $model.fableRouteDraft, onFocus: { proxy.scrollTo("fable", anchor: .center) }).environmentObject(model).id("fable")
                            if model.hasFableOverrides { Text("Existing ordered custom rules take precedence over the Fable default.").font(MBFont.caption).foregroundStyle(MBColor.inkDim) }
                            ForEach(["opus", "sonnet", "haiku"], id: \.self) { keyword in
                                ClaudeModelRouteRow(model: model, keyword: keyword, onFocus: { proxy.scrollTo(keyword, anchor: .center) }).id(keyword)
                            }
                            Divider().padding(.vertical, 4)
                            MappingRouteRow(title: "Other", draft: $model.fallbackRouteDraft, onFocus: { proxy.scrollTo("fallback", anchor: .center) }).environmentObject(model).id("fallback")
                            Text("Fallback for Claude model names that have no matching rule.").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                        }
                        if model.modelCatalogUsable, model.routingSaveError == nil, let error = draftError { Text(error).font(MBFont.caption).foregroundStyle(MBColor.faultInk).textSelection(.enabled) }
                        Text(model.mappingSaveStatus).font(MBFont.caption).foregroundStyle(model.routingSaveError == nil ? MBColor.inkDim : MBColor.faultInk)
                        if let error = model.routingSaveError {
                            Text(error).font(MBFont.caption).foregroundStyle(MBColor.faultInk).textSelection(.enabled)
                            HStack {
                                Button("Retry saving") { model.scheduleMappingSave() }
                                Button("Restore saved mapping") { model.reloadPersistedConfiguration() }
                            }
                        }
                    }
                }.padding(.vertical, 12).disabled(model.isChangingUpstream)
            }
            MBSection(title: "Advisor") {
                AdvisorRouteRow(draft: model.isShowingActiveUpstream ? $model.advisorRouteDraft : .constant(.unconfigured))
                    .environmentObject(model)
                    .disabled(!model.isShowingActiveUpstream || model.isChangingUpstream)
                    .padding(.vertical, 12)
            }
            if model.statusText.hasPrefix("Failed") { Text(model.statusText).foregroundStyle(MBColor.faultInk).padding(.bottom, 12) }
            if model.showConnectionInstructions && model.daemonIsRunning {
                Text(model.demoMode ? "Demo requests return simulated responses without using a ChatGPT plan." : "Paste the connection exports into your terminal, then launch Claude Code. " + (model.usesAPIKey ? "Requests use your OpenAI API billing." : "Requests use your ChatGPT plan.")).font(MBFont.caption)
                HStack { Button("Copy connection exports") { model.copyEnvSnippet() }; Button("Done") { model.showConnectionInstructions = false } }.padding(.vertical, 10)
            }
            if model.isShowingActiveUpstream { SelectedModelHints(model: model) }
        }
        .onAppear { model.enableMappingAutosave() }
        .task { await model.loadUpstreamAccounts(); await model.startTokenStatusPolling() }
        }
    }
}

private extension RouteDraft {
    static let unconfigured = Self(upstreamModel: "", effort: "", verbosity: "")
}

private struct OpenAIKeySettings: View {
    @ObservedObject var model: AppModel
    @State private var key = ""
    @State private var replacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.hasAPIKey || replacing {
                Text("API key").font(MBFont.captionB)
                HStack {
                    SecureField("Paste OpenAI API key", text: $key)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveKey)
                    Button("Save & verify", action: saveKey)
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if replacing {
                        Button("Cancel") {
                            key = ""
                            replacing = false
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "key.horizontal").foregroundStyle(MBColor.inkDim)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("OpenAI API key")
                        Text(model.apiKeyConnectionStatus)
                            .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                    }
                    Spacer()
                    Button("Replace key") { replacing = true }
                    Button("Remove") { Task { await model.removeAPIKey() } }
                }
            }
            if !model.usesAPIKey {
                Text("Save & verify to switch to OpenAI API billing.")
                    .font(MBFont.caption).foregroundStyle(MBColor.inkDim)
            }
            if model.isChangingUpstream {
                ProgressView().controlSize(.small).accessibilityLabel("Updating connection")
            }
            if let error = model.apiKeyError {
                Text(error).foregroundStyle(MBColor.faultInk).textSelection(.enabled)
            }
        }
        .buttonStyle(.bordered)
        .disabled(model.isChangingUpstream)
    }

    private func saveKey() {
        guard !model.isChangingUpstream, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let submittedKey = key
        key = ""
        Task {
            if await model.saveAndVerifyAPIKey(submittedKey) { replacing = false }
        }
    }
}

private struct ClaudeModelRouteRow: View {
    @ObservedObject var model: AppModel
    let keyword: String
    var onFocus: () -> Void = {}
    private var route: Binding<RouteDraft> {
        Binding(get: {
            guard let row = model.routingRulesDraft.first(where: { $0.keyword.lowercased() == keyword }) else { return model.fallbackRouteDraft }
            return RouteDraft(upstreamModel: row.upstreamModel, effort: row.effort, verbosity: row.verbosity, defaultClientEffort: row.defaultClientEffort, maxAllowedEffort: row.maxAllowedEffort)
        }, set: { value in
            model.prepareClaudeModelRows()
            guard let index = model.routingRulesDraft.firstIndex(where: { $0.keyword.lowercased() == keyword }) else { return }
            model.routingRulesDraft[index].upstreamModel = value.upstreamModel
            model.routingRulesDraft[index].effort = value.effort
            model.routingRulesDraft[index].verbosity = value.verbosity
            model.routingRulesDraft[index].defaultClientEffort = value.defaultClientEffort
            model.routingRulesDraft[index].maxAllowedEffort = value.maxAllowedEffort
        })
    }
    var body: some View {
        MappingRouteRow(title: keyword.capitalized, draft: route, onFocus: onFocus).environmentObject(model)
    }
}

private struct RoutingRuleDraftRow: View {
    @Binding var draft: RoutingRuleDraft
    let index: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        MBCard(padding: 12, cornerRadius: 9, background: MBColor.paperDim) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("RULE \(index + 1)")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(MBColor.inkDim)
                    MBPill(text: "\(draft.keyword.isEmpty ? "match" : draft.keyword) → \(draft.upstreamModel)", tone: .brand, mono: true)
                    Spacer(minLength: 0)
                    Button(action: onMoveUp) {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canMoveUp ? MBColor.inkMid : MBColor.inkFaint)
                    .disabled(!canMoveUp)
                    .help("Move rule up")
                    .accessibilityLabel("Move routing rule up")
                    Button(action: onMoveDown) {
                        Image(systemName: "arrow.down")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canMoveDown ? MBColor.inkMid : MBColor.inkFaint)
                    .disabled(!canMoveDown)
                    .help("Move rule down")
                    .accessibilityLabel("Move routing rule down")
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MBColor.faultInk)
                    .help("Delete rule")
                    .accessibilityLabel("Delete this routing rule")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Match keyword")
                        .font(MBFont.captionB)
                        .foregroundStyle(MBColor.inkMid)
                    TextField("opus", text: $draft.keyword)
                        .textFieldStyle(.roundedBorder)
                        .font(MBFont.mono)
                        .frame(maxWidth: 320)
                }

                RouteDraftPickers(draft: Binding(
                    get: {
                        RouteDraft(
                            upstreamModel: draft.upstreamModel,
                            effort: draft.effort,
                            verbosity: draft.verbosity,
                            defaultClientEffort: draft.defaultClientEffort,
                            maxAllowedEffort: draft.maxAllowedEffort
                        )
                    },
                    set: { route in
                        draft.upstreamModel = route.upstreamModel
                        draft.effort = route.effort
                        draft.verbosity = route.verbosity
                        draft.defaultClientEffort = route.defaultClientEffort
                        draft.maxAllowedEffort = route.maxAllowedEffort
                    }
                ))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RoutingPolicyEditor: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.routingSaveError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(MBColor.faultInk)
            }

            MBCard(padding: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Match rules")
                                .font(MBFont.labelB)
                                .foregroundStyle(MBColor.ink)
                            Text("Rules are checked from top to bottom. The first keyword contained in the Claude model name wins.")
                                .font(.system(size: 12))
                                .foregroundStyle(MBColor.inkDim)
                        }
                        Spacer(minLength: 0)
                        Button(action: { model.addRoutingRule() }) {
                            Label("Add rule", systemImage: "plus")
                        }
                    }

                    if model.routingRulesDraft.isEmpty {
                        VStack(spacing: 6) {
                            Text("No routing rules yet")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(MBColor.inkMid)
                            Text("Default route will handle every Claude request until a match rule is added.")
                                .font(.system(size: 12))
                                .foregroundStyle(MBColor.inkDim)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 110)
                        .padding(.horizontal, 16)
                        .background(MBColor.paperDim)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(model.routingRulesDraft.indices, id: \.self) { index in
                                RoutingRuleDraftRow(
                                    draft: $model.routingRulesDraft[index],
                                    index: index,
                                    canMoveUp: index > 0,
                                    canMoveDown: index < model.routingRulesDraft.count - 1,
                                    onMoveUp: {
                                        model.moveRoutingRule(from: IndexSet(integer: index), to: index - 1)
                                    },
                                    onMoveDown: {
                                        model.moveRoutingRule(from: IndexSet(integer: index), to: index + 2)
                                    },
                                    onDelete: {
                                        model.removeRoutingRule(id: model.routingRulesDraft[index].id)
                                    }
                                )
                            }
                        }
                    }

                    routeDivider

                    RoutePolicyBlock(
                        title: "Default route",
                        badge: "FALLBACK",
                        help: "Used when no match rule catches the Claude model.",
                        draft: $model.fallbackRouteDraft
                    )


                }
            }
        }
    }

    private var routeDivider: some View {
        Rectangle()
            .fill(MBColor.ruleSoft)
            .frame(height: 0.5)
    }
}

private struct RoutePolicyBlock: View {
    let title: String
    let badge: String
    let help: String
    @Binding var draft: RouteDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(MBFont.labelB)
                    .foregroundStyle(MBColor.ink)
                MBPill(text: badge, tone: .neutral)
                Spacer(minLength: 0)
            }
            Text(help)
                .font(.system(size: 12))
                .foregroundStyle(MBColor.inkDim)
            RouteDraftPickers(draft: $draft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RouteDraftPickers: View {
    @Binding var draft: RouteDraft
    var showVerbosity = true
    var onFocus: () -> Void = {}
    private enum Field: Hashable { case model, effort, verbosity }
    @FocusState private var focusedField: Field?
    @EnvironmentObject private var model: AppModel
    private var selected: SIWCModelSummary? { model.availableChatGPTModels.first { $0.id == draft.upstreamModel } }
    private var efforts: [String] { selected?.scalarReasoningEfforts ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                RoutePickerColumn(title: "Model") {
                    Picker("Model", selection: $draft.upstreamModel) {
                        if selected == nil { Text(draft.upstreamModel.isEmpty ? "Choose model" : "Unavailable: " + draft.upstreamModel).tag(draft.upstreamModel).disabled(true) }
                        ForEach(model.availableChatGPTModels) { item in Text(item.label).tag(item.id) }
                    }
                    .labelsHidden().focused($focusedField, equals: .model)
                    .disabled(!model.modelCatalogUsable)
                    .onChange(of: draft.upstreamModel) { _, _ in
                        if !efforts.contains(draft.effort) { draft.effort = "" }
                    }
                }.frame(maxWidth: 350)
                RoutePickerColumn(title: model.allowClaudeAdjustment ? "Missing / auto" : "Fixed effort") {
                    Picker(model.allowClaudeAdjustment ? "Missing / auto effort" : "Fixed effort", selection: Binding(get: { model.allowClaudeAdjustment ? draft.defaultClientEffort : draft.effort }, set: { if model.allowClaudeAdjustment { draft.defaultClientEffort = $0 } else { draft.effort = $0 } })) {
                        if model.allowClaudeAdjustment { Text("Model default (" + (selected?.details.string("default_reasoning_level") ?? "unknown") + ")").tag("") }
                        if !model.allowClaudeAdjustment && !efforts.contains(draft.effort) { Text(draft.effort.isEmpty ? "Choose effort" : "Unavailable").tag(draft.effort).disabled(true) }
                        if model.allowClaudeAdjustment && !draft.defaultClientEffort.isEmpty && !efforts.contains(draft.defaultClientEffort) { Text("Unavailable fallback").tag(draft.defaultClientEffort).disabled(true) }
                        ForEach(efforts, id: \.self) { value in Text(value).tag(value) }
                    }.labelsHidden().focused($focusedField, equals: .effort).disabled(!model.modelCatalogUsable || efforts.isEmpty)
                }.frame(maxWidth: 150)
                if model.allowClaudeAdjustment {
                    RoutePickerColumn(title: "Maximum (optional)") {
                        Picker("Maximum allowed effort", selection: $draft.maxAllowedEffort) {
                            Text("No cap").tag("")
                            if !draft.maxAllowedEffort.isEmpty && !EffortPolicy.levels.contains(draft.maxAllowedEffort) { Text("Invalid maximum").tag(draft.maxAllowedEffort).disabled(true) }
                            ForEach(EffortPolicy.levels, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().disabled(!model.modelCatalogUsable)
                    }.frame(maxWidth: 150)
                }
                if showVerbosity { RoutePickerColumn(title: "Response detail") {
                    Picker("Verbosity", selection: $draft.verbosity) {
                        ForEach(RoutingOptions.verbosities, id: \.self) { value in Text(value).tag(value) }
                    }.labelsHidden().focused($focusedField, equals: .verbosity)
                }.frame(maxWidth: 130) }
            }
            if let selected {
                if showVerbosity { Text(selected.capabilitySummary).font(MBFont.caption).foregroundStyle(MBColor.inkDim) }
                if efforts.isEmpty && showVerbosity { Text("Reasoning metadata unavailable; refresh before saving.").font(MBFont.caption).foregroundStyle(MBColor.faultInk) }
            } else if showVerbosity { Text("Choose an available account model; the saved value has not been replaced automatically.").font(MBFont.caption).foregroundStyle(MBColor.faultInk) }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: focusedField) { _, field in if field != nil { onFocus() } }
    }
}

private struct RoutePickerColumn<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(MBFont.captionB)
                .foregroundStyle(MBColor.inkMid)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Diagnostics tab

private struct DiagnosticsSettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsShell {
            Text("Activity").font(MBFont.title).padding(.bottom, 20)
            MBSection(title: "Recent traffic") {
                kpiGrid
                    .padding(.top, 6)
            }

            MBSection(title: "Last request") {
                valueText(model.lastRequestOutcome).padding(.vertical, 12)
                if !model.recentErrorReasons.isEmpty { valueText(joinedOrFallback(model.recentErrorReasons)) }
            }
            DisclosureGroup {
                MBField(label: "Recent stages") {
                    valueText(formatStagePairs(model.traceStageCounts), mono: true)
                }
                MBField(label: "Function calls") {
                    valueText(joinedOrFallback(model.recentFunctionCallNames), mono: true)
                }
                MBField(label: "Connectors") {
                    valueText(joinedOrFallback(model.recentConnectorNames), mono: true)
                }
                MBField(label: "Rejected paths") {
                    valueText(joinedOrFallback(model.recentRejectedPaths), mono: true)
                }
                MBField(label: "Recent errors") {
                    valueText(joinedOrFallback(model.recentErrorReasons))
                }
            } label: {
                Text("Request details").font(.system(size: 14, weight: .semibold)).foregroundStyle(MBColor.ink)
            }.padding(.vertical, 8)

            DisclosureGroup {
                MBField(
                    label: "Log file",
                    help: "Claudex appends one JSON object per line as requests flow through.",
                    stacked: true
                ) {
                    HStack(spacing: 6) {
                        MBReadOnlyField(value: model.tracePath)
                        Button(action: { model.openTraceLocation() }) {
                            Label("Reveal", systemImage: "folder")
                        }
                        Button(action: { model.copyDiagnosticsSummary() }) {
                            Label("Copy summary", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                }
                MBField(label: "Recent lines", stacked: true) {
                    recentLogsPanel
                }
            } label: {
                Text("Trace log").font(.system(size: 14, weight: .semibold)).foregroundStyle(MBColor.ink)
            }.padding(.vertical, 8)
            DisclosureGroup("Model catalog diagnostics") {
                Text("Raw account model metadata for troubleshooting. Changing these disclosures does not change routing.").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                Text(model.modelCatalogStatus).font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                ForEach(model.availableChatGPTModels) { item in
                    DisclosureGroup(item.label + " · Raw metadata") {
                        Text(item.detailsText).font(MBFont.mono).textSelection(.enabled)
                    }
                }
            }.padding(.vertical, 8)

        }
    }

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
            spacing: 10
        ) {
            kpiCard(label: "Requests", value: "\(model.recentRequestCount)",
                    detail: "\(model.formattedRequestsPerMinute) / min")
            kpiCard(label: "Success", value: model.recentSuccessCount + model.recentFailureCount == 0 ? "—" : percentString(model.successRate),
                    detail: "\(model.recentSuccessCount) ok · \(model.recentFailureCount) err",
                    tone: model.recentFailureCount > 0 ? .warn : .live)
            kpiCard(label: "Last latency", value: model.lastLatencyMilliseconds.map { "\($0) ms" } ?? "—",
                    detail: "p50/p95 \(model.latencySummary)")
        }
    }

    private func kpiCard(label: String, value: String, detail: String, tone: MBPill.Tone = .neutral) -> some View {
        MBCard(padding: 12) {
            MBKpi(label: label, value: value, detail: detail, tone: tone)
        }
    }

    private var recentLogsPanel: some View {
        MBTerminalPanel {
            if model.recentTraceLines.isEmpty {
                Text(MBCopy.trafficEmptyLong)
                    .font(MBFont.mono)
                    .foregroundStyle(MBColor.termDim)
            } else {
                ForEach(Array(model.recentTraceLines.enumerated()), id: \.offset) { _, line in
                    let summary = TraceLineFormatter.summary(line)
                    MBTerminalLogLine(
                        timestamp: summary.timestamp,
                        level: summary.level,
                        message: summary.message
                    )
                }
            }
        }
        .frame(minHeight: 180, maxHeight: 320)
    }

    // MARK: Helpers

    private func percentString(_ value: Double) -> String {
        let bounded = max(0, min(1, value))
        return String(format: "%.0f%%", bounded * 100)
    }
}

// MARK: - Value text helper

@ViewBuilder
private func valueText(_ value: String, mono: Bool = false) -> some View {
    Text(value)
        .font(mono ? MBFont.mono : .system(size: 12))
        .foregroundStyle(MBColor.inkMid)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
}

// MARK: - Helpers shared across tabs

private func formatStagePairs(_ values: [String: Int]) -> String {
    guard !values.isEmpty else { return "No recent stages" }
    return values.keys.sorted().map { "\($0)=\(values[$0] ?? 0)" }.joined(separator: ", ")
}

private func joinedOrFallback(_ values: [String]) -> String {
    values.isEmpty ? "—" : values.joined(separator: ", ")
}

/// SwiftUI Settings windows otherwise inherit a fixed content fitting size on macOS 15.
private struct SettingsWindowSizing: NSViewRepresentable {
    final class WindowView: NSView {
        #if DEBUG
        private var fixtureSizeApplied = false
        #endif
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(configureWindow), name: NSWindow.didBecomeKeyNotification, object: window)
            }
            DispatchQueue.main.async { [weak self] in self?.configureWindow() }
        }
        @objc private func configureWindow() {
            guard let window else { return }
            window.styleMask.insert(.resizable)
            window.contentMinSize = NSSize(width: 680, height: 520)
            // Settings scenes may retain an initial content-sized maximum after attachment.
            window.contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            if !fixtureSizeApplied, environment["CLAUDEX_UI_FIXTURE"] != nil,
               let raw = environment["CLAUDEX_UI_WINDOW_SIZE"] {
                let parts = raw.split(separator: "x").compactMap { Double($0) }
                if parts.count == 2, parts[0].isFinite, parts[1].isFinite, parts[0] >= 680, parts[1] >= 520 {
                    fixtureSizeApplied = true
                    window.setContentSize(NSSize(width: parts[0], height: parts[1]))
                    let evidence = "Offline fixture resize: " + String(describing: window.frame) + "; resizable=" + String(window.styleMask.contains(.resizable)) + "\n"
                    try? FileHandle.standardError.write(contentsOf: Data(evidence.utf8))
                }
            }
            #endif
        }
    }
    func makeNSView(context: Context) -> WindowView { WindowView() }
    func updateNSView(_ nsView: WindowView, context: Context) {}
}

private enum MappingColumnSizing {
    static let role: CGFloat = 76
    static let arrow: CGFloat = 12
    static let spacing: CGFloat = 10
    static let modelMinimum: CGFloat = 120
    static let modelMaximum: CGFloat = 280
    static let clientEffort: CGFloat = 180
    static let fixedEffort: CGFloat = 100
    static let maximum: CGFloat = 100
    static func minimumRowWidth(adjustable: Bool) -> CGFloat {
        role + arrow + modelMinimum + (adjustable ? clientEffort + maximum : fixedEffort)
        + spacing * (adjustable ? 5 : 4)
    }
}

private struct MappingColumnHeader: View {
    let adjustable: Bool
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MappingColumnSizing.spacing) {
                roleAndModel
                Text(adjustable ? "Missing / auto" : "Fixed effort")
                    .frame(width: adjustable ? MappingColumnSizing.clientEffort : MappingColumnSizing.fixedEffort, alignment: .leading)
                if adjustable { Text("Maximum").frame(width: MappingColumnSizing.maximum, alignment: .leading) }
                Spacer(minLength: 0)
            }.frame(minWidth: MappingColumnSizing.minimumRowWidth(adjustable: adjustable))
            HStack(spacing: MappingColumnSizing.spacing) {
                roleAndModel
                Spacer(minLength: 0)
            }
        }.font(MBFont.captionB).foregroundStyle(MBColor.inkDim).padding(.top, 10)
    }
    @ViewBuilder private var roleAndModel: some View {
        Text("Claude Code").frame(width: MappingColumnSizing.role, alignment: .leading)
        Color.clear.frame(width: MappingColumnSizing.arrow, height: 1)
        Text("OpenAI model").frame(minWidth: MappingColumnSizing.modelMinimum, idealWidth: MappingColumnSizing.modelMinimum,
                                   maxWidth: MappingColumnSizing.modelMaximum, alignment: .leading)
    }
}

private struct MappingRouteRow: View {
    let title: String
    @Binding var draft: RouteDraft
    var onFocus: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    private enum Field: Hashable { case model, effort }
    @FocusState private var focus: Field?
    private var selected: SIWCModelSummary? { model.availableChatGPTModels.first { $0.id == draft.upstreamModel } }
    private var efforts: [String] { selected?.scalarReasoningEfforts ?? [] }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MappingColumnSizing.spacing) {
                identityAndModel
                effortPicker
                if model.allowClaudeAdjustment { maximumPicker }
                Spacer(minLength: 0)
            }.frame(minWidth: MappingColumnSizing.minimumRowWidth(adjustable: model.allowClaudeAdjustment))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: MappingColumnSizing.spacing) {
                    identityAndModel
                    Spacer(minLength: 0)
                }
                HStack(alignment: .top, spacing: MappingColumnSizing.spacing) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.allowClaudeAdjustment ? "Missing / auto" : "Fixed effort").font(MBFont.captionB).foregroundStyle(MBColor.inkDim)
                        effortPicker
                    }
                    if model.allowClaudeAdjustment {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Maximum").font(MBFont.captionB).foregroundStyle(MBColor.inkDim)
                            maximumPicker
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }.padding(.vertical, 4).onChange(of: focus) { _, value in if value != nil { onFocus() } }
    }
    @ViewBuilder private var identityAndModel: some View {
        Text(title).font(.system(size: 13, weight: .semibold)).frame(width: MappingColumnSizing.role, alignment: .leading)
        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(MBColor.inkFaint).frame(width: MappingColumnSizing.arrow).accessibilityHidden(true)
        modelPicker
    }
    private var modelPicker: some View {
            Picker(title + " OpenAI model", selection: $draft.upstreamModel) {
                if selected == nil { Text(draft.upstreamModel.isEmpty ? "Choose model" : "Unavailable: " + draft.upstreamModel).tag(draft.upstreamModel).disabled(true) }
                ForEach(model.availableChatGPTModels) { item in Text(item.label).tag(item.id) }
            }.labelsHidden().frame(minWidth: MappingColumnSizing.modelMinimum, idealWidth: MappingColumnSizing.modelMinimum, maxWidth: MappingColumnSizing.modelMaximum).focused($focus, equals: .model).disabled(!model.modelCatalogUsable)
                .onChange(of: draft.upstreamModel) { _, _ in if !efforts.contains(draft.effort) { draft.effort = "" } }
    }
    private var effortPicker: some View {
            Picker(title + (model.allowClaudeAdjustment ? " missing / auto effort" : " fixed effort"), selection: Binding(get: { model.allowClaudeAdjustment ? draft.defaultClientEffort : draft.effort }, set: { if model.allowClaudeAdjustment { draft.defaultClientEffort = $0 } else { draft.effort = $0 } })) {
                if model.allowClaudeAdjustment { Text("Model default (" + (selected?.details.string("default_reasoning_level") ?? "unknown") + ")").tag("") }
                if !model.allowClaudeAdjustment && !efforts.contains(draft.effort) { Text(draft.effort.isEmpty ? "Choose" : "Unavailable").tag(draft.effort).disabled(true) }
                if model.allowClaudeAdjustment && !draft.defaultClientEffort.isEmpty && !efforts.contains(draft.defaultClientEffort) { Text("Unavailable fallback").tag(draft.defaultClientEffort).disabled(true) }
                ForEach(efforts, id: \.self) { Text($0).tag($0) }
            }.labelsHidden().frame(width: model.allowClaudeAdjustment ? MappingColumnSizing.clientEffort : MappingColumnSizing.fixedEffort).focused($focus, equals: .effort).disabled(!model.modelCatalogUsable || efforts.isEmpty)
    }
    private var maximumPicker: some View {
                Picker(title + " maximum allowed effort", selection: $draft.maxAllowedEffort) {
                    Text("No cap").tag("")
                    if !draft.maxAllowedEffort.isEmpty && !EffortPolicy.levels.contains(draft.maxAllowedEffort) { Text("Invalid maximum").tag(draft.maxAllowedEffort).disabled(true) }
                    ForEach(EffortPolicy.levels, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: MappingColumnSizing.maximum).disabled(!model.modelCatalogUsable)
    }
}

private struct AdvisorRouteRow: View {
    @Binding var draft: RouteDraft
    @EnvironmentObject private var model: AppModel
    private var selected: SIWCModelSummary? { model.availableChatGPTModels.first { $0.id == draft.upstreamModel } }
    private var efforts: [String] { selected?.scalarReasoningEfforts ?? [] }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Model").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                Picker("Advisor Model", selection: $draft.upstreamModel) {
                    if selected == nil { Text(draft.upstreamModel.isEmpty ? "Choose model" : "Unavailable: " + draft.upstreamModel).tag(draft.upstreamModel).disabled(true) }
                    ForEach(model.availableChatGPTModels) { item in Text(item.label).tag(item.id) }
                }.labelsHidden().disabled(!model.modelCatalogUsable)
                    .onChange(of: draft.upstreamModel) { _, _ in
                        if !efforts.contains(draft.effort) { draft.effort = "" }
                    }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text("Effort").font(MBFont.caption).foregroundStyle(MBColor.inkDim)
                Picker("Advisor Effort", selection: $draft.effort) {
                    if !efforts.contains(draft.effort) { Text(draft.effort.isEmpty ? "Choose" : "Unavailable").tag(draft.effort).disabled(true) }
                    ForEach(efforts, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().disabled(!model.modelCatalogUsable || efforts.isEmpty)
            }.frame(width: 100, alignment: .leading)
        }
    }
}

private struct SelectedModelHints: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let ids = Set((model.useAdvancedRouting ? model.routingRulesDraft.map(\.upstreamModel) + [model.fableRouteDraft.upstreamModel] : []) + [model.fallbackRouteDraft.upstreamModel, model.advisorRouteDraft.upstreamModel])
        VStack(alignment: .leading, spacing: 7) {
            ForEach(model.availableChatGPTModels.filter { ids.contains($0.id) }) { item in
                Text(item.label + " · supported effort: " + item.scalarReasoningEfforts.joined(separator: ", "))
                Text(item.capabilitySummary).foregroundStyle(MBColor.inkDim)
            }
            Text("Source: selected account’s model catalog. " + model.modelCatalogStatus).foregroundStyle(MBColor.inkDim)
        }.font(MBFont.caption).padding(.vertical, 10)
    }
}

/// Only the header is a button; independent controls inside the content remain independent.
private struct WholeRowDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        WholeRowDisclosure(configuration: configuration)
    }
}

private struct WholeRowDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 9) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold)).frame(width: 14).accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 9).padding(.horizontal, 5)
                    .contentShape(Rectangle())
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(focused ? MBColor.brand : .clear, lineWidth: 2))
            }.buttonStyle(.plain).focused($focused)
                .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
                .onKeyPress(.return) { configuration.isExpanded.toggle(); return .handled }
                .onKeyPress(.space) { configuration.isExpanded.toggle(); return .handled }
            if configuration.isExpanded { configuration.content.disclosureGroupStyle(WholeRowDisclosureStyle()) }
        }
    }
}
