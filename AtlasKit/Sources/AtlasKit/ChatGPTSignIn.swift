import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

/// Signing in with ChatGPT (OpenAI's "Sign in with ChatGPT"), so the owner's own ChatGPT plan can answer while the
/// laptop is off. Pure logic: the addresses, the sign-in link, reading the callback, and checking what came back.
/// The app opens OpenAI's page, listens on 127.0.0.1 and keeps the tokens in the Keychain. Never log a token, an
/// email or the sign-in link.
public enum ChatGPT {
    public static let authorizeURL = "https://auth.openai.com/api/accounts/authorize"
    public static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    public static let configURL = URL(string: "https://auth.openai.com/.well-known/openid-configuration")!
    public static let modelsURL = URL(string: "https://api.openai.com/v1/models")!
    public static let responsesURL = URL(string: "https://api.openai.com/v1/responses")!
    public static let usageURL = URL(string: "https://chatgpt.com/settings/usage")!

    public static let issuer = "https://auth.openai.com"
    public static let resource = "https://api.openai.com/v1"
    /// Only for the very first sign-in: OpenAI answers with this phone's own client id.
    public static let firstClientId = "dynamic_agent_client"
    public static let agentName = "Atlas"
    public static let planScope = "chatgpt.tokens.use.direct"
    public static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    public static let callbackPath = "/auth/callback"
    /// The listener closes after this long.
    public static let signInLimit: TimeInterval = 600

    // MARK: Encoding

    /// Percent-encodes everything but letters, digits and -._~ (for a link and for a form body alike).
    public static func encoded(_ s: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    public static func form(_ fields: [(String, String)]) -> String {
        return fields.map { encoded($0.0) + "=" + encoded($0.1) }.joined(separator: "&")
    }

    /// A form POST. Never print the request: its body holds a code or a token.
    static func post(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
        r.setValue("application/json", forHTTPHeaderField: "accept")
        r.httpBody = Data(form(fields).utf8)
        return r
    }

    static func get(_ url: URL, token: String? = nil) -> URLRequest {
        var r = URLRequest(url: url)
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "accept")
        if let t = token { r.setValue("Bearer " + t, forHTTPHeaderField: "authorization") }
        return r
    }

    /// Cryptographically secure random bytes (the system generator).
    public static func randomBytes(_ count: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &g) })
    }

    /// PKCE: the S256 challenge for a verifier.
    public static func challenge(for verifier: String) -> String {
        return DeviceKeyMath.base64url(SHA256Pure.hash(Data(verifier.utf8)))
    }
}

/// Why signing in ended without a sign-in. `line` is what the owner reads.
public enum ChatGPTSignInError: Error, Equatable, Sendable {
    /// The owner said no on OpenAI's page.
    case declined
    /// OpenAI's page came back with another error.
    case refused
    /// The callback came without this phone's client id, or with another one than asked for.
    case wrongClient
    /// The ID token didn't pass a check.
    case notVerified
    /// Another ChatGPT account than the one this phone signed in with before.
    case otherAccount
    /// OpenAI didn't take the code.
    case codeRefused
    case unreachable

    public var line: String {
        switch self {
        case .declined: return "You didn't allow it, so nothing changed."
        case .refused, .wrongClient, .codeRefused: return "ChatGPT didn't finish the sign-in. Try again."
        case .notVerified: return "The sign-in couldn't be checked, so Atlas didn't use it. Try again."
        case .otherAccount: return "That is a different ChatGPT account. Sign out, then choose \u{201C}Use another account\u{201D}."
        case .unreachable: return "Couldn't reach ChatGPT. Try again."
        }
    }
}

/// One try at signing in: its own random state, nonce and PKCE verifier, and the exact callback address.
public struct ChatGPTAttempt: Equatable, Sendable {
    public let clientId: String
    public let hostId: String
    public let port: UInt16
    public let state: String
    public let nonce: String
    public let verifier: String
    /// The ID token of the last sign-in to the same account, so OpenAI skips the account list.
    public let idTokenHint: String?
    /// Ask OpenAI to show its permission page again (the plan wasn't allowed last time).
    public let askAgain: Bool

