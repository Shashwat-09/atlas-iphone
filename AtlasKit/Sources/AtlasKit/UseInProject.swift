import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// "Use in a project": send a saved reel to a laptop project through Ship from phone
/// (core/atlas/phone_ship.py: GET /api/ship/projects, POST /api/ship/report; the work is core/atlas/foreman/ship.py).
public enum UseInProject {
    /// The laptop refuses text longer than this (foreman/ship.py MAX_TEXT).
    public static let maxText = 4000

    /// The project names in a GET /api/ship/projects reply: {"projects":[{"name":".."}], "passkey":bool}.
    public static func projectNames(json: [String: Any]) -> [String] {
        var names: [String] = []
        for p in JSON.dicts(json["projects"]) {
            if let n = JSON.string(p["name"]), !n.isEmpty, !names.contains(n) { names.append(n) }
        }
        return names
    }

    /// What the prompt box starts with.
    public static func defaultPrompt(title: String, link: String) -> String {
        let parts = [title, link].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return "Use this: " + parts.joined(separator: " ")
    }

    /// The job text: the owner's prompt, then the reel's title, link and summary so Claude can use it.
    /// Kept under `maxText`: the summary is cut first.
    public static func jobText(prompt: String, title: String, link: String, summary: String) -> String {
        var text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var facts = ""
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { facts += "\nTitle: " + t }
        if !l.isEmpty { facts += "\nLink: " + l }
        text += "\n\nSaved from my phone:" + facts
        if !s.isEmpty {
            let room = maxText - text.count - "\nWhat it says: ".count
            if room > 20 {
                let cut = s.count > room ? String(s.prefix(room - 1)) + "…" : s
                text += "\nWhat it says: " + cut
            }
        }
        if text.count > maxText { text = String(text.prefix(maxText)) }
        return text
    }

    /// A multipart/form-data body of text fields.
    public static func formBody(fields: [(String, String)], boundary: String) -> Data {
        var d = Data()
        for (k, v) in fields {
            d.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        d.append(Data("--\(boundary)--\r\n".utf8))
        return d
    }

    /// GET /api/ship/projects: the projects with Ship from phone turned on.
    public static func projects(account: LaptopAccount, session: URLSession = .shared) async throws -> [String] {
        let req = account.request("/api/ship/projects", method: "GET")
        let (data, code) = try await HTTP.send(req, session: session)
        let obj = JSON.parse(data)
        if let e = obj?["error"] as? String { throw AtlasError.laptop(e) }
        if code < 200 || code >= 300 { throw AtlasError.http(code) }
        return projectNames(json: obj ?? [:])
    }

    /// POST /api/ship/report (a form with project and text). Throws the laptop's words if it refuses.
    public static func send(account: LaptopAccount, project: String, text: String,
                            session: URLSession = .shared) async throws {
        let boundary = "atlas-" + UUID().uuidString
        var req = account.request("/api/ship/report", method: "POST")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = formBody(fields: [("project", project), ("text", text), ("kind", "use")], boundary: boundary)
        req.timeoutInterval = 60
        let (data, code) = try await HTTP.send(req, session: session)
        let obj = JSON.parse(data)
        if let e = obj?["error"] as? String { throw AtlasError.laptop(e) }
        if code < 200 || code >= 300 { throw AtlasError.http(code) }
    }
}
