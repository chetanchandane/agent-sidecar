import Foundation
import AppKit

/// All overlay state. Only touched on the main thread.
final class Store: ObservableObject {
    enum Alert { case needsYou, question, done }

    @Published private(set) var rows: [String: Row] = [:]
    @Published private(set) var parentOrder: [String] = []
    private let persistPreferences: Bool
    @Published var bellOn: Bool { didSet { if persistPreferences { UserDefaults.standard.set(bellOn, forKey: "bellOn") } } }
    @Published var collapsed: Bool { didSet { if persistPreferences { UserDefaults.standard.set(collapsed, forKey: "collapsed") } } }

    enum DragPhase { case changed, ended }

    /// Wired to PanelController: drag to move, double-click header to reset.
    var onDrag: ((DragPhase) -> Void)?
    var onResetPosition: (() -> Void)?
    /// How long an overlay approval waits before handing the decision back to VS Code.
    var holdSeconds: Double = 30

    private var responders: [String: (Data) -> Void] = [:]
    private var lastToolUseId: [String: String] = [:]

    init(persistPreferences: Bool = true) {
        self.persistPreferences = persistPreferences
        bellOn = UserDefaults.standard.object(forKey: "bellOn") as? Bool ?? true
        collapsed = UserDefaults.standard.bool(forKey: "collapsed")
    }

    // MARK: - Derived

    var displayRows: [Row] {
        var out: [Row] = []
        for pid in parentOrder {
            guard let p = rows[pid] else { continue }
            out.append(p)
            out.append(contentsOf: children(of: pid).sorted { $0.started < $1.started })
        }
        return out
    }

    var parents: [Row] { parentOrder.compactMap { rows[$0] } }
    var anyNeedsYou: Bool { rows.values.contains { $0.state == .needsYou } }
    var allDone: Bool { !rows.isEmpty && rows.values.allSatisfy { $0.state == .done } }

    var headerText: String {
        switch rows.count {
        case 0: return "No agents"
        case 1: return "1 agent"
        default: return "\(rows.count) agents"
        }
    }

    func effectiveState(_ r: Row) -> RowState {
        let kids = children(of: r.id)
        if r.state == .needsYou || kids.contains(where: { $0.state == .needsYou }) { return .needsYou }
        if r.state == .working || kids.contains(where: { $0.state == .working }) { return .working }
        return .done
    }

    func children(of id: String) -> [Row] { rows.values.filter { $0.parentId == id } }
    private func sessionRows(_ id: String) -> [Row] { rows.values.filter { $0.sessionId == id } }

    // MARK: - Hook events

    func handle(_ p: Payload) {
        // Only real activity creates a row. Idle notices or a stray Stop from a session
        // we never saw start shouldn't add a phantom "working" row.
        let creates: Set<String> = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "PermissionRequest"]
        guard rows[p.sessionId] != nil || creates.contains(p.event) else { return }

