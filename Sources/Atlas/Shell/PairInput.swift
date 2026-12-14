import Foundation

/// What the owner types or scans to pair: the laptop's address and the 8-digit code. Pure, no UI.
enum PairInput {
    /// "https://host" or "https://host:port" (no trailing slash) from a typed or scanned link, or nil.
    /// Only https. Plain http is accepted only for a test laptop on this machine, in debug builds.
    static func baseURL(from input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.count > 300 { return nil }
        if s.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let c = URLComponents(string: s) else { return nil }
        guard let scheme = c.scheme?.lowercased(), var host = c.host?.lowercased() else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty || c.user != nil || c.password != nil { return nil }
        var allowed = (scheme == "https")
        #if DEBUG
        if scheme == "http" && (host == "localhost" || host == "127.0.0.1") { allowed = true }
        #endif
        if !allowed { return nil }
        var out = scheme + "://" + host
        if let p = c.port {
            if p <= 0 || p > 65535 { return nil }
            let isDefault = (scheme == "https" && p == 443) || (scheme == "http" && p == 80)
            if !isDefault { out += ":" + String(p) }
        }
        return URL(string: out)
    }

    /// "1234 5678" -> "12345678"; nil unless it is exactly 8 digits.
    static func code(from input: String) -> String? {
        let digits = input.filter { $0 != " " && $0 != "-" }
        if digits.count == 8 && digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) { return digits }
        return nil
    }

    /// The laptop's phone page for a query: "notes" -> https://host/?tab=notes, "buddy&conv=c1" -> ?tab=buddy&conv=c1.
    static func webURL(base: URL, query: String) -> URL? {
        var b = base.absoluteString
        while b.hasSuffix("/") { b.removeLast() }
        return URL(string: b + "/?tab=" + query)
    }
}
