import Foundation

enum RowState: String, Equatable {
    case working, needsYou, done
}

struct PendingPermission: Equatable {
    let token: UUID
    let toolUseId: String?
    let preview: String
    /// true while the hook is still waiting for an Allow/Deny click from the overlay
    var live: Bool
}

struct Row: Identifiable, Equatable {
    let id: String
    var source: String = "claude"
    var hostBundleId: String?
    var sourceLabel: String { source == "codex" ? "Codex" : source == "antigravity" ? "Antigravity" : "Claude" }
    var parentId: String?
    var sessionId: String
    var cwd: String
    var title: String
    var taskTitle: String?
    var displayTitle: String { taskTitle ?? (isChild ? title : "New task") }
    var pid: Int32
    var agentId: String?
    var state: RowState = .working
    var icon: String = "sparkles"
    var detail: String = ""
    var done: Int?
    var total: Int?
    var finishedAt: Date?
    var pending: PendingPermission?
    var isQuestion: Bool = false
    var started: Date = Date()
    var updated: Date = Date()

    init(id: String, parentId: String?, sessionId: String, cwd: String, title: String, pid: Int32) {
        self.id = id
        self.parentId = parentId
        self.sessionId = sessionId
        self.cwd = cwd
        self.title = title
        self.pid = pid
    }

    var isChild: Bool { parentId != nil }

    var fraction: Double? {
        guard let d = done, let t = total, t > 0 else { return nil }
        return Double(d) / Double(t)
    }
}

/// One hook invocation, as sent by hook.sh.
struct Payload {
    let source: String
    let hostBundleId: String?
    let event: String
    let raw: [String: Any]
    let pid: Int32
    let headerCwd: String?

    init(headers: [String: String], body: Data) {
        let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        source = headers["x-watcher-source"] ?? "claude"
        hostBundleId = headers["x-host-bundle-id"]
        var normalized = obj
        if source == "antigravity" {
            normalized["session_id"] = obj["conversationId"]
            normalized["hook_event_name"] = obj["hookEventName"]
            if let call = obj["toolCall"] as? [String: Any] {
                let name = call["name"] as? String ?? ""
                normalized["tool_name"] = ["run_command": "Bash", "read_file": "Read", "write_file": "Write", "edit_file": "Edit"][name] ?? name
                var args = call["args"] as? [String: Any] ?? [:]
                args["command"] = args["CommandLine"]
                args["file_path"] = args["Path"]
                normalized["tool_input"] = args
                normalized["tool_use_id"] = call["id"]
            }
        }
        raw = normalized
        let originalEvent = (normalized["hook_event_name"] as? String) ?? headers["x-hook-event"] ?? "Unknown"
        event = originalEvent == "PreInvocation" ? "UserPromptSubmit" : originalEvent
        pid = Int32(headers["x-claude-pid"] ?? "") ?? 0
        headerCwd = headers["x-cwd"]
    }

    var sessionId: String { source + ":" + (raw["session_id"] as? String ?? "unknown") }
    var cwd: String { (raw["cwd"] as? String) ?? headerCwd ?? "" }
    var promptTitle: String? {
        guard let prompt = raw["prompt"] as? String else { return nil }
        let line = prompt.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > 160 ? String(line.prefix(160)) + "…" : line
    }
    var toolName: String { raw["tool_name"] as? String ?? "" }
    var toolInput: [String: Any] { raw["tool_input"] as? [String: Any] ?? [:] }
    var toolUseId: String? { raw["tool_use_id"] as? String }
    var agentId: String? {
        guard let a = raw["agent_id"] as? String, !a.isEmpty, a != (raw["session_id"] as? String) else { return nil }
        return a
    }
    var transcriptPath: String? {
        (raw["transcript_path"] as? String).map { ($0 as NSString).expandingTildeInPath }
    }
    var notificationType: String? { raw["notification_type"] as? String }
    var message: String { raw["message"] as? String ?? "" }
}

