Claudex 1.0 (10) — App Review access and network entitlement

No demo account, subscription, API key or separately installed Claude Code client is needed to inspect the built-in Demo mode.

Reviewer steps:
1. Open Claudex from Applications. Open Settings from its menu bar panel.
2. In Account & model, select Try Demo beside Connect ChatGPT.
3. A persistent “Demo · simulated responses” banner appears. The sample model list and demo mappings are isolated from real accounts and configuration.
4. Select Start in Settings > Gateway or the menu bar panel. Demo defaults to 127.0.0.1:4318; ordinary mode defaults to 127.0.0.1:4317. If the port is occupied, choose another unused port in Gateway and save.
5. Select Run sample request in the banner. The app sends an authenticated HTTP request through its actual loopback gateway and displays the clearly labelled simulated response.
6. In Account & model, change the sample model mapping from Demo Small to Demo Large; run the sample again. The response identifies the selected sample model.
7. Open Activity to inspect recorded outcomes, request counts and measured local latency. Select Pause to stop the actual listener; Run sample request is disabled while paused.
8. Select Exit Demo to return to the ordinary account state. Demo does not read, replace or overwrite real account credentials or saved mappings.

Simulation disclosure: Demo uses a fixed offline upstream simulator, sample model metadata and zero simulated provider token usage. It does not perform live AI inference, validate the provider login flow, demonstrate arbitrary coding/tool execution, or consume a provider plan. Gateway HTTP handling, local authentication, routing, streaming conversion, request records, Start/Pause and local timing are real. All demo screens retain the simulation label.

Optional external client check: while Demo is running, use Settings > Claude Code > Copy exports in a terminal, then run the provided connection command with Claude Code installed separately. It returns a simulated response, not an intelligent coding session. The built-in sample covers the same local HTTP endpoint without requiring that installation.

Ordinary mode remains available through Connect ChatGPT. Live provider features require browser authorization, an eligible account, internet access and separate Claude Code installation. Demo does not bypass real upstream authentication.

com.apple.security.network.server is required for the actual local gateway receiving Claude Code HTTP requests at POST /v1/messages and POST /v1/messages/count_tokens, and GET /health. Only literal loopback addresses 127.0.0.1 or ::1 are accepted. Pause stops the listener. Connect ChatGPT also creates a temporary 127.0.0.1 listener on an OS-selected port for GET /auth/callback; it closes after completion, cancellation or five minutes. Neither listener is exposed to the LAN or internet.

com.apple.security.network.client supports ordinary-mode HTTPS authorization, model discovery and inference, plus the built-in sample's loopback HTTP request. App Sandbox remains enabled; unused user-selected file permissions remain disabled.

Privacy: https://norvyn.com/claudex-privacy
Support: https://norvyn.com/claudex-support
