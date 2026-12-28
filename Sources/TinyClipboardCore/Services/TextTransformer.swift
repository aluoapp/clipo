import Foundation

public enum TextTransformKind: String, CaseIterable, Identifiable, Sendable {
    case uppercase
    case lowercase
    case trimSingleLine
    case prettyJSON
    case minifyJSON
    case jsonEscape
    case jsonUnescape
    case base64Encode
    case base64Decode
    case urlEncode
    case urlDecode
    case camelCase
    case snakeCase
    case kebabCase
    case timestampToDate
    case dateToTimestamp
    case sortLines
    case dedupeLines

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .uppercase: return "textformat.size.larger"
        case .lowercase: return "textformat.size.smaller"
        case .trimSingleLine: return "text.alignleft"
        case .prettyJSON: return "curlybraces"
        case .minifyJSON: return "curlybraces.square"
        case .jsonEscape: return "quote.opening"
        case .jsonUnescape: return "quote.closing"
        case .base64Encode: return "lock.doc"
        case .base64Decode: return "lock.open.display"
        case .urlEncode: return "percent"
        case .urlDecode: return "link"
        case .camelCase: return "textformat.abc"
        case .snakeCase: return "underscore"
        case .kebabCase: return "minus"
        case .timestampToDate: return "clock.arrow.circlepath"
        case .dateToTimestamp: return "calendar.badge.clock"
        case .sortLines: return "arrow.up.arrow.down"
        case .dedupeLines: return "line.3.horizontal.decrease.circle"
        }
    }

    public func title(in language: ResolvedLanguage) -> String {
        L10n.string("transform.\(rawValue)", language: language)
    }
}

public enum TextTransformer {
    public static func isValidJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
              (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8) else {
            return false
        }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    public static func isLikelyBase64(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8,
              trimmed.count % 4 == 0,
              !trimmed.contains(where: { $0.isWhitespace }) else {
            return false
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              let data = Data(base64Encoded: trimmed),
              let decoded = String(data: data, encoding: .utf8),
              !decoded.isEmpty else {
            return false
        }
        return decoded.unicodeScalars.allSatisfy { $0.value >= 0x20 || $0 == "\n" || $0 == "\r" || $0 == "\t" }
    }

    public static func isLikelyURLEncoded(_ text: String) -> Bool {
        guard text.contains("%"), text.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil else {
            return false
        }
        return text.removingPercentEncoding != nil && text.removingPercentEncoding != text
    }

    public static func parseUnixTimestamp(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber || $0 == "." }),
              let raw = Double(trimmed) else {
            return nil
        }
        // Seconds (10 digits: 2001..2286) or Milliseconds (13 digits)
        if raw >= 1_000_000_000 && raw <= 9_999_999_999 {
            return Date(timeIntervalSince1970: raw)
        } else if raw >= 1_000_000_000_000 && raw <= 9_999_999_999_999 {
            return Date(timeIntervalSince1970: raw / 1000.0)
        }
        return nil
    }

    public static func parseDateString(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 && trimmed.count <= 32 else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy-MM-dd"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            formatter.dateFormat = fmt
            if let d = formatter.date(from: trimmed) {
                return d
            }
        }
        return nil
    }

    public static func isLikelyEscapedJSONString(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("\\n") || trimmed.contains("\\\"") || trimmed.contains("\\t") ||
            (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.contains("\\"))
    }

    public static func isLikelyIdentifier(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 && trimmed.count <= 120,
              !trimmed.contains(where: { $0.isNewline }) else {
            return false
        }
        return trimmed.contains("_") || trimmed.contains("-") ||
            (trimmed.range(of: "^[A-Za-z][A-Za-z0-9 _-]*$", options: .regularExpression) != nil &&
             trimmed.contains(where: { $0.isUppercase }) && trimmed.contains(where: { $0.isLowercase }))
    }

    /// Returns context-aware recommended transforms ordered by relevance for the given text.
    public static func recommendedTransforms(for text: String) -> [TextTransformKind] {
        var recs: [TextTransformKind] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if isValidJSON(trimmed) {
            recs.append(contentsOf: [.prettyJSON, .minifyJSON, .jsonEscape])
        } else if isLikelyEscapedJSONString(trimmed) {
            recs.append(.jsonUnescape)
        }

        if parseUnixTimestamp(trimmed) != nil {
            recs.append(.timestampToDate)
        } else if parseDateString(trimmed) != nil {
            recs.append(.dateToTimestamp)
        }

        if isLikelyBase64(trimmed) {
            recs.append(.base64Decode)
        }

        if isLikelyURLEncoded(trimmed) {
            recs.append(.urlDecode)
        }

        let lineCount = trimmed.components(separatedBy: .newlines).count
        if lineCount >= 2 {
            recs.append(contentsOf: [.dedupeLines, .sortLines, .trimSingleLine])
        }

        if isLikelyIdentifier(trimmed) {
            if trimmed.contains("_") {
                recs.append(contentsOf: [.camelCase, .kebabCase])
            } else if trimmed.contains("-") {
                recs.append(contentsOf: [.camelCase, .snakeCase])
            } else {
                recs.append(contentsOf: [.snakeCase, .kebabCase])
            }
        }

        // Deduplicate preserving order
        var seen = Set<TextTransformKind>()
        return recs.filter { seen.insert($0).inserted }
    }

    public static func transform(_ text: String, kind: TextTransformKind) -> String? {
        switch kind {
        case .uppercase:
            return text.uppercased()
        case .lowercase:
            return text.lowercased()
        case .trimSingleLine:
            let parts = text
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            return parts.joined(separator: " ")
        case .prettyJSON:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let pretty = try? JSONSerialization.data(
                    withJSONObject: obj,
                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                  ),
                  let result = String(data: pretty, encoding: .utf8) else {
                return nil
            }
            return result
        case .minifyJSON:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let compact = try? JSONSerialization.data(
                    withJSONObject: obj,
                    options: [.sortedKeys, .withoutEscapingSlashes]
                  ),
                  let result = String(data: compact, encoding: .utf8) else {
                return nil
            }
            return result
        case .jsonEscape:
            guard let data = try? JSONEncoder().encode(text),
                  let quoted = String(data: data, encoding: .utf8) else {
                return nil
            }
            return quoted
        case .jsonUnescape:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ? trimmed : "\"\(trimmed)\""
            guard let data = candidate.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(String.self, from: data) else {
                return nil
            }
            return decoded
        case .base64Encode:
            return Data(text.utf8).base64EncodedString()
        case .base64Decode:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: trimmed, options: [.ignoreUnknownCharacters]),
                  let decoded = String(data: data, encoding: .utf8) else {
                return nil
            }
            return decoded
        case .urlEncode:
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "!*'();:@&=+$,/?%#[]")
            return text.addingPercentEncoding(withAllowedCharacters: allowed)
        case .urlDecode:
            return text.removingPercentEncoding
        case .camelCase:
            let words = splitIdentifierWords(text)
            guard !words.isEmpty else { return nil }
            let first = words[0].lowercased()
            let rest = words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            return first + rest.joined()
        case .snakeCase:
            let words = splitIdentifierWords(text)
            guard !words.isEmpty else { return nil }
            return words.map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            let words = splitIdentifierWords(text)
            guard !words.isEmpty else { return nil }
            return words.map { $0.lowercased() }.joined(separator: "-")
        case .timestampToDate:
            guard let date = parseUnixTimestamp(text) else { return nil }
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return fmt.string(from: date)
        case .dateToTimestamp:
            guard let date = parseDateString(text) else { return nil }
            return String(Int64(date.timeIntervalSince1970))
        case .sortLines:
            let lines = text.components(separatedBy: .newlines)
            return lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n")
        case .dedupeLines:
            let lines = text.components(separatedBy: .newlines)
            var seen = Set<String>()
            let unique = lines.filter { seen.insert($0).inserted }
            return unique.joined(separator: "\n")
        }
    }

    private static func splitIdentifierWords(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        // Insert space between lowercase/digit and uppercase (camelCase / PascalCase)
        var normalized = ""
        let chars = Array(trimmed)
        for i in chars.indices {
            let c = chars[i]
            if i > 0 {
                let prev = chars[i - 1]
                let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
                if (prev.isLowercase || prev.isNumber) && c.isUppercase {
                    normalized.append(" ")
                } else if prev.isUppercase && c.isUppercase && nextIsLower {
                    normalized.append(" ")
                }
            }
            if c == "_" || c == "-" || c == "." || c == "/" {
                normalized.append(" ")
            } else {
                normalized.append(c)
            }
        }
        return normalized
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }

    private static let trackingQueryParams: Set<String> = [
        "fbclid", "gclid", "dclid", "msclkid", "yclid", "mc_cid", "mc_eid",
        "igshid", "spm", "vd_source", "share_source", "share_medium", "share_plat",
        "share_session_id", "share_from", "from_spmid", "spm_id_from", "buvid",
        "is_story_h5", "mid", "p", "refer", "ref", "ref_src", "ref_url",
        "si", "feature", "s", "t", "_hsenc", "_hsmi", "trk", "scid"
    ]

    /// Strips common tracking query parameters (utm_*, fbclid, spm, vd_source, etc.).
    /// Returns nil if the URL has no tracking parameters to remove.
    public static func cleanTrackingURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let queryItems = components.queryItems,
              !queryItems.isEmpty else {
            return nil
        }

        let filtered = queryItems.filter { item in
            let lower = item.name.lowercased()
            if lower.hasPrefix("utm_") { return false }
            return !trackingQueryParams.contains(lower)
        }

        guard filtered.count < queryItems.count else { return nil }
        components.queryItems = filtered.isEmpty ? nil : filtered
        return components.url?.absoluteString
    }
}