    public var firstTime: Bool { return clientId == ChatGPT.firstClientId }
    public var redirectURI: String { return "http://127.0.0.1:\(port)" + ChatGPT.callbackPath }

    public init(clientId: String?, hostId: String, port: UInt16, idTokenHint: String? = nil, askAgain: Bool = false,
                random: (Int) -> Data = { ChatGPT.randomBytes($0) }) {
        let known = clientId.flatMap { $0.isEmpty ? nil : $0 }
        self.clientId = known ?? ChatGPT.firstClientId
        self.hostId = hostId
        self.port = port
        self.state = DeviceKeyMath.base64url(random(32))
        self.nonce = DeviceKeyMath.base64url(random(32))
        self.verifier = DeviceKeyMath.base64url(random(32))
        self.idTokenHint = known == nil ? nil : idTokenHint
        self.askAgain = known != nil && askAgain
    }

    /// OpenAI's sign-in page for this try. May hold the ID token hint: never log it.
    public var authorizeURL: URL? {
        var f: [(String, String)] = [("client_id", clientId)]
        if firstTime { f.append(("agent_name_hint", ChatGPT.agentName)) }
        f += [
            ("ext_agent_host_id", hostId),
            ("response_type", "code"),
            ("redirect_uri", redirectURI),
            ("scope", ChatGPT.scope),
            ("resource", ChatGPT.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", ChatGPT.challenge(for: verifier)),
        ]
        if let h = idTokenHint { f.append(("id_token_hint", h)) }
        if askAgain { f.append(("prompt", "consent")) }
        return URL(string: ChatGPT.authorizeURL + "?" + ChatGPT.form(f))
    }

    /// Swaps the code for the tokens.
    public func exchangeRequest(code: String, clientId issued: String) -> URLRequest {
        return ChatGPT.post(ChatGPT.tokenURL, [
            ("grant_type", "authorization_code"),
            ("client_id", issued),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirectURI),
            ("resource", ChatGPT.resource),
        ])
    }
}

/// What the small listener on 127.0.0.1 does with one request.
public enum ChatGPTCallback {
    public enum Outcome: Equatable, Sendable {
        /// Signed in at OpenAI: the code, and the client id this phone uses from now on.
        case code(String, clientId: String)
        case failed(ChatGPTSignInError)
    }

    public struct Reply: Equatable, Sendable {
        /// The whole HTTP answer.
        public let http: Data
        /// nil: not our callback (or a wrong state). Keep waiting.
        public let outcome: Outcome?
    }

    /// The longest request the listener reads.
    public static let maxRequest = 16_384

    /// True once the request's headers are complete (nothing after them matters for a GET).
    public static func complete(_ data: Data) -> Bool {
        return data.range(of: Data("\r\n\r\n".utf8)) != nil
    }

    /// Reads one HTTP request. `attempt` is nil while no page is open: everything is 404 then.
    public static func answer(_ request: Data, attempt: ChatGPTAttempt?) -> Reply {
        let notFound = Reply(http: page(status: "404 Not Found", text: "Nothing here."), outcome: nil)
        let text = String(decoding: request.prefix(maxRequest), as: UTF8.self)
        guard let attempt = attempt, let line = text.components(separatedBy: "\r\n").first else { return notFound }
        let parts = line.components(separatedBy: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1.") else { return notFound }
        let target = parts[1]
        guard let cut = target.firstIndex(of: "?"), String(target[..<cut]) == ChatGPT.callbackPath,
              let q = query(String(target[target.index(after: cut)...])),
              q["state"] == attempt.state else { return notFound }

        let back = page(status: "200 OK", text: "Go back to Atlas.")
        if let e = q["error"] {
            return Reply(http: back, outcome: .failed(e == "access_denied" ? .declined : .refused))
        }
        guard let code = q["code"], !code.isEmpty else { return Reply(http: back, outcome: .failed(.refused)) }
        let given = q["client_id"].flatMap { $0.isEmpty ? nil : $0 }
        let issued: String
        if attempt.firstTime {
            guard let g = given, g != ChatGPT.firstClientId else {
                return Reply(http: back, outcome: .failed(.wrongClient))
            }
            issued = g
        } else {
            guard given == nil || given == attempt.clientId else {
                return Reply(http: back, outcome: .failed(.wrongClient))
            }
            issued = attempt.clientId
        }
        return Reply(http: page(status: "200 OK", text: "You're signed in. Go back to Atlas."),
                     outcome: .code(code, clientId: issued))
    }

    /// A query's fields; nil when one is given twice (no honest callback does that).
    static func query(_ s: String) -> [String: String]? {
        var out: [String: String] = [:]
        for pair in s.components(separatedBy: "&") where !pair.isEmpty {
            let name: String
            let value: String
            if let cut = pair.firstIndex(of: "=") {
                name = decoded(String(pair[..<cut]))
                value = decoded(String(pair[pair.index(after: cut)...]))
            } else {
                name = decoded(pair)
                value = ""
            }
            if out[name] != nil { return nil }
            out[name] = value
        }
        return out
    }

    private static func decoded(_ s: String) -> String {
        return s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
    }

    /// A small plain page, light or dark like the phone.
    static func page(status: String, text: String) -> Data {
        let html = "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            + "<meta name=\"color-scheme\" content=\"light dark\"><title>Atlas</title></head>"
            + "<body style=\"font: 20px -apple-system, sans-serif; padding: 48px 24px\"><p>" + text
            + "</p></body></html>"
        let head = "HTTP/1.1 " + status + "\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: "
            + String(html.utf8.count) + "\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "Connection: close\r\n\r\n"
        return Data((head + html).utf8)
    }
}

// MARK: - What OpenAI's token address says

/// The tokens from a code exchange or a refresh.
public struct ChatGPTTokens: Equatable, Sendable {
    public var access: String
    public var refresh: String?
    public var id: String?
    public var expiresIn: Double
    /// nil when the answer doesn't name them.
    public var scopes: [String]?

    public static func parse(_ data: Data) -> ChatGPTTokens? {
        guard let o = JSON.parse(data), let access = JSON.string(o["access_token"]), !access.isEmpty else { return nil }
        func text(_ k: String) -> String? { return JSON.string(o[k]).flatMap { $0.isEmpty ? nil : $0 } }
        let scopes = JSON.string(o["scope"]).map { $0.split(separator: " ").map { String($0) } }
        return ChatGPTTokens(access: access, refresh: text("refresh_token"), id: text("id_token"),
                             expiresIn: max(0, JSON.double(o["expires_in"]) ?? 3600), scopes: scopes)
    }
}

/// The addresses in OpenAI's openid-configuration. Anything not on openai.com is not used.
public struct ChatGPTEndpoints: Equatable, Sendable {
    public var jwks: URL
    public var revocation: URL?

    public static func parse(_ data: Data) -> ChatGPTEndpoints? {
        guard let o = JSON.parse(data), trimmed(JSON.string(o["issuer"]) ?? "") == ChatGPT.issuer,
              let jwks = safe(o["jwks_uri"]) else { return nil }
        return ChatGPTEndpoints(jwks: jwks, revocation: safe(o["revocation_endpoint"]))
    }

    static func trimmed(_ s: String) -> String {
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    private static func safe(_ v: Any?) -> URL? {
        guard let s = JSON.string(v), let u = URL(string: s), u.scheme == "https", let h = u.host?.lowercased(),
              h == "openai.com" || h.hasSuffix(".openai.com") else { return nil }
        return u
    }
}

// MARK: - The ID token

/// One RSA key from OpenAI's published list.
public struct ChatGPTKey: Equatable, Sendable {
    public var kid: String?
    public var modulus: Data
    public var exponent: Data

    /// The RSA signing keys in a JWKS document.
    public static func list(_ data: Data) -> [ChatGPTKey] {
        guard let o = JSON.parse(data) else { return [] }
        return JSON.dicts(o["keys"]).compactMap { k -> ChatGPTKey? in
            guard JSON.string(k["kty"]) == "RSA", (JSON.string(k["use"]) ?? "sig") == "sig",
                  (JSON.string(k["alg"]) ?? "RS256") == "RS256",
                  let n = DeviceKeyMath.fromBase64url(JSON.string(k["n"]) ?? ""), n.count >= 256,
                  let e = DeviceKeyMath.fromBase64url(JSON.string(k["e"]) ?? ""), !e.isEmpty else { return nil }
            return ChatGPTKey(kid: JSON.string(k["kid"]), modulus: n, exponent: e)
        }
    }

