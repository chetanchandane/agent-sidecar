import Foundation

@main
struct MultiSourceCheck {
    static func main() throws {
        func payload(_ source: String, _ raw: [String: Any]) throws -> Payload {
            Payload(headers: ["x-watcher-source": source], body: try JSONSerialization.data(withJSONObject: raw))
        }
        let store = Store(persistPreferences: false)
        store.bellOn = false
        for source in ["claude", "codex", "antigravity"] {
            let raw: [String: Any] = source == "antigravity"
                ? ["conversationId": "same", "hookEventName": "PreToolUse", "toolCall": ["name": "edit_file", "id": "tool", "args": ["Path": "/tmp/demo.txt"]]]
                : ["session_id": "same", "hook_event_name": "PreToolUse", "tool_name": "Read", "tool_input": ["file_path": "/tmp/demo.txt"]]
            store.handle(try payload(source, raw))
        }
        precondition(store.parents.count == 3)
        precondition(store.rows["antigravity:same"]?.detail == "Edit: …/demo.txt")
        store.handle(try payload("codex", ["session_id": "same", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_use_id": "approval"]))
        precondition(store.rows["codex:same"]?.pending?.live == false)
        precondition(store.rows["codex:same"]?.state == .needsYou)
        store.handle(try payload("codex", ["session_id": "same", "hook_event_name": "PostToolUse", "tool_use_id": "approval"]))
        precondition(store.rows["codex:same"]?.state == .working)
        store.handle(try payload("codex", ["session_id": "same", "hook_event_name": "Stop"]))
        store.handle(try payload("codex", ["session_id": "same", "hook_event_name": "UserPromptSubmit"]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(store.rows["codex:same"]?.state == .working)

        // Tasks in one checkout keep distinct names through tool and approval events.
        for (id, prompt) in [("docs", "Update  README\nsetup steps"), ("ui", "Improve panel labels")] {
            store.handle(try payload("claude", ["session_id": id, "cwd": "/tmp/claude-watcher",
                "hook_event_name": "UserPromptSubmit", "prompt": prompt]))
        }
        precondition(store.rows["claude:docs"]?.displayTitle == "Update README setup steps")
        precondition(store.rows["claude:ui"]?.displayTitle == "Improve panel labels")
        store.handle(try payload("claude", ["session_id": "docs", "hook_event_name": "PreToolUse",
            "tool_name": "Read", "tool_input": ["file_path": "/tmp/README.md"]]))
        precondition(store.rows["claude:docs"]?.displayTitle == "Update README setup steps")
        precondition(store.rows["claude:docs"]?.title == "claude-watcher") // Window matching stays folder-based.
        store.permission(try payload("claude", ["session_id": "docs", "hook_event_name": "PermissionRequest",
            "tool_name": "Bash"])) { _ in }
        precondition(store.rows["claude:docs"]?.displayTitle == "Update README setup steps")
        store.handle(try payload("claude", ["session_id": "docs", "hook_event_name": "UserPromptSubmit",
            "prompt": "Fix installation"]))
        precondition(store.rows["claude:docs"]?.displayTitle == "Fix installation")
        precondition(store.rows["antigravity:same"]?.displayTitle == "Edit: …/demo.txt")
        precondition(Icons.agentTitle(["subagent_type": "Explore", "description": "Find hook configuration"]) == "Find hook configuration")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("codex.jsonl")
        try Data("old data\n".utf8).write(to: file)
        let reader = CaptureReader(directory: dir)
        var received = 0
        reader.onEvent = { p in precondition(p.sessionId == "codex:new"); received += 1 }
        let record = try JSONSerialization.data(withJSONObject: ["source": "codex", "raw_json": ["session_id": "new", "hook_event_name": "PreToolUse"]])
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: record)
        reader.poll()
        precondition(received == 0)
        try handle.write(contentsOf: Data([10]))
        reader.poll()
        reader.poll()
        precondition(received == 1)
        try handle.close()
        print("PASS: source isolation, tool normalization, external approvals, stop race, capture tailing")
    }
}
