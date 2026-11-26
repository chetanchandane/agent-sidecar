import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let port: UInt16 = 47823

    let store = Store(persistPreferences: !CommandLine.arguments.contains("--preview"))
    private var panel: PanelController?
    private var server: HookServer?
    private var captures: CaptureReader?
    private var timers: [Timer] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = PanelController(store: store)
        self.panel = panel
        store.onDrag = { [weak panel] phase in panel?.drag(phase) }
        store.onResetPosition = { [weak panel] in panel?.resetPosition() }

        if CommandLine.arguments.contains("--preview") {
            store.bellOn = false
            store.collapsed = false
            for (source, tool) in [("claude", "Read"), ("codex", "apply_patch"), ("antigravity", "Bash")] {
                var raw: [String: Any] = ["session_id": "preview", "hook_event_name": "PreToolUse",
                    "cwd": "/projects/demo", "tool_name": tool,
                    "tool_input": ["command": "Running tests", "file_path": "/projects/demo/README.md"]]
                if source == "antigravity" {
                    raw = ["conversationId": "preview", "hookEventName": "PreToolUse", "cwd": "/projects/demo",
                           "toolCall": ["name": "run_command", "args": ["CommandLine": "Running tests"]]]
                }
                store.handle(Payload(headers: ["x-watcher-source": source], body: try! JSONSerialization.data(withJSONObject: raw)))
            }
            return
        }
        let captures = CaptureReader()
        captures.onEvent = { [weak self] payload in self?.store.handle(payload) }
        self.captures = captures
        timers.append(Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in captures.poll() })

        Alerts.shared.setup()
        Alerts.shared.onClick = { cwd, source, host in Focus.focus(cwd: cwd, source: source, hostBundleId: host) }
        Focus.isTrusted(prompt: true) // one-time Accessibility prompt, for window matching

        let server = HookServer(port: AppDelegate.port)
        server.onEvent = { [weak self] p in
            DispatchQueue.main.async { self?.store.handle(p) }
        }
        server.onPermission = { [weak self] p, respond in
            DispatchQueue.main.async { self?.store.permission(p, respond: respond) }
        }
        server.onFailure = { err in
            NSLog("Claude Watcher: could not listen on port \(AppDelegate.port) (already running?): \(err)")
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        do {
            try server.start()
        } catch {
            NSLog("Claude Watcher: server error \(error)")
            NSApp.terminate(nil)
        }
        self.server = server

        timers.append(Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.store.frontmostCheck()
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.store.sweepDead()
        })

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.panel?.place(animate: false)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