    /// The key as Apple's SecKey takes it: SEQUENCE { INTEGER n, INTEGER e } (PKCS#1, DER).
    public var der: Data {
        func length(_ n: Int) -> [UInt8] {
            if n < 0x80 { return [UInt8(n)] }
            var bytes: [UInt8] = []
            var left = n
            while left > 0 {
                bytes.insert(UInt8(left & 0xff), at: 0)
                left >>= 8
            }
            return [0x80 | UInt8(bytes.count)] + bytes
        }
        func integer(_ d: Data) -> [UInt8] {
            var b = [UInt8](d)
            while b.count > 1 && b[0] == 0 { b.removeFirst() }
            if b[0] & 0x80 != 0 { b.insert(0, at: 0) }
            return [0x02] + length(b.count) + b
        }
        let body: [UInt8] = integer(modulus) + integer(exponent)
        return Data([0x30] + length(body.count) + body)
    }
}

/// Who signed in, from a checked ID token.
public struct ChatGPTIdentity: Equatable, Sendable {
    public var subject: String
    public var email: String?
}

public enum ChatGPTIdToken {
    /// Checks an RS256 signature: (key, the signed bytes, the signature).
    public typealias SignatureCheck = @Sendable (ChatGPTKey, Data, Data) -> Bool

    /// The clocks of the phone and OpenAI may differ this much.
    static let leeway: Double = 60

    /// The identity in `token`, or nil when any check fails: signature against one of `keys`, issuer, audience,
    /// expiry and nonce.
    public static func identity(_ token: String, keys: [ChatGPTKey], clientId: String, nonce: String, now: Date,
                                signature check: SignatureCheck) -> ChatGPTIdentity? {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3,
              let headData = DeviceKeyMath.fromBase64url(parts[0]), let head = JSON.parse(headData),
              let claimData = DeviceKeyMath.fromBase64url(parts[1]), let claims = JSON.parse(claimData),
              let sig = DeviceKeyMath.fromBase64url(parts[2]), !sig.isEmpty,
              JSON.string(head["alg"]) == "RS256" else { return nil }

        let fitting: [ChatGPTKey]
        if let kid = JSON.string(head["kid"]) {
            fitting = keys.filter { $0.kid == kid }
        } else {
            fitting = keys.count == 1 ? keys : []
        }
        let signed = Data((parts[0] + "." + parts[1]).utf8)
        guard fitting.contains(where: { check($0, signed, sig) }) else { return nil }

        guard ChatGPTEndpoints.trimmed(JSON.string(claims["iss"]) ?? "") == ChatGPT.issuer else { return nil }
        let audience = JSON.string(claims["aud"]).map { [$0] } ?? JSON.strings(claims["aud"])
        guard audience.contains(clientId) else { return nil }
        if audience.count > 1 && JSON.string(claims["azp"]) != clientId { return nil }
        guard let exp = JSON.double(claims["exp"]), exp + leeway > now.timeIntervalSince1970 else { return nil }
        guard !nonce.isEmpty, JSON.string(claims["nonce"]) == nonce else { return nil }
        guard let sub = JSON.string(claims["sub"]), !sub.isEmpty else { return nil }
        let email = JSON.string(claims["email"]) ?? ""
        return ChatGPTIdentity(subject: sub, email: email.isEmpty ? nil : email)
    }

    #if canImport(Security)
    /// The real check, with Apple's Security framework.
    public static let systemCheck: SignatureCheck = { key, signed, sig in
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        guard let k = SecKeyCreateWithData(key.der as CFData, attributes as CFDictionary, nil) else { return false }
        return SecKeyVerifySignature(k, SecKeyAlgorithm.rsaSignatureMessagePKCS1v15SHA256, signed as CFData,
                                     sig as CFData, nil)
    }
    #endif
}
