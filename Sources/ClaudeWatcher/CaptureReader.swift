import Foundation

/// Follows existing capture hooks without changing their stdout or approval behavior.
/// Start at EOF so old diagnostic sessions never reappear as live agents.
final class CaptureReader {
    private struct Cursor {
        var offset: UInt64 = 0
        var inode: UInt64 = 0
        var pending = Data()
    }
    private var cursors: [String: Cursor] = [:]
    private let directory: URL
    var onEvent: ((Payload) -> Void)?

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude-watcher/captures")) {
        self.directory = directory
        for source in ["codex", "antigravity"] {
            let attributes = try? FileManager.default.attributesOfItem(atPath: path(source).path)
            cursors[source] = Cursor(offset: (attributes?[.size] as? NSNumber)?.uint64Value ?? 0,
                                     inode: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)
        }
    }

    private func path(_ source: String) -> URL { directory.appendingPathComponent(source + ".jsonl") }

    func poll() {
        for source in ["codex", "antigravity"] {
            let url = path(source)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            var cursor = cursors[source] ?? Cursor()
            if inode != cursor.inode || size < cursor.offset { cursor = Cursor(inode: inode) }
            do {
                try handle.seek(toOffset: cursor.offset)
                // Bound each tick so a burst of tool output cannot monopolize the UI.
                let data = try handle.read(upToCount: 1_048_576) ?? Data()
                cursor.offset += UInt64(data.count)
                cursor.pending.append(data)
                while let newline = cursor.pending.firstIndex(of: 10) {
                    let line = cursor.pending.prefix(upTo: newline)
                    if let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                       record["source"] as? String == source,
                       let raw = record["raw_json"] as? [String: Any],
                       let body = try? JSONSerialization.data(withJSONObject: raw) {
                        var headers = ["x-watcher-source": source,
                                       "x-hook-event": record["event"] as? String ?? "Unknown",
                                       "x-claude-pid": String(record["cli_pid"] as? Int ?? 0)]
                        if let host = record["host_app"] as? [String: Any], let bundle = host["bundle_id"] as? String {
                            headers["x-host-bundle-id"] = bundle
                        }
                        onEvent?(Payload(headers: headers, body: body))
                    }
                    cursor.pending.removeSubrange(...newline)
                }
                cursors[source] = cursor
            } catch { continue }
        }
    }
}
