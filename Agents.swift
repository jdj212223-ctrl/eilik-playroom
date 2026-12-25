// Lets other programs on this Mac (the Minecraft mod, AI agents) control Eilik through the app.
// Off until the user turns it on. Requests become a face, words, move or sound chosen from the app's own lists,
// so everything still goes through the same motor limits. Robot commands can't be sent from here.
import Foundation
import Network

let agentPort: UInt16 = 47831

final class AgentServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "eilik.agents")
    /// Answers one request with a JSON text. Called on the main thread.
    var handle: ((_ path: String, _ body: String, _ reply: @escaping (String) -> Void) -> Void)?
    var onState: ((Bool, String) -> Void)?

    func start(port: UInt16 = agentPort) {
        guard listener == nil else { return }
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)   // this Mac only
        p.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: p) else { onState?(false, "Couldn't start the connection."); return }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.stateUpdateHandler = { [weak self] s in
            switch s {
            case .ready: self?.onState?(true, "")
            case .failed: self?.listener = nil; self?.onState?(false, "Another program is using port \(port).")
            default: break
            }
        }
        listener = l
        l.start(queue: queue)
    }

    func stop() { listener?.cancel(); listener = nil }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { c.cancel() }
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ got: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, err in
            guard let self else { return c.cancel() }
            let all = got + (d ?? Data())
            guard err == nil, all.count <= 65536 else { return c.cancel() }
            guard let cut = all.range(of: Data("\r\n\r\n".utf8)) else { return end ? c.cancel() : self.read(c, all) }
            let lines = String(decoding: all[..<cut.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            var head: [String: String] = [:]
            for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { head[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
            let want = Int(head["content-length"] ?? "0") ?? 0, body = all[cut.upperBound...]
            guard (0...60000).contains(want) else { return c.cancel() }
            guard body.count >= want else { return end ? c.cancel() : self.read(c, all) }
            self.answer(c, lines.first ?? "", head, String(decoding: body.prefix(want), as: UTF8.self))
        }
    }

    private func answer(_ c: NWConnection, _ first: String, _ head: [String: String], _ body: String) {
        func send(_ code: String, _ json: String) {
            let d = Data(json.utf8)
            let h = "HTTP/1.1 \(code)\r\nContent-Type: application/json\r\nContent-Length: \(d.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data(h.utf8) + d, completion: .contentProcessed { _ in c.cancel() })
        }
        let part = first.split(separator: " ").map(String.init)
        guard part.count == 3 else { return send("400 Bad Request", #"{"error":"bad request"}"#) }
        // Web pages must not reach Eilik: browsers send Origin, and a rebound name shows up in Host.
        let host = head["host"]?.components(separatedBy: ":").first ?? ""
        guard head["origin"] == nil, head["sec-fetch-site"] == nil, ["127.0.0.1", "localhost"].contains(host) else {
            return send("403 Forbidden", #"{"error":"web pages can't control Eilik"}"#)
        }
        switch (part[0], part[1]) {
        case ("GET", "/v1/status"), ("POST", "/v1/stop"): break
        case ("POST", "/v1/act"):
            guard head["content-type"]?.hasPrefix("application/json") == true else { return send("415 Unsupported Media Type", #"{"error":"send application/json"}"#) }
        default: return send("404 Not Found", #"{"error":"use GET /v1/status, POST /v1/act or POST /v1/stop"}"#)
        }
        DispatchQueue.main.async {
            guard let handle = self.handle else { return self.queue.async { send("503 Service Unavailable", #"{"error":"not ready"}"#) } }
            handle(part[1], body) { json in self.queue.async { send(json.contains("\"error\"") ? "400 Bad Request" : "200 OK", json) } }
        }
    }
}

// MARK: - MCP: how Claude, Codex and other agents talk to the app

/// Run as `EilikPlayroom --mcp`. Reads one JSON message per line and passes tool calls to the open app.
func runMCP(port: UInt16 = agentPort) -> Never {
    func call(_ path: String, _ body: [String: Any]?) -> (String, Bool) {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!, timeoutInterval: 8)
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        var out = ("Eilik Playroom isn't reachable. Ask the user to open it and turn on \"Let Minecraft and AI apps control Eilik\" in the Agents tab.", true)
        let done = DispatchSemaphore(value: 0)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        URLSession(configuration: cfg).dataTask(with: r) { d, resp, _ in
            if let d, let h = resp as? HTTPURLResponse { out = (String(decoding: d, as: UTF8.self), h.statusCode != 200) }
            done.signal()
        }.resume()
        done.wait()
        return out
    }
    func reply(_ id: Any, _ key: String, _ value: Any) {
        guard let d = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, key: value]) else { return }
        FileHandle.standardOutput.write(d + Data("\n".utf8))
    }
    let names = { (s: String) in ["type": "string", "description": s] as [String: Any] }
    let joint: [String: Any] = ["type": "number", "minimum": -1, "maximum": 1]
    let act: [String: Any] = ["type": "object", "properties": [
        "eyes": names("Eye style, for example happy, sad, angry, scared, love, star, sleepy. eilik_status lists them all."),
        "mouth": names("Mouth style, for example smile, open, frown, wobble, o, none."),
        "extra": names("Extra on the face, for example glasses, blush, tear, zzz, none."),
        "words": names("Text to show instead of a face, up to 60 characters. Long text scrolls."),
        "drawing": ["type": "array", "items": ["type": "string"], "description": "Your own picture instead of a face: up to 64 rows of up to 128 characters, # for lit and . for dark. 32 by 16 works well."],
        "move": names("How the body moves, for example wave, dance, cheer, panic, no, look, hug, shy, wiggle, still."),
        "pose": ["type": "object", "description": "Hold a pose instead of a move. Arms: -1 down, 1 up. Body and head: -1 to 1, turning.", "properties": ["left_arm": joint, "right_arm": joint, "body": joint, "head": joint]],
        "sound": names("Sound effect from the Mac, for example hello, giggle, tada, grumpy, sad, scream, meow, boing."),
        "speed": ["type": "number", "minimum": 0.4, "maximum": 1.8],
        "seconds": ["type": "number", "minimum": 1, "maximum": 60, "description": "How long before Eilik goes back to its own mood. Default 5."]
    ]]
    let tools: [[String: Any]] = [
        ["name": "eilik_status", "description": "Check whether the Eilik desk robot is connected, and list every eye, mouth, extra, move and sound it knows.", "inputSchema": ["type": "object", "properties": [:] as [String: Any]]],
        ["name": "eilik_act", "description": "Make the user's Eilik desk robot show a face, words or drawing, move, and make a sound. Give any mix of fields.", "inputSchema": act],
        ["name": "eilik_stop", "description": "Stop, and let Eilik go back to its own mood.", "inputSchema": ["type": "object", "properties": [:] as [String: Any]]]
    ]
    while let line = readLine() {
        guard let m = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let method = m["method"] as? String else { continue }
        guard let id = m["id"], !(id is NSNull) else { continue }       // notifications need no answer
        let p = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            reply(id, "result", ["protocolVersion": p["protocolVersion"] as? String ?? "2025-06-18", "capabilities": ["tools": [:] as [String: Any]],
                                 "serverInfo": ["name": "eilik-playroom", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
                                 "instructions": "Controls a small Eilik desk robot next to the user, through the Eilik Playroom app."])
        case "ping": reply(id, "result", [:] as [String: Any])
        case "tools/list": reply(id, "result", ["tools": tools])
        case "tools/call":
            let r: (String, Bool)
            switch p["name"] as? String {
            case "eilik_status": r = call("/v1/status", nil)
            case "eilik_act":
                var a = p["arguments"] as? [String: Any] ?? [:]
                a["from"] = "AI agent"
                r = call("/v1/act", a)
            case "eilik_stop": r = call("/v1/stop", [:])
            default: r = ("Unknown tool", true)
            }
            reply(id, "result", ["content": [["type": "text", "text": r.0]], "isError": r.1])
        default: reply(id, "error", ["code": -32601, "message": "Method not found"])
        }
    }
    exit(0)
}
