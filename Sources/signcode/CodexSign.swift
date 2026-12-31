import AppKit
import SignCodeCore

// Signing in the Codex desktop app. `$sign` starts it, Done ends it, and the
// text goes in the message box of the chat it was started from.
//
//  1. Codex runs `signcode codex-hook` for every prompt (plugin hook). Any prompt
//     but `$sign` passes untouched. `$sign` is stopped before it reaches the
//     model, and signing starts in a process of its own.
//  2. Until the person has approved the hook, `$sign` reaches the model
//     instead, which calls the `listen` tool (MCPServer.swift). Same result.

/// What one signing session gave.
struct Signed {
    var text = "", check = "", problem = "", needsKey = false
}

/// Signs once and waits for the end. `started` gets the session, to stop it.
func signOnce(started: (SessionClient) -> Void = { _ in }) -> Signed {
    var out = Signed(), last = Transcript(), notes: [String] = []
    let done = DispatchSemaphore(value: 0)
    guard let client = try? SessionClient() else { out.problem = "SignCode couldn't start."; return out }
    client.onEvent = { e in
        switch e {
        case .transcript(let t): last = t
        case .error(let code, let m, _): notes.append(m); if code == "no_api_key" { out.needsKey = true }
        case .ended: done.signal()
        default: break
        }
    }
    started(client)
    client.start()
    done.wait()
    // If it broke off, words that never settled are kept too, and need a check.
    out.text = last.final ? last.locked : [last.locked, last.tentative].filter { !$0.isEmpty }.joined(separator: " ")
    if out.text.isEmpty { out.problem = notes.last ?? "No signs were recognized." }
    else if last.unconfirmed || (!last.final && !last.tentative.isEmpty) { out.check = "The last words weren't confirmed. Please check them." }
    else if (last.confidence ?? 1) < 0.6 { out.check = "Sign-Speak wasn't sure about this. Please check it." }
    return out
}

enum CodexBox {
    /// Puts text in a chat's message box. If Codex can't be opened, the text is
    /// left on the clipboard rather than lost.
    static func place(_ text: String, chat: String?) -> Bool {
        #if DEBUG
        if let f = ProcessInfo.processInfo.environment["SIGNCODE_TEST_LINK_FILE"] {
            try? Codex.link(chat: chat, text: text)?.absoluteString.write(toFile: f, atomically: true, encoding: .utf8); return true
        }
        #endif
        var ok = false
        if let url = Codex.link(chat: chat, text: text), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Codex.bundleID) {
            let done = DispatchSemaphore(value: 0)
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, err in ok = err == nil; done.signal() }
            _ = done.wait(timeout: .now() + 10)
        }
        if !ok { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
        return ok
    }
}

/// Held for as long as someone is signing, so a second `$sign` means Done.
private enum Running {
    static let path: String = {
        #if DEBUG
        if let f = ProcessInfo.processInfo.environment["SIGNCODE_TEST_LINK_FILE"] { return f + ".lock" }
        #endif
        return NSTemporaryDirectory() + "dev.signcode.codex-sign"
    }()
    static func take() -> Bool {
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        // A hook looking at the lock holds it for an instant, so try a few times.
        guard (0..<5).contains(where: { if $0 > 0 { usleep(20_000) }; return flock(fd, LOCK_EX | LOCK_NB) == 0 }) else { close(fd); return false }
        ftruncate(fd, 0); _ = "\(getpid())".withCString { write(fd, $0, strlen($0)) }
        return true                 // kept open, and so locked, until this process ends
    }
    static func pid() -> pid_t? {
        let fd = open(path, O_RDWR | O_CLOEXEC); defer { if fd >= 0 { close(fd) } }
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) != 0 else { return nil }
        return (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { pid_t($0) }
    }
}

/// `signcode codex-hook`: Codex's UserPromptSubmit hook. JSON in, JSON out.
/// Anything unexpected lets the prompt through untouched.
func runCodexHook() -> Int32 {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let o = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any], o["agent_id"] == nil,
          let typed = (o["prompt"] as? String).flatMap(Codex.signCommand) else { return 0 }
    func answer(_ s: String) -> Int32 {
        let d = try? JSONSerialization.data(withJSONObject: ["decision": "block", "reason": s])
        print(String(decoding: d ?? Data(), as: UTF8.self)); return 0
    }
    if let pid = Running.pid() {
        kill(pid, SIGUSR1)
        return answer("Camera off. Your text will appear in the message box.")
    }
    guard isInsideCodexApp() else { return answer("In a terminal, press Ctrl+G to sign.") }
    let p = Process()
    p.executableURL = Bundle.main.executableURL?.resolvingSymlinksInPath()
    p.arguments = ["codex-sign", "--chat", o["session_id"] as? String ?? ""]
    let typedIn = Pipe()                                   // not in argv, where other programs could read it
    p.standardInput = typedIn; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return answer("SignCode couldn't start: \(error.localizedDescription)") }
    typedIn.fileHandleForWriting.write(Data(typed.utf8)); try? typedIn.fileHandleForWriting.close()
    return answer("Camera on. Sign, then click Done. Your words will appear in the message box.")
}

private func isInsideCodexApp() -> Bool {
    #if DEBUG
    if ProcessInfo.processInfo.environment["SIGNCODE_TEST_LINK_FILE"] != nil { return true }
    #endif
    var pid = getppid()
    for _ in 0..<12 where pid > 1 {
        if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == Codex.bundleID { return true }
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
        pid = info.kp_eproc.e_ppid
    }
    return false
}

/// `signcode codex-sign`: one session, started by the hook and outliving it.
func runCodexSign(chat: String?) -> Never {
    setsid()
    signal(SIGPIPE, SIG_IGN); signal(SIGUSR1, SIG_IGN); signal(SIGHUP, SIG_IGN)
    let typed = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    guard Running.take() else { exit(0) }
    let stop = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .global())
    DispatchQueue.global().async {
        let r = signOnce { c in stop.setEventHandler { c.send(.stop) }; stop.resume() }
        var say: (String, String)?
        if !r.text.isEmpty {
            let whole = typed.isEmpty ? r.text : typed + TextJoin.separator(before: Substring(typed), inserting: r.text) + r.text
            if !CodexBox.place(whole, chat: chat) { say = ("Your text is on the clipboard", "ChatGPT Codex couldn't be opened. Press Command-V in its message box.") }
            else if !r.check.isEmpty { say = ("Please check your text", r.check) }
        } else if r.needsKey { say = ("SignCode needs a Sign-Speak key", "Open SignCode to add it.") }
        else { say = ("Nothing to put in the message box", r.problem) }
        DispatchQueue.main.async {
            if let (title, detail) = say { tell(title, detail, offerSetup: r.needsKey) }
            exit(0)
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(stop) { app.run() }
    exit(0)
}

private func tell(_ title: String, _ detail: String, offerSetup: Bool) {
    #if DEBUG
    if let f = ProcessInfo.processInfo.environment["SIGNCODE_TEST_LINK_FILE"] { try? "\(title): \(detail)".write(toFile: f + ".said", atomically: true, encoding: .utf8); return }
    #endif
    let a = NSAlert()
    a.messageText = title; a.informativeText = detail
    a.addButton(withTitle: offerSetup ? "Open SignCode" : "OK")
    if offerSetup { a.addButton(withTitle: "Not now") }
    NSApp.activate(ignoringOtherApps: true)
    if a.runModal() == .alertFirstButtonReturn && offerSetup { openSetup() }
}
