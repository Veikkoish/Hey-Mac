import Foundation

nonisolated enum ReplyText {
    static func clean(_ raw: String, partial: Bool = false) -> String {
        var text = raw
        if partial, let start = raw.lastIndex(of: "*"), raw.filter({ $0 == "*" }).count % 2 == 1 {
            text = String(raw[..<start])
        }
        for pattern in [
            #"(?i)\[expression:(smiley|questioning|neutral)\]"#,
            #"(?i)\*{1,2}\s*(?:whirr?s?|tilts?|beeps?|nods?|smiles?|sighs?|blinks?|hums?|chuckles?|winks?|laughs?|grins?|pauses?|clears throat|screen|eyes|fans?)\b[^*\n]*\*{1,2}"#,
            #"(?i)\[(?:whirr?s?|tilts?|beeps?|nods?|smiles?|sighs?|blinks?|chuckles?|laughs?)\b[^\]\n]*\]"#
        ] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