        switch p.event {
        case "UserPromptSubmit":
            let id = ensureParent(p)
            clearPending(inSession: id)
            for c in children(of: id) where c.state == .done { rows[c.id] = nil }
            update(id) {
                $0.state = .working
                $0.icon = "sparkles"
                $0.taskTitle = p.promptTitle
                $0.detail = ""
                $0.done = nil
                $0.total = nil
                $0.finishedAt = nil
                $0.isQuestion = false
            }

        case "PreToolUse":
            let id = ensureParent(p)
            if let tid = p.toolUseId { lastToolUseId[id] = tid }
            // A new tool starting means any earlier prompt was answered (e.g. in VS Code).
            for r in sessionRows(id) where r.pending != nil && r.pending?.toolUseId != p.toolUseId {
                clearPending(r.id)
            }
            let target = targetRow(for: p, parent: id)
            if Icons.isAgentTool(p.toolName), let tid = p.toolUseId {
                let cid = id + "#" + tid
                var c = Row(id: cid, parentId: id, sessionId: id,
                            cwd: rows[id]?.cwd ?? p.cwd,
                            title: Icons.agentTitle(p.toolInput), pid: 0)
                c.icon = "cpu"
                rows[cid] = c
            }
            update(target) {
                if $0.state != .needsYou { $0.state = .working }
                $0.icon = Icons.symbol(p.toolName, p.toolInput)
                $0.detail = Preview.make(p.toolName, p.toolInput)
                if !$0.isChild, $0.taskTitle == nil, !$0.detail.isEmpty { $0.taskTitle = $0.detail }
                $0.finishedAt = nil
            }
            if target != id {
                update(id) { if $0.state == .done { $0.state = .working } }
            }

        case "PostToolUse":
            let id = ensureParent(p)
            if let tid = p.toolUseId {
                // Tool ran, so its approval was granted (possibly directly in VS Code).
                for r in sessionRows(id) where r.pending?.toolUseId == tid { clearPending(r.id) }
                let cid = id + "#" + tid
                if rows[cid] != nil { finish(cid, ring: false) }
            }
            if p.toolName == "TodoWrite",
               let todos = p.toolInput["todos"] as? [[String: Any]], !todos.isEmpty {
                let completed = todos.filter { ($0["status"] as? String) == "completed" }.count
                update(id) {
                    $0.done = completed
                    $0.total = todos.count
                }
            }

        case "PermissionRequest":
            guard p.source != "claude" else { return }
            let id = ensureParent(p)
            update(id) {
                $0.state = .needsYou
                $0.pending = PendingPermission(token: UUID(), toolUseId: p.toolUseId,
                    preview: Preview.make(p.toolName, p.toolInput), live: false)
            }
            ring(.needsYou, rowId: id)

        case "Notification":
            let isPermission = p.notificationType == "permission_prompt"
                || p.message.lowercased().contains("permission")
            guard isPermission else {
                // "Claude is waiting for your input": if we still think it's working, Stop was
                // missed (e.g. you pressed Esc), so settle it as done without ringing.
                let idle = p.notificationType == "idle_prompt"
                    || p.message.lowercased().contains("waiting for your input")
                if idle, let r = rows[p.sessionId], r.state == .working {
                    for c in children(of: r.id) where c.state != .done { finish(c.id, ring: false) }
                    finish(r.id, ring: false)
                }
                return
            }
            let id = ensureParent(p)
            let target = targetRow(for: p, parent: id)
            guard rows[target]?.pending == nil else { return }
            let pending = PendingPermission(token: UUID(), toolUseId: lastToolUseId[id],
                                            preview: p.message.isEmpty ? "Approve in VS Code" : p.message,
                                            live: false)
            update(target) {
                $0.state = .needsYou
                $0.pending = pending
            }
            ring(.needsYou, rowId: target, detail: pending.preview)

        case "Stop":
            let id = ensureParent(p)
            clearPending(inSession: id)
            for c in children(of: id) where c.state != .done { finish(c.id, ring: false) }
            let inline = p.raw["last_assistant_message"] as? String
            let path = p.source == "claude" ? p.transcriptPath : nil
            let stoppedAt = rows[id]?.updated
            // Give Claude Code a moment to flush the transcript.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.rows[id]?.updated == stoppedAt else { return }
                let text = inline ?? Transcript.lastAssistantText(path)
                if let text, Transcript.looksLikeQuestion(text) {
                    self.update(id) {
                        $0.state = .needsYou
                        $0.isQuestion = true
                        $0.pending = nil
                        $0.finishedAt = Date()
                    }
                    self.ring(.question, rowId: id, detail: text)
                } else {
                    self.finish(id, ring: true)
                }
            }

        case "SubagentStop":
            let id = ensureParent(p)
            let kids = children(of: id).filter { $0.state != .done }.sorted { $0.started < $1.started }
            if let aid = p.agentId, let k = kids.first(where: { $0.agentId == aid }) {
                finish(k.id, ring: false)
            } else if kids.count == 1, let k = kids.first {
                finish(k.id, ring: false)
            }
            // With several parallel subagents and no agent_id, PostToolUse(Task) finishes the right one.

        case "SessionEnd":
            removeSession(p.sessionId)

