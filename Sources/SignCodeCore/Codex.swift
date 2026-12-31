import Foundation

/// What the Codex desktop app and SignCode say to each other. No I/O here.
public enum Codex {
    public static let bundleID = "com.openai.codex"

    /// If a prompt is the sign command, whatever else was typed with it ("" if
    /// nothing); nil for any other prompt. Codex sends a picked skill as a
    /// link, `[$signcode:sign](…/SKILL.md)`, and a typed one as `$sign`.
    public static func signCommand(in prompt: String) -> String? {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:\[[$/](?:signcode:)?sign\]\([^)\n]*\)|[$/](?:signcode:)?sign)(?=\s|$)"#
        guard let r = p.range(of: pattern, options: .regularExpression) else { return nil }
        return p[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Codex's own link to a chat with text in its message box. It fills the
    /// box and never sends (learn.chatgpt.com/docs/reference/commands). It
    /// replaces what's in the box. With no usable chat it opens a new one.
    public static func link(chat: String?, text: String) -> URL? {
        // Everything but these is encoded: "+" would otherwise arrive as a space.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let t = text.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        let id = chat.flatMap { UUID(uuidString: $0) == nil ? nil : $0.lowercased() } ?? "new"
        return URL(string: "codex://threads/\(id)?prompt=\(t)")
    }

    /// The chat a tool call came from, from its `_meta`.
    public static func chat(inMeta meta: [String: Any]?) -> String? {
        guard let meta else { return nil }
        var turn = meta["x-codex-turn-metadata"] as? [String: Any]
        if turn == nil, let s = meta["x-codex-turn-metadata"] as? String { turn = JSON.object(s) }
        return [meta["threadId"], turn?["thread_id"], turn?["session_id"]].compactMap { $0 as? String }.first { UUID(uuidString: $0) != nil }
    }
}
