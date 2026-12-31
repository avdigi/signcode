import Foundation
import SignCodeCore

/// `signcode mcp`: a small MCP server (JSON-RPC 2.0, one message per line) with
/// one tool, `listen`. It's the way in when Codex's hook hasn't been approved
/// (CodexSign.swift). The signed text goes to the person's message box; the
/// model is told only that it's there.
func runMCPServer() -> Never {
    signal(SIGPIPE, SIG_IGN)
    let out = LineWriter(fd: STDOUT_FILENO)
    let lock = NSLock()
    func reply(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return }
        lock.lock(); out.write(String(decoding: d, as: UTF8.self)); lock.unlock()
    }
    var active: SessionClient?, busy = false, canceled = false
    let activeLock = NSLock()

    let tool: [String: Any] = [
        "name": "listen",
        "title": "Sign a message (ASL)",
        "description": """
        Turns on the camera so the person can sign in American Sign Language. Returns when they click Done. \
        Their words go into their own message box, for them to check and send. They are not returned here. \
        Only call this when the person asked to sign (the sign skill).
        """,
        "inputSchema": ["type": "object", "properties": [:] as [String: Any], "additionalProperties": false],
        "annotations": ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": false, "openWorldHint": true],
    ]

    func result(_ id: Any, text: String, error: Bool = false) {
        reply(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]], "isError": error]])
    }

    func listen(id: Any, chat: String?) {
        activeLock.lock()
        if busy { activeLock.unlock(); return result(id, text: "The camera is already on. The person can click Done to finish.", error: true) }
        busy = true; activeLock.unlock()
        let r = signOnce { c in
            activeLock.lock(); active = c; let late = canceled; activeLock.unlock()
            if late { c.send(.cancel) }
        }
        activeLock.lock(); active = nil; busy = false; let dropped = canceled; canceled = false; activeLock.unlock()
        if dropped { return }                              // nobody is waiting for an answer
        if r.text.isEmpty {
            let fix = r.needsKey ? " They can add the key by opening the SignCode app in their Applications folder." : ""
            return result(id, text: "Nothing was signed. Tell the person in one short line: \(r.problem)\(fix)", error: r.needsKey)
        }
        let placed = CodexBox.place(r.text, chat: chat)
        let line = placed ? "Your words are in the message box. Check them, then send." : "Your words are on the clipboard. Press Command-V in the message box, check them, then send."
        result(id, text: "Done. The person's words were given to them, not to you, and have not been sent. Reply with only this line, then end your turn: \(line)\(r.check.isEmpty ? "" : " " + r.check)")
    }

    readLines(fd: STDIN_FILENO) { line in
        guard let line else {   // host closed: release the camera
            activeLock.lock(); canceled = busy; let a = active; activeLock.unlock()
            a?.send(.cancel)
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { exit(0) }
            return
        }
        guard let data = line.data(using: .utf8),
              let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let method = msg["method"] as? String else { return }
        let id = msg["id"]
        switch method {
        case "initialize":
            let asked = (msg["params"] as? [String: Any])?["protocolVersion"] as? String ?? "2025-06-18"
            reply(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": [
                "protocolVersion": asked,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "signcode", "version": version],
                "instructions": "ASL input: call `listen` when the person wants to sign their message.",
            ]])
        case "ping":
            reply(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": [:] as [String: Any]])
        case "tools/list":
            reply(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": ["tools": [tool]]])
        case "tools/call":
            guard let id else { return }
            let params = msg["params"] as? [String: Any]
            let name = params?["name"] as? String, chat = Codex.chat(inMeta: params?["_meta"] as? [String: Any])
            guard name == "listen" else {
                return reply(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool"]])
            }
            DispatchQueue.global().async { listen(id: id, chat: chat) }
        case "notifications/cancelled":
            // The host stopped waiting (Esc, interrupt): turn the camera off.
            activeLock.lock(); canceled = busy; let a = active; activeLock.unlock()
            a?.send(.cancel)
        default:
            if let id { reply(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]]) }
        }
    }
    dispatchMain()
}
