import AVFoundation
import Foundation
import SignCodeCore

func runAuth(_ a: [String]) -> Int32 {
    switch a.first {
    case "set":
        // `security` reads the value from the terminal itself (hidden input).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["add-generic-password", "-U", "-s", Credentials.service, "-a", Credentials.account,
                       "-l", "SignCode: Sign-Speak API key", "-w"]
        try? p.run(); p.waitUntilExit()
        print(p.terminationStatus == 0 ? "Stored in the login Keychain." : "Not stored.")
        return p.terminationStatus
    case "status":
        guard let k = Credentials.readAPIKey() else { print("No key stored."); return 1 }
        print("Key stored (\(k.prefix(7))…, \(k.count) chars).")
        return 0
    case "delete":
        print(Credentials.deleteAPIKey() ? "Deleted." : "No key to delete.")
        return 0
    default:
        print("usage: signcode auth set|status|delete"); return 64
    }
}

func runDoctor() -> Int32 {
    var ok = true
    func line(_ good: Bool, _ s: String) { print((good ? "✓ " : "✗ ") + s); if !good { ok = false } }
    let settings = Settings.load()
    line(SessionClient.appURL() != nil, "SignCode.app: \(SessionClient.appURL()?.path ?? "not found")")
    let cams = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external],
                                                mediaType: .video, position: .unspecified).devices
    line(!cams.isEmpty, "Camera: \(cams.map(\.localizedName).joined(separator: ", ").ifEmpty("none found"))")
    print("  Camera permission is asked for by SignCode.app on first use (status for SignCode.app is shown in System Settings → Privacy & Security → Camera).")
    guard let key = Credentials.readAPIKey() else {
        line(false, "Sign-Speak key: missing (signcode auth set)"); return 1
    }
    line(key.hasPrefix("s8k_sk_"), "Sign-Speak key: present (\(key.hasPrefix("s8k_sk_") ? "secret key" : "unexpected type: /v1 needs s8k_sk_"))")
    let sem = DispatchSemaphore(value: 0)
    var models: [String] = []; var err: String?
    Task {
        do { models = try await SignSpeakClient(apiKey: key, config: settings.signSpeak).recognitionModels() }
        catch { err = Credentials.redact("\(error)") }
        sem.signal()
    }
    sem.wait()
    if let err { line(false, "Sign-Speak API: \(err)") }
    else {
        line(models.contains(settings.signSpeak.model), "Model \(settings.signSpeak.model) available (\(models.count) SLR models)")
    }
    print("  Video: \(settings.signSpeak.fps) fps, up to \(settings.maxVideoKbps) kbps. Final text wait: \(settings.finishTimeoutMs / 1000) s. Debug log: \(settings.debugEvents ? "ON (\(DebugLog.directory.path))" : "off")")
    print("  Privacy: video goes to Sign-Speak only while signing; their terms allow training on it. See docs/PRIVACY.md.")
    return ok ? 0 : 1
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }
