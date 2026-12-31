import Foundation

// The Sign-Speak /v1 adapter: the only file that knows its endpoints and field
// names (docs.sign-speak.com: openapi.json, asyncapi.json; checked 2026-12-17).
// Another provider would supply its own client and map to the same events.

public struct SignSpeakConfig: Equatable {
    public var model = "iris.5.view"
    /// Lighter model for the words still being worked out.
    public var interimModel: String? = "iris.5.glimpse"
    /// Lock phrases while signing (preview: Sign-Speak-Beta: slr-continuous).
    public var continuous = true
    public var eagerness: String?
    public var fps = 30
    public init() {}

    var betaHeader: String? { continuous ? "slr-continuous" : nil }

    public func clientSecretBody(expiresAfter: Int = 60) -> [String: Any] {
        var slr: [String: Any] = ["model": model, "fps": fps]
        if let interimModel { slr["interim"] = ["model": interimModel] }
        if continuous { slr["continuous"] = true; if let eagerness { slr["eagerness"] = eagerness } }
        return ["expires_after_seconds": expiresAfter, "session": ["modalities": ["slr"], "slr": slr]]
    }
}

/// What's needed to open one realtime call. The camera page never sees `bearer`.
public struct CallTicket {
    public var callsURL: URL
    public var bearer: String
    public var iceServersJSON: String
}

public struct ProviderError: Error, CustomStringConvertible {
    public var code: String
    public var message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var description: String { "\(code): \(message)" }

    public static func from(body: Data?, status: Int) -> ProviderError {
        let o = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let e = o?["error"] as? [String: Any]
        return ProviderError(code: e?["code"] as? String ?? "http_\(status)",
                             message: Credentials.redact(e?["message"] as? String ?? "Sign-Speak answered HTTP \(status)."))
    }
}

public final class SignSpeakClient {
    public static let baseURL = URL(string: "https://api.sign-speak.com/v1")!
    let apiKey: String
    let config: SignSpeakConfig
    public init(apiKey: String, config: SignSpeakConfig) { self.apiKey = apiKey; self.config = config }

    func send(_ path: String, json: Any? = nil, beta: String? = nil) async throws -> [String: Any] {
        var r = URLRequest(url: Self.baseURL.appendingPathComponent(path), timeoutInterval: 20)
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        r.setValue("SignCode/0.3", forHTTPHeaderField: "User-Agent")
        if let beta { r.setValue(beta, forHTTPHeaderField: "Sign-Speak-Beta") }
        if let json {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await URLSession.shared.data(for: r) }
        catch { throw ProviderError(code: "network", message: error.localizedDescription) }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError.from(body: data, status: status) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Exchanges the secret key for a secret that opens exactly one call.
    public func ticket() async throws -> CallTicket {
        let o = try await send("realtime/client_secrets", json: config.clientSecretBody(), beta: config.betaHeader)
        guard let v = (o["client_secret"] as? [String: Any])?["value"] as? String else {
            throw ProviderError(code: "unexpected_response", message: "Sign-Speak returned no client secret.")
        }
        let ice = (try? JSONSerialization.data(withJSONObject: o["ice_servers"] ?? [])) ?? Data("[]".utf8)
        return CallTicket(callsURL: Self.baseURL.appendingPathComponent("realtime/calls"), bearer: v,
                          iceServersJSON: String(decoding: ice, as: UTF8.self))
    }

    public func recognitionModels() async throws -> [String] {
        (try await send("models")["data"] as? [[String: Any]] ?? [])
            .filter { ($0["modality"] as? String) == "slr" }.compactMap { $0["id"] as? String }
    }

    public static let dataChannel = "sign-speak-events"
    /// Includes up to a second of frames from just before, so the first sign
    /// isn't clipped when someone starts right away.
    public static func startEvent(fps: Int) -> String { "{\"type\":\"slr.start\",\"preroll_frames\":\(fps)}" }
    public static let stopEvent = "{\"type\":\"slr.stop\"}"
}

/// A realtime event, decoded. Unknown ones are `.other`: the API adds event
/// types without notice.
public enum SignSpeakEvent: Equatable {
    case waiting(position: Int?)
    case admitted
    case delta(item: String, segments: [Segment])
    case done(item: String, text: String, segments: [Segment], confidence: Double?)
    case error(code: String, message: String, fatal: Bool)
    case ended(reason: String)
    case other

    public init(json: String) {
        guard let o = JSON.object(json), let type = o["type"] as? String else { self = .other; return }
        let segments = (o["segments"] as? [[String: Any]] ?? []).map {
            Segment(id: $0["id"] as? String ?? "", text: $0["text"] as? String ?? "",
                    status: ($0["status"] as? String).flatMap(Segment.Status.init(rawValue:)))
        }
        let item = o["item_id"] as? String ?? ""
        switch type {
        case "session.waiting": self = .waiting(position: o["queue_position"] as? Int)
        case "session.admitted": self = .admitted
        case "slr.transcript.delta": self = .delta(item: item, segments: segments)
        case "slr.transcript.done":
            self = .done(item: item, text: o["text"] as? String ?? "", segments: segments, confidence: o["confidence"] as? Double)
        case "error":
            let e = o["error"] as? [String: Any]
            self = .error(code: e?["code"] as? String ?? "provider_error",
                          message: Credentials.redact(e?["message"] as? String ?? ""), fatal: o["fatal"] as? Bool ?? false)
        case "session.ended": self = .ended(reason: o["reason"] as? String ?? "unknown")
        default: self = .other
        }
    }
}
