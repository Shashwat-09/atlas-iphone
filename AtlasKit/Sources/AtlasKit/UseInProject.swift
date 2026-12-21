import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One laptop project in the "Use in a project" list. The hint tells two projects with the same name apart.
public struct LaptopProject: Equatable, Hashable, Identifiable {
    public var name: String
    public var hint: String

    public var id: String { return name + "\u{1F}" + hint }

    public init(name: String, hint: String = "") {
        self.name = name
        self.hint = hint
    }
}

/// "Use in a project": send a saved reel to a laptop project through Ship from phone
/// (core/atlas/phone_ship.py: GET /api/ship/projects, POST /api/ship/report; the work is core/atlas/foreman/ship.py).
public enum UseInProject {
    /// The laptop refuses text longer than this (foreman/ship.py MAX_TEXT).
    public static let maxText = 4000

    /// With more projects than this, the sheet shows a list with a search box.
    public static let searchAbove = 8

    /// The projects in a GET /api/ship/projects reply: {"projects":[{"name":"..","hint":".."}], ...}. The hint is
    /// optional and other fields are ignored.
    public static func projects(json: [String: Any]) -> [LaptopProject] {
        var out: [LaptopProject] = []
        for p in JSON.dicts(json["projects"]) {
            guard let n = JSON.string(p["name"]), !n.isEmpty else { continue }
            let one = LaptopProject(name: n, hint: JSON.string(p["hint"]) ?? "")
            if !out.contains(one) { out.append(one) }
        }
        return out
    }

    /// The projects whose name or hint has every word that was typed.
    public static func matching(_ projects: [LaptopProject], _ query: String) -> [LaptopProject] {
        let words = query.lowercased().split(separator: " ")
        return projects.filter { p in
            let text = (p.name + " " + p.hint).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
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

    /// GET /api/ship/projects, as the laptop sent it (kept on the phone for when the laptop is off).
    public static func projectsRaw(account: LaptopAccount, session: URLSession = .shared) async throws -> [String: Any] {
        let req = account.request("/api/ship/projects", method: "GET")
        let (data, code) = try await HTTP.send(req, session: session)
        let obj = JSON.parse(data)
        if let e = obj?["error"] as? String { throw AtlasError.laptop(e) }
        if code < 200 || code >= 300 { throw AtlasError.http(code) }
        guard let raw = obj else { throw AtlasError.badReply }
        return raw
    }

    /// POST /api/ship/report (a form). Never throws: a lost answer is `.later`, and the same request goes again.
    public static func send(account: LaptopAccount, _ item: ProjectRequest,
                            session: URLSession = .shared) async -> ProjectSendResult {
        let boundary = "atlas-" + UUID().uuidString
        var req = account.request("/api/ship/report", method: "POST")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = formBody(fields: item.fields, boundary: boundary)
        req.timeoutInterval = 60
        guard let (data, code) = try? await HTTP.send(req, session: session) else { return .later }
        return ProjectSendResult.from(status: code, body: data)
    }
}
