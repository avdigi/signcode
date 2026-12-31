import Foundation
import SignCodeCore

let version = "0.4.2"
let usage = """
signcode \(version): sign to Claude Code and ChatGPT Codex in American Sign Language

  signcode setup                   open the setup window
  signcode connect [claude|codex]  add SignCode to them (both, if you name none)
  signcode disconnect [claude|codex]
  signcode auth set|status|delete
  signcode doctor                  check the key, model, camera and install

Used by Claude Code and ChatGPT Codex:
  signcode session                 one signing session (JSON lines; docs/PROTOCOL.md)
  signcode codex-hook, mcp         signing in the ChatGPT Codex app
  signcode edit FILE               signing in the ChatGPT Codex terminal app (Ctrl+G)

Video goes to Sign-Speak only while the camera is on.
"""

var args = Array(CommandLine.arguments.dropFirst())
if URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "signcode-edit" { args.insert("edit", at: 0) }
func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }

// Opened from Finder or the Dock: show setup.
if args.isEmpty && getppid() == 1 && Bundle.main.bundleURL.pathExtension == "app" { args = ["setup-window"] }

switch args.first {
case "agent":
    guard let e = option("--events"), let c = option("--commands") else { exit(64) }
    runAgent(events: e, commands: c, startedAt: option("--started").flatMap(Double.init) ?? Date().timeIntervalSince1970 * 1000)
case "session": runSession()
case "setup": openSetup()
case "setup-window": runSetupWindow()
case "connect": exit(runConnect(Array(args.dropFirst()), connect: true))
case "disconnect": exit(runConnect(Array(args.dropFirst()), connect: false))
case "codex-hook": exit(runCodexHook())
case "codex-sign": runCodexSign(chat: option("--chat"))
case "mcp": runMCPServer()
case "edit": exit(runEdit(arguments: Array(args.dropFirst())))
case "auth": exit(runAuth(Array(args.dropFirst())))
case "doctor": exit(runDoctor())
case "version", "--version": print(version)
default:
    print(usage)
    exit(args.isEmpty || ["help", "--help", "-h"].contains(args[0]) ? 0 : 64)
}
