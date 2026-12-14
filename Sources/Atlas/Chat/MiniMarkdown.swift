import SwiftUI

/// One block of an answer.
enum MDBlock: Equatable {
    case paragraph(String)
    case heading(String)
    case bullet(String)
    case numbered(Int, String)
    case code(String)
}

/// Simple markdown for answers: paragraphs, bullet and numbered lists, headings, fenced code. Bold, italics, code and
/// links inside a line are left to AttributedString(markdown:). Anything unknown stays plain text.
enum MiniMarkdown {
    static func parse(_ src: String) -> [MDBlock] {
        var out: [MDBlock] = []
        var para: [String] = []
        var code: [String]?

        func flush() {
            if !para.isEmpty {
                out.append(.paragraph(para.joined(separator: "\n")))
                para.removeAll()
            }
        }

        let text = src.replacingOccurrences(of: "\r\n", with: "\n")
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if line.hasPrefix("```") {
                if let open = code {
                    out.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(raw)
                continue
            }
            if line.isEmpty {
                flush()
                continue
            }
            if let h = headingText(line) {
                flush()
                out.append(.heading(h))
            } else if let b = bulletText(line) {
                flush()
                out.append(.bullet(b))
            } else if let nt = numberedText(line) {
                flush()
                out.append(.numbered(nt.0, nt.1))
            } else {
                para.append(line)
            }
        }
        // An unclosed fence (still being written) shows what it has.
        if let open = code { out.append(.code(open.joined(separator: "\n"))) }
        flush()
        return out
    }

    private static func headingText(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        var rest = Substring(line)
        var hashes = 0
        while rest.hasPrefix("#") && hashes < 6 {
            rest = rest.dropFirst()
            hashes += 1
        }
        guard rest.hasPrefix(" ") else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "\u{2022} "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func numberedText(_ line: String) -> (Int, String)? {
        var digits = ""
        var idx = line.startIndex
        while idx < line.endIndex, line[idx].isNumber, digits.count < 3 {
            digits.append(line[idx])
            idx = line.index(after: idx)
        }
        guard !digits.isEmpty, let n = Int(digits), idx < line.endIndex else { return nil }
        let mark = line[idx]
        guard mark == "." || mark == ")" else { return nil }
        let after = line.index(after: idx)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return (n, String(line[after...]).trimmingCharacters(in: .whitespaces))
    }

    // MARK: Inline

    /// One line or paragraph as styled text. Only http and https links stay links.
    static func attributed(_ s: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        var a: AttributedString
        if let parsed = try? AttributedString(markdown: s, options: options) {
            a = parsed
        } else {
            a = AttributedString(s)
        }
        var bad: [Range<AttributedString.Index>] = []
        for run in a.runs {
            if let l = run.link, l.scheme != "http" && l.scheme != "https" { bad.append(run.range) }
        }
        for r in bad { a[r].link = nil }
        return a
    }

    /// Plain words of inline markdown (no markers).
    static func plain(_ s: String) -> String {
        return String(attributed(s).characters)
    }

    /// The first sentence gets a soft highlight. While the answer is still being written, nothing is highlighted
    /// until the sentence has ended.
    static func highlighted(_ s: String, color: Color, requireEnd: Bool) -> AttributedString {
        var a = attributed(s)
        let chars = Array(String(a.characters))
        if chars.isEmpty { return a }
        var cut: Int?
        for (n, ch) in chars.enumerated() {
            if ch == "\n" {
                cut = n
                break
            }
            if ch == "." || ch == "!" || ch == "?" {
                let atEnd = n + 1 >= chars.count
                let nextBreak = atEnd || chars[n + 1] == " " || chars[n + 1] == "\n"
                if nextBreak && n >= 3 {
                    cut = n + 1
                    break
                }
            }
        }
        if cut == nil {
            if requireEnd { return a }
            cut = min(chars.count, 140)
        }
        let length = min(cut ?? 0, a.characters.count)
        if length <= 0 { return a }
        let start = a.startIndex
        let end = a.characters.index(start, offsetBy: length)
        // The SwiftUI key by name: UIKit has a backgroundColor attribute too (UIColor).
        a[start..<end][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = color
        return a
    }

    /// Plain words to copy or to read out loud. Code blocks are left out of speech.
    static func plainText(_ markdown: String, includeCode: Bool) -> String {
        var lines: [String] = []
        for b in parse(markdown) {
            switch b {
            case .paragraph(let s): lines.append(plain(s))
            case .heading(let s): lines.append(plain(s))
            case .bullet(let s): lines.append(includeCode ? "\u{2022} " + plain(s) : plain(s))
            case .numbered(let n, let s): lines.append(includeCode ? "\(n). " + plain(s) : plain(s))
            case .code(let s): if includeCode { lines.append(s) }
            }
        }
        return lines.joined(separator: "\n")
    }
}