        default:
            if rows[p.sessionId] != nil, p.pid > 0 { update(p.sessionId) { $0.pid = p.pid } }
        }
    }

    /// PermissionRequest: hold the hook's HTTP connection open until Allow/Deny or timeout.
    func permission(_ p: Payload, respond: @escaping (Data) -> Void) {
        guard p.source == "claude" else { handle(p); respond(Data()); return }
        let id = ensureParent(p)
        let target = targetRow(for: p, parent: id)
        if let old = responders.removeValue(forKey: target) { old(Data()) }
        let token = UUID()
        let pending = PendingPermission(token: token,
                                        toolUseId: p.toolUseId ?? lastToolUseId[id],
                                        preview: Preview.make(p.toolName, p.toolInput),
                                        live: true)
        update(target) {
            $0.state = .needsYou
            $0.pending = pending
            $0.isQuestion = false
            $0.icon = Icons.symbol(p.toolName, p.toolInput)
        }
        responders[target] = respond
        ring(.needsYou, rowId: target, detail: pending.preview)

        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds) { [weak self] in
            guard let self,
                  self.rows[target]?.pending?.token == token,
                  let r = self.responders.removeValue(forKey: target) else { return }
            r(Data()) // empty answer: Claude Code falls back to its own VS Code prompt
            self.update(target) { $0.pending?.live = false }
        }
    }

    func decide(_ rowId: String, allow: Bool) {
        guard let r = responders.removeValue(forKey: rowId) else { return }
        let decision: [String: Any] = allow
            ? ["behavior": "allow"]
            : ["behavior": "deny", "message": "Denied from Claude Watcher"]
        let out: [String: Any] = [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]
        ]
        r((try? JSONSerialization.data(withJSONObject: out)) ?? Data())
        update(rowId) {
            $0.pending = nil
            $0.state = .working
        }
    }

    // MARK: - User actions and sweeps

    func tap(_ row: Row) {
        let parentId = row.parentId ?? row.id
        let parent = rows[parentId] ?? row
        Focus.focus(cwd: parent.cwd, source: parent.source, hostBundleId: parent.hostBundleId)
        if row.state == .done {
            if row.isChild { rows[row.id] = nil } else { removeSession(row.id) }
        }
    }

    /// Clears green rows whose VS Code window is now frontmost.
    func frontmostCheck() {
        guard let title = Focus.frontmostEditorTitle() else { return }
        for id in parentOrder {
            guard let r = rows[id], r.source == "claude", r.state == .done, Focus.titleMatches(title, r.title) else { continue }
            removeSession(id)
        }
    }

    /// Drops sessions whose claude process has exited.
    func sweepDead() {
        let now = Date()
        for id in parentOrder {
            guard let r = rows[id] else { continue }
            if r.pid > 0 {
                if kill(r.pid, 0) != 0 && errno == ESRCH { removeSession(id) }
            } else if now.timeIntervalSince(r.updated) > 6 * 3600 {
                removeSession(id)
            }
        }
    }

    func removeSession(_ id: String) {
        for r in sessionRows(id) {
            if let resp = responders.removeValue(forKey: r.id) { resp(Data()) }
            rows[r.id] = nil
        }
        rows[id] = nil
        parentOrder.removeAll { $0 == id }
        lastToolUseId[id] = nil
    }

    // MARK: - Helpers

    @discardableResult
    private func ensureParent(_ p: Payload) -> String {
        let id = p.sessionId
        if var r = rows[id] {
            if p.pid > 0 { r.pid = p.pid }
            if r.cwd.isEmpty, !p.cwd.isEmpty {
                r.cwd = p.cwd
                r.title = Store.folderName(p.cwd)
            }
            r.updated = Date()
            rows[id] = r
        } else {
            rows[id] = Row(id: id, parentId: nil, sessionId: id, cwd: p.cwd,
                           title: Store.folderName(p.cwd), pid: p.pid)
            parentOrder.append(id)
        }
        update(id) { $0.source = p.source; $0.hostBundleId = p.hostBundleId }
        return id
    }

    /// Events from inside a subagent carry an agent_id; map it to that subagent's row.
    private func targetRow(for p: Payload, parent id: String) -> String {
        guard let aid = p.agentId else { return id }
        let kids = children(of: id)
        if let k = kids.first(where: { $0.agentId == aid }) { return k.id }
        if let k = kids.filter({ $0.agentId == nil && $0.state == .working })
            .sorted(by: { $0.started < $1.started }).last {
            update(k.id) { $0.agentId = aid }
            return k.id
        }
        return id
    }

    private func update(_ id: String, _ f: (inout Row) -> Void) {
        guard var r = rows[id] else { return }
        f(&r)
        r.updated = Date()
        rows[id] = r
    }

    private func clearPending(_ rowId: String) {
        if let r = responders.removeValue(forKey: rowId) { r(Data()) }
        update(rowId) {
            if $0.pending != nil {
                $0.pending = nil
                if $0.state == .needsYou { $0.state = .working }
            }
        }
    }

    private func clearPending(inSession id: String) {
        for r in sessionRows(id) where r.pending != nil || responders[r.id] != nil {
            clearPending(r.id)
        }
    }

    private func finish(_ id: String, ring shouldRing: Bool) {
        if let r = responders.removeValue(forKey: id) { r(Data()) }
        update(id) {
            $0.state = .done
            $0.pending = nil
            $0.isQuestion = false
            $0.finishedAt = Date()
        }
        if shouldRing { ring(.done, rowId: id) }
    }

    private func ring(_ kind: Alert, rowId: String, detail: String = "") {
        guard bellOn, let row = rows[rowId] else { return }
        let parent = rows[row.parentId ?? row.id] ?? row
        // Don't chime for a finish you're already looking at.
        if parent.source == "claude", kind == .done, let t = Focus.frontmostEditorTitle(), Focus.titleMatches(t, parent.title) { return }
        Alerts.shared.ring(kind, folder: parent.title, detail: detail, cwd: parent.cwd, source: parent.sourceLabel, sourceID: parent.source, hostBundleId: parent.hostBundleId)
    }

    static func folderName(_ cwd: String) -> String {
        cwd.isEmpty ? "claude" : (cwd as NSString).lastPathComponent
    }
}
