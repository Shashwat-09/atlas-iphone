import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How far "Bring in your history" is, as the laptop tells it (phone.import.status / phone.import.cancel / POST /api/import).
public struct BrainImportStatus: Equatable {
    /// idle, reading, review, done, error or cancelled.
    public var state: String
    public var file: String
    public var size: Int
    public var done: Int
    public var total: Int
    public var found: Int
    public var eta: Double?
    public var error: String

    public init?(json: [String: Any]?) {
        guard let j = json, let s = j["state"] as? String else { return nil }
        state = s
        file = (j["file"] as? String) ?? ""
        size = JSON.int(j["size"]) ?? 0
        done = JSON.int(j["done"]) ?? 0
        total = JSON.int(j["total"]) ?? 0
        found = JSON.int(j["found"]) ?? 0
        eta = JSON.double(j["eta"])
        error = (j["error"] as? String) ?? ""
    }

    public var reading: Bool { state == "reading" }

    /// 0 to 100.
    public var percent: Double {
        if total <= 0 { return 0 }
        return min(100, max(0, Double(done) / Double(total) * 100))
    }

    /// "12 of 340 chats read. About 2 minutes left."
    public var readingText: String {
        return "\(BrainImportText.count(done)) of \(BrainImportText.count(total)) chats read.\(BrainImportText.left(eta))"
    }

    public var reviewText: String {
        return "Atlas found \(BrainImportText.count(found)) things. Check them in Settings, Brain on the laptop before they're kept."
    }
}

/// The words on the import page, the same as the web's.
public enum BrainImportText {
    public static let intro = "Atlas reads your old chats and keeps the useful parts: facts about you, people and plans."
    public static let sending = "Sending to the laptop."
    public static let doneTitle = "Done"
    public static let doneText = "Atlas kept what it found."
    public static let reviewTitle = "Done reading"
    public static let stopped = "Stopped. Nothing was kept."
    public static let failTitle = "This file can't be read"
    public static let cantRead = "Atlas couldn't read this file."
    public static let refused = "The laptop didn't take it."
    public static let signInAgain = "Sign in again, then try."
    public static let noReach = "Couldn't reach the laptop. Try again."

    /// The time left, in plain words; nothing when the laptop gave no estimate.
    public static func left(_ eta: Double?) -> String {
        guard let eta = eta, eta.isFinite else { return "" }
        if eta < 60 { return " Less than a minute left." }
        let m = Int((eta / 60).rounded())
        return " About \(m) \(m == 1 ? "minute" : "minutes") left."
    }

    /// 12,345 with commas.
    public static func count(_ n: Int) -> String {
        let digits = Array(String(abs(n)))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return n < 0 ? "-" + out : out
    }

    /// The words when the upload came back: nil when it went well.
    public static func uploadError(code: Int, body: [String: Any]?) -> String? {
        if code >= 200 && code < 300 && BrainImportStatus(json: body) != nil { return nil }
        if code == 401 { return signInAgain }
        if let e = body?["error"] as? String, !e.isEmpty { return e }
        return refused
    }

    /// The type to send for a file name; the laptop reads zip and json.
    public static func mime(forFile name: String) -> String {
        let n = name.lowercased()
        if n.hasSuffix(".zip") { return "application/zip" }
        if n.hasSuffix(".json") { return "application/json" }
        return "application/octet-stream"
    }

    /// "1.2 MB".
    public static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024
        if kb < 1024 { return "\(Int(kb.rounded())) KB" }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.1f GB", mb / 1024)
    }
}

extension AtlasAPI {
    public static func importStatus(_ link: PhoneLink) async throws -> BrainImportStatus {
        let r = try await link.request("phone.import.status", [:], timeout: 30)
        guard let s = BrainImportStatus(json: r) else { throw AtlasError.badReply }
        return s
    }

    public static func importCancel(_ link: PhoneLink) async throws -> BrainImportStatus {
        let r = try await link.request("phone.import.cancel", [:], timeout: 30)
        guard let s = BrainImportStatus(json: r) else { throw AtlasError.badReply }
        return s
    }

    /// The request that sends the export: POST /api/import with the raw file; the name rides in X-Atlas-Name.
    public static func importRequest(account: LaptopAccount, fileName: String) -> URLRequest {
        var req = account.request("/api/import", method: "POST")
        req.timeoutInterval = 600
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        req.setValue(fileName.addingPercentEncoding(withAllowedCharacters: allowed) ?? "export", forHTTPHeaderField: "X-Atlas-Name")
        req.setValue(BrainImportText.mime(forFile: fileName), forHTTPHeaderField: "Content-Type")
        return req
    }
}
