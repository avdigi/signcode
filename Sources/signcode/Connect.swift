import AppKit
import SignCodeCore

/// Adds SignCode to Claude Code and Codex, or takes it out, with their own
/// plugin commands. The plugins ship inside SignCode.app; a copy goes in
/// ~/Library/Application Support/SignCode, so moving the app doesn't break them.
enum Host: String, CaseIterable {
    case claude, codex

    var name: String { self == .claude ? "Claude Code" : "ChatGPT Codex" }
    private var folder: String { rawValue + "-plugin" }
    private var copy: URL { Settings.directory.appendingPathComponent(folder) }
    var isConnected: Bool { FileManager.default.fileExists(atPath: copy.appendingPathComponent(".connected").path) }

    /// The program that manages its plugins.
    var tool: String? {
        let fm = FileManager.default, home = NSHomeDirectory(), env = ProcessInfo.processInfo.environment
        var found = [env[self == .claude ? "CLAUDE_BIN" : "CODEX_BIN"]].compactMap { $0 }
        switch self {
        case .claude:       // the desktop app brings its own, one folder per version
            let base = "\(home)/Library/Application Support/Claude/claude-code"
            let versions = ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for v in versions {
                for inner in [""] + ((try? fm.contentsOfDirectory(atPath: "\(base)/\(v)")) ?? []).map({ $0 + "/" }) {
                    found.append("\(base)/\(v)/\(inner)claude.app/Contents/MacOS/claude")
                }
            }
        case .codex:
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Codex.bundleID)?.path {
                found += ["\(app)/Contents/Resources/codex-cli/bin/codex", "\(app)/Contents/Resources/codex"]
            }
        }
        // Then one installed on its own, which may be older than the app's.
        found += (env["PATH"] ?? "").split(separator: ":").map { "\($0)/\(rawValue)" }
        found += ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local"].map { "\($0)/\(rawValue)" }
        return found.first { fm.isExecutableFile(atPath: $0) }
    }

    /// nil when it worked, otherwise what to tell the person.
    func connect() -> String? {
        guard let tool else { return "\(name) isn't on this Mac." }
        guard let source = SessionClient.appURL()?.appendingPathComponent("Contents/Resources/\(folder)"),
              FileManager.default.fileExists(atPath: source.path) else { return "SignCode.app is incomplete. Please install it again." }
        linkCommand()
        do {
            try FileManager.default.createDirectory(at: Settings.directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: source, to: copy)
        } catch { return error.localizedDescription }
        // Adding it again is an error in both, and harmless.
        run(tool, ["plugin", "marketplace", "add", copy.path])
        let r: (ok: Bool, said: String)
        switch self {
        case .claude:       // `update` moves an old install to this version; `install` adds it the first time
            run(tool, ["plugin", "marketplace", "update", "signcode"])
            let u = run(tool, ["plugin", "update", "signcode@signcode"])
            r = u.ok ? u : run(tool, ["plugin", "install", "signcode@signcode"])
        case .codex: r = run(tool, ["plugin", "add", "signcode@signcode"])
        }
        guard r.ok else { return "\(name) didn't accept it: \(r.said.suffix(300))" }
        FileManager.default.createFile(atPath: copy.appendingPathComponent(".connected").path, contents: nil)
        return nil
    }

    func disconnect() {
        if let tool {
            run(tool, ["plugin", self == .claude ? "uninstall" : "remove", "signcode@signcode"])
            run(tool, ["plugin", "marketplace", "remove", "signcode"])
        }
        try? FileManager.default.removeItem(at: copy)
    }

    @discardableResult private func run(_ tool: String, _ args: [String]) -> (ok: Bool, said: String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = out
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: limit)
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit(); limit.cancel()
        return (p.terminationStatus == 0, said.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// ~/.local/bin/signcode, which both plugins start.
func linkCommand() {
    guard let app = SessionClient.appURL() else { return }
    let bin = NSHomeDirectory() + "/.local/bin", fm = FileManager.default
    try? fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
    for n in ["signcode", "signcode-edit"] {
        let link = "\(bin)/\(n)"
        // Replace only our own link, never a program someone else put there.
        if (try? fm.destinationOfSymbolicLink(atPath: link)) != nil { try? fm.removeItem(atPath: link) }
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: app.path + "/Contents/MacOS/signcode")
    }
}

func runConnect(_ names: [String], connect: Bool) -> Int32 {
    let hosts = names.isEmpty ? Host.allCases.filter { !connect || $0.tool != nil } : names.compactMap(Host.init(rawValue:))
    guard hosts.count == (names.isEmpty ? hosts.count : names.count) else { printError("usage: signcode connect|disconnect [claude|codex]"); return 64 }
    if hosts.isEmpty { print("Neither Claude Code nor ChatGPT Codex is on this Mac."); return 1 }
    var failed = false
    for h in hosts {
        if !connect { h.disconnect(); print("\(h.name): removed."); continue }
        if let problem = h.connect() { failed = true; print("\(h.name): \(problem)") } else { print("\(h.name): connected. \(h.next)") }
    }
    return failed ? 1 : 0
}

extension Host {
    /// What the person does next.
    var next: String {
        self == .claude ? "Open a new chat and click the hands button beside the message box."
                        : "Restart ChatGPT Codex, choose Review hooks and approve SignCode, then type $sign in a new chat."
    }
}
