import AppKit
import ApplicationServices

/// Finding and raising VS Code windows. Window titles need Accessibility permission.
enum Focus {
    static let editorBundleIds: Set<String> = [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", // Cursor
    ]

    @discardableResult
    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// VS Code's default title is "file — folder — Visual Studio Code".
    static func titleMatches(_ title: String?, _ folder: String) -> Bool {
        guard let title, !folder.isEmpty else { return false }
        let parts = title
            .components(separatedBy: " — ")
            .flatMap { $0.components(separatedBy: " - ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.contains(folder) || parts.contains { $0.hasPrefix(folder + " (") }
    }

    static func frontmostEditorTitle() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              editorBundleIds.contains(app.bundleIdentifier ?? ""),
              isTrusted(prompt: false) else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value else { return nil }
        return title(value as! AXUIElement)
    }

    static func focus(cwd: String, source: String = "claude", hostBundleId: String? = nil) {
        if source != "claude" {
            let bundle = hostBundleId ?? (source == "codex" ? "com.openai.codex" : "")
            if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundle }) {
                app.activate(options: [.activateIgnoringOtherApps])
            }
            return
        }
        let folder = (cwd as NSString).lastPathComponent
        if isTrusted(prompt: false) {
            let editors = NSWorkspace.shared.runningApplications.filter {
                editorBundleIds.contains($0.bundleIdentifier ?? "")
            }
            for app in editors {
                for w in windows(of: app) where titleMatches(title(w), folder) {
                    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                    AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                    app.activate(options: [.activateIgnoringOtherApps])
                    return
                }
            }
        }
        // Fallback: ask VS Code to open the folder; it focuses the existing window if one is open.
        guard !cwd.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Visual Studio Code", cwd]
        try? p.run()
    }

    private static func windows(of app: NSRunningApplication) -> [AXUIElement] {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        return list
    }

    private static func title(_ w: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