enum Icons {
    static func isAgentTool(_ tool: String) -> Bool { tool == "Task" || tool == "Agent" }

    static func symbol(_ tool: String, _ input: [String: Any]) -> String {
        switch tool {
        case "apply_patch", "Edit", "Write", "MultiEdit", "NotebookEdit":
            return "doc.text"
        case "Bash", "BashOutput", "KillShell":
            let cmd = (input["command"] as? String ?? "").lowercased()
            let testWords = ["test", "pytest", "jest", "vitest", "mocha", "rspec"]
            return testWords.contains(where: { cmd.contains($0) }) ? "testtube.2" : "terminal"
        case "Read", "Grep", "Glob", "LS":
            return "magnifyingglass"
        case "WebFetch", "WebSearch":
            return "globe"
        case "Task", "Agent":
            return "cpu"
        case "TodoWrite", "TaskCreate", "TaskUpdate":
            return "checklist"
        default:
            return tool.hasPrefix("mcp__") ? "puzzlepiece.extension" : "sparkles"
        }
    }

    static func agentTitle(_ input: [String: Any]) -> String {
        let type = input["subagent_type"] as? String
        let desc = input["description"] as? String
        if let desc, !desc.isEmpty { return desc }
        if let type, !type.isEmpty, type != "general-purpose" { return type }
        return type ?? "subagent"
    }
}

enum Preview {
    /// e.g. "Bash: npm test", "Edit: …/consumer.py", "WebFetch: docs.python.org"
    static func make(_ tool: String, _ input: [String: Any]) -> String {
        var arg = ""
        if tool == "apply_patch", let patch = input["command"] as? String {
            arg = patch.components(separatedBy: "\n").first(where: { $0.hasPrefix("*** Add File:") || $0.hasPrefix("*** Update File:") || $0.hasPrefix("*** Delete File:") }).map { ($0 as NSString).lastPathComponent } ?? "file changes"
        } else if let c = input["command"] as? String {
            arg = c
        } else if let f = input["file_path"] as? String ?? input["notebook_path"] as? String {
            arg = "…/" + (f as NSString).lastPathComponent
        } else if let u = input["url"] as? String {
            arg = URL(string: u)?.host ?? u
        } else if let q = input["query"] as? String {
            arg = q
        } else if let pat = input["pattern"] as? String {
            arg = pat
        } else if let d = input["description"] as? String {
            arg = d
        }
        let name = tool.hasPrefix("mcp__") ? (tool.components(separatedBy: "__").last ?? tool) : tool
        let oneLine = arg.replacingOccurrences(of: "\n", with: " ")
        let clipped = oneLine.count > 120 ? String(oneLine.prefix(120)) + "…" : oneLine
        return clipped.isEmpty ? name : "\(name): \(clipped)"
    }
}

enum Transcript {
    /// Last assistant text in a Claude Code transcript (JSONL). Reads only the file's tail.
    static func lastAssistantText(_ path: String?) -> String? {
        guard let path, let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = fh.seekToEndOfFile()
        let window: UInt64 = 256_000
        fh.seek(toFileOffset: size > window ? size - window : 0)
        let text = String(decoding: fh.readDataToEndOfFile(), as: UTF8.self)
        for line in text.split(separator: "\n").reversed() {
            guard let d = String(line).data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let msg = obj["message"] as? [String: Any] else { continue }
            if let s = msg["content"] as? String, !s.isEmpty { return s }
            if let parts = msg["content"] as? [[String: Any]] {
                let texts = parts.compactMap { p -> String? in
                    (p["type"] as? String) == "text" ? p["text"] as? String : nil
                }
                if let t = texts.last(where: { !$0.isEmpty }) { return t }
            }
        }
        return nil
    }

    static func looksLikeQuestion(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t*_`)"))
        return t.hasSuffix("?")
    }
}
