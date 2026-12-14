import Foundation

/// Tolerant readers for the laptop's JSON: numbers may arrive as ints, floats or text, booleans as 0/1, ids as Int or String.
public enum JSON {
    public static func int(_ v: Any?) -> Int? {
        guard let v = v else { return nil }
        if let i = v as? Int { return i }
        if let d = v as? Double {
            if d.isFinite && d == d.rounded() && abs(d) < 9.0e18 { return Int(d) }
            return nil
        }
        if let s = v as? String {
            return Int(s.trimmingCharacters(in: CharacterSet.whitespaces))
        }
        return nil
    }

    public static func double(_ v: Any?) -> Double? {
        guard let v = v else { return nil }
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String {
            if let d = Double(s.trimmingCharacters(in: CharacterSet.whitespaces)), d.isFinite { return d }
            return nil
        }
        return nil
    }

    public static func bool(_ v: Any?) -> Bool? {
        guard let v = v else { return nil }
        if let b = v as? Bool { return b }
        if let i = v as? Int { return i != 0 }
        if let d = v as? Double { return d != 0 }
        if let s = v as? String {
            let t = s.lowercased()
            if t == "true" || t == "1" { return true }
            if t == "false" || t == "0" { return false }
        }
        return nil
    }

    public static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        return nil
    }

    /// An id that may be an Int or a String ("g:abc"): always a String.
    public static func idString(_ v: Any?) -> String? {
        guard let v = v else { return nil }
        if let s = v as? String { return s }
        if let i = v as? Int { return String(i) }
        if let d = v as? Double, d.isFinite, d == d.rounded(), abs(d) < 9.0e18 { return String(Int(d)) }
        return nil
    }

    public static func dict(_ v: Any?) -> [String: Any]? {
        return v as? [String: Any]
    }

    public static func dicts(_ v: Any?) -> [[String: Any]] {
        guard let arr = v as? [Any] else { return [] }
        var out: [[String: Any]] = []
        for item in arr {
            if let d = item as? [String: Any] { out.append(d) }
        }
        return out
    }

    public static func strings(_ v: Any?) -> [String] {
        guard let arr = v as? [Any] else { return [] }
        var out: [String] = []
        for item in arr {
            if let s = item as? String { out.append(s) }
        }
        return out
    }

    /// A count that the laptop sends either as a number or as a list.
    public static func count(_ v: Any?) -> Int? {
        if let arr = v as? [Any] { return arr.count }
        return int(v)
    }

    public static func parse(_ data: Data) -> [String: Any]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: []) else { return nil }
        return obj as? [String: Any]
    }

    public static func parse(_ text: String) -> [String: Any]? {
        return parse(Data(text.utf8))
    }

    public static func encode(_ obj: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(obj) else { return nil }
        return try? JSONSerialization.data(withJSONObject: obj, options: [])
    }

    public static func encodeString(_ obj: [String: Any]) -> String? {
        guard let d = encode(obj) else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
