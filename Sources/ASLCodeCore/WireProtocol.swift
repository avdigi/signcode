import Foundation

/// Everything recognized so far in a session. Hosts get the *whole* transcript
/// every time it changes, never fragments, so a missed or repeated message
/// can't lose or duplicate words: showing the latest one is always correct.
public struct Transcript: Equatable {
    /// Text Sign-Speak has settled on, verbatim.
    public var locked = ""
    /// What it currently reads after that. May change completely.
    public var tentative = ""
    /// Words in `locked` it kept changing its mind about (our estimate:
    /// Sign-Speak scores utterances, not words).
    public var uncertain: [String] = []
    /// Nothing more is coming.
    public var final = false
    /// The final text never arrived, so the last tentative reading was kept
    /// rather than thrown away. Worth a second look.
    public var unconfirmed = false
    /// Sign-Speak's relative score for the last finished utterance.
    public var confidence: Double?

    public init(locked: String = "", tentative: String = "", uncertain: [String] = [],
                final: Bool = false, unconfirmed: Bool = false, confidence: Double? = nil) {
        self.locked = locked; self.tentative = tentative; self.uncertain = uncertain
        self.final = final; self.unconfirmed = unconfirmed; self.confidence = confidence
    }
}

public enum SessionState: String, Equatable {
    case connecting   // agent starting, camera opening, call being set up
    case waiting      // Sign-Speak's waiting room
    case signing      // camera on, recognition running
    case finishing    // camera off, waiting for the final text
}

/// Engine → host, one JSON object per line. Provider-neutral.
public enum EngineEvent: Equatable {
    case state(SessionState, detail: String? = nil)
    case transcript(Transcript)
    case error(code: String, message: String, fatal: Bool)
    case metric(name: String, ms: Int)
    /// Last event. The camera is already off.
    case ended(reason: String)

    public func jsonLine() -> String {
        var o: [String: Any]
        switch self {
        case let .state(s, detail):
            o = ["type": "state", "state": s.rawValue]
            if let detail { o["detail"] = detail }
        case let .transcript(t):
            o = ["type": "transcript", "locked": t.locked, "tentative": t.tentative,
                 "uncertain": t.uncertain, "final": t.final, "unconfirmed": t.unconfirmed]
            if let c = t.confidence { o["confidence"] = c }
        case let .error(code, message, fatal):
            o = ["type": "error", "code": code, "message": message, "fatal": fatal]
        case let .metric(name, ms): o = ["type": "metric", "name": name, "ms": ms]
        case let .ended(reason): o = ["type": "ended", "reason": reason]
        }
        o["v"] = 2
        let d = try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: d, as: UTF8.self)
    }

    public static func parse(line: String) -> EngineEvent? {
        guard let o = JSON.object(line), let type = o["type"] as? String else { return nil }
        switch type {
        case "state":
            guard let s = (o["state"] as? String).flatMap(SessionState.init(rawValue:)) else { return nil }
            return .state(s, detail: o["detail"] as? String)
        case "transcript":
            return .transcript(Transcript(
                locked: o["locked"] as? String ?? "", tentative: o["tentative"] as? String ?? "",
                uncertain: o["uncertain"] as? [String] ?? [], final: o["final"] as? Bool ?? false,
                unconfirmed: o["unconfirmed"] as? Bool ?? false, confidence: o["confidence"] as? Double))
        case "error":
            return .error(code: o["code"] as? String ?? "unknown", message: o["message"] as? String ?? "",
                          fatal: o["fatal"] as? Bool ?? false)
        case "metric": return .metric(name: o["name"] as? String ?? "", ms: o["ms"] as? Int ?? 0)
        case "ended": return .ended(reason: o["reason"] as? String ?? "unknown")
        default: return nil
        }
    }
}

/// Host → engine.
public enum HostCommand: String {
    /// Finished signing: camera off now, deliver the final text, then end.
    case stop
    /// Forget it: camera off, end immediately.
    case cancel

    public func jsonLine() -> String { "{\"type\":\"\(rawValue)\",\"v\":2}" }

    public static func parse(line: String) -> HostCommand? {
        if let type = JSON.object(line)?["type"] as? String { return HostCommand(rawValue: type) }
        return HostCommand(rawValue: line.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum JSON {
    static func object(_ s: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }
}

/// Splits a byte stream into lines; holds the partial tail between chunks.
public struct LineBuffer {
    private var pending = Data()
    public init() {}
    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<nl], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            pending.removeSubrange(pending.startIndex...nl)
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }
}

/// The single space hosts put between existing text and signed text.
public enum TextJoin {
    public static func separator(before existing: Substring, inserting text: String) -> String {
        guard let last = existing.last, let first = text.first else { return "" }
        if last.isWhitespace || "([{\"'`/".contains(last) || ".,;:!?)]}".contains(first) { return "" }
        return " "
    }
}
