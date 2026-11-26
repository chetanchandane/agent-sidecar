import Foundation
import Network

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    /// Returns nil until the full request (headers + Content-Length body) has arrived.
    static func parse(_ data: Data) -> HTTPRequest? {
        guard let r = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<r.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            let key = l[..<i].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = r.upperBound
        guard data.endIndex - bodyStart >= length else { return nil }
        let body = Data(data[bodyStart..<(bodyStart + length)])
        return HTTPRequest(method: String(first[0]), path: String(first[1]), headers: headers, body: body)
    }
}

/// Tiny HTTP server bound to 127.0.0.1 only. hook.sh posts every Claude Code hook here.
final class HookServer {
    var onEvent: ((Payload) -> Void)?
    var onPermission: ((Payload, @escaping (Data) -> Void) -> Void)?
    var onFailure: ((Error) -> Void)?

    private let port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "claude-watcher.server")
    private let log = EventLog()

    init(port: UInt16) { self.port = port }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback),
                                                           port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: params)
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let err) = state { self?.onFailure?(err) }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        listener = l
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            guard let self else { c.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = HTTPRequest.parse(buf) {
                self.route(req, c)
                return
            }
            if complete || error != nil || buf.count > (8 << 20) {
                c.cancel()
                return
            }
            self.read(c, buf)
        }
    }

    private func route(_ req: HTTPRequest, _ c: NWConnection) {
        switch (req.method, req.path) {
        case ("GET", "/health"):
            send(c, Data("ok".utf8))
        case ("POST", "/event"):
            let p = Payload(headers: req.headers, body: req.body)
            log.append("\(p.event) pid=\(p.pid)", req.body)
            send(c, Data("{}".utf8))
            onEvent?(p)
        case ("POST", "/permission"):
            let p = Payload(headers: req.headers, body: req.body)
            log.append("\(p.event) pid=\(p.pid)", req.body)
            let lock = NSLock()
            var answered = false
            onPermission?(p) { [weak self] data in
                lock.lock()
                defer { lock.unlock() }
                guard !answered else { return }
                answered = true
                self?.send(c, data)
            }
        default:
            send(c, Data(), status: "404 Not Found")
        }
    }

    private func send(_ c: NWConnection, _ body: Data, status: String = "200 OK") {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}

/// Raw hook payloads, for checking real field names. Only written while ~/.claude-watcher/DEBUG exists.
final class EventLog {
    private let dir: URL
    private let url: URL
    private let flag: URL

    init() {
        dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude-watcher")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("events.log")
        flag = dir.appendingPathComponent("DEBUG")
    }

    func append(_ event: String, _ body: Data) {
        guard FileManager.default.fileExists(atPath: flag.path) else { return }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 5_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        var line = Data("\(ISO8601DateFormatter().string(from: Date())) \(event) ".utf8)
        line.append(body)
        line.append(Data("\n".utf8))
        if let fh = try? FileHandle(forWritingTo: url) {
            fh.seekToEndOfFile()
            fh.write(line)
            try? fh.close()
        } else {
            try? line.write(to: url)
        }
    }
}
