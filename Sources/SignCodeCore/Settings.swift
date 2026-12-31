import Foundation

/// The Sign-Speak key lives only in the login Keychain, read through Apple's
/// `security` tool. It is never logged, written to disk, or passed in argv.
public enum Credentials {
    public static let service = "dev.signcode.sign-speak"
    /// From when the project was called SignCode. Still read so old keys keep working.
    public static let legacyService = "dev.aslcode.sign-speak"
    public static let account = "api-key"

    public static func readAPIKey() -> String? {
        for s in [service, legacyService] {
            let (status, out) = security(["find-generic-password", "-s", s, "-a", account, "-w"])
            let key = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 && !key.isEmpty { return key }
        }
        return nil
    }

    /// Saves a key typed into the setup window. It goes to `security` on its
    /// standard input, never in argv, where other programs could read it.
    public static func saveAPIKey(_ key: String) -> Bool {
        guard looksRight(key) else { return false }
        let p = Process(), i = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]; p.standardInput = i
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        i.fileHandleForWriting.write(Data("add-generic-password -U -s \(service) -a \(account) -l \"SignCode: Sign-Speak API key\" -w \(key)\n".utf8))
        try? i.fileHandleForWriting.close()
        p.waitUntilExit()
        return readAPIKey() == key
    }
    /// A Sign-Speak secret key. Also what makes it safe to put in the line above.
    public static func looksRight(_ key: String) -> Bool {
        key.range(of: #"^s8k_sk_[A-Za-z0-9_\-]{8,}$"#, options: .regularExpression) != nil
    }

    public static func deleteAPIKey() -> Bool {
        [service, legacyService].map { security(["delete-generic-password", "-s", $0, "-a", account]).0 == 0 }.contains(true)
    }

    private static func security(_ args: [String]) -> (Int32, String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }

    /// Masks anything key-shaped in text that might be shown or logged.
    public static func redact(_ s: String) -> String {
        s.replacingOccurrences(of: #"s8k_(sk|pk|cs|admin)_[A-Za-z0-9_\-]+"#, with: "s8k_$1_<redacted>", options: .regularExpression)
    }
}

/// ~/Library/Application Support/SignCode/config.json. Every field is optional;
/// unknown or out-of-range values are ignored.
public struct Settings: Equatable {
    public var signSpeak = SignSpeakConfig()
    public var showPreview = true
    /// WebRTC's own default left fast hands blurry (about 300 kbps measured).
    public var maxVideoKbps = 1500
    /// Turn the camera off after this long with nothing recognized.
    public var idleStopMs = 60_000
    /// How long to wait for the final text once the camera is off.
    public var finishTimeoutMs = 45_000
    /// Write Sign-Speak's events (text, never video) to ~/Library/Logs/SignCode.
    public var debugEvents = false

    public static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SignCode", isDirectory: true)
    public static var configURL: URL { directory.appendingPathComponent("config.json") }

    public init() {}

    public static func load() -> Settings {
        (try? String(contentsOf: configURL, encoding: .utf8)).map(Settings.init(json:)) ?? Settings()
    }

    public init(json: String) {
        guard let o = JSON.object(json) else { return }
        func int(_ k: String, _ r: ClosedRange<Int>) -> Int? { (o[k] as? Int).flatMap { r.contains($0) ? $0 : nil } }
        if let v = o["model"] as? String { signSpeak.model = v }
        if o.keys.contains("interim_model") { signSpeak.interimModel = o["interim_model"] as? String }
        if let v = o["continuous"] as? Bool { signSpeak.continuous = v }
        if let v = o["eagerness"] as? String, ["eager", "balanced", "patient"].contains(v) { signSpeak.eagerness = v }
        if let v = o["fps"] as? Int, v == 15 || v == 30 { signSpeak.fps = v }
        if let v = o["show_preview"] as? Bool { showPreview = v }
        if let v = int("max_video_kbps", 250...4000) { maxVideoKbps = v }
        if let v = int("idle_stop_ms", 10_000...3_600_000) { idleStopMs = v }
        if let v = int("finish_timeout_ms", 3_000...180_000) { finishTimeoutMs = v }
        if let v = o["debug_events"] as? Bool { debugEvents = v }
    }
}
