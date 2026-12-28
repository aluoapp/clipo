import Foundation

/// Safe, zero-dependency filename template formatter for screenshot saving/export.
/// Supported tokens:
/// `{date}` (yyyy-MM-dd), `{time}` (HH-mm-ss), `{datetime}` (yyyy-MM-dd_HH-mm-ss),
/// `{app}`, `{window}`, `{w}`, `{h}`, `{seq}`, `{ext}`.
public enum FilenameTemplateEngine {
    public static let defaultTemplate = "Clipo_{date}_{time}"

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH-mm-ss"
        return f
    }()

    public static func render(
        template: String,
        date: Date = Date(),
        appName: String? = nil,
        windowTitle: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        sequence: Int = 1,
        fileExtension: String? = "png"
    ) -> String {
        let rawTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = rawTemplate.isEmpty ? defaultTemplate : rawTemplate

        let dateStr = dateFormatter.string(from: date)
        let timeStr = timeFormatter.string(from: date)
        let safeApp = sanitizeSegment(appName ?? "Screen")
        let safeWindow = sanitizeSegment(windowTitle ?? "")
        let wStr = width.map(String.init) ?? "0"
        let hStr = height.map(String.init) ?? "0"
        let seqStr = String(format: "%02d", max(1, sequence))

        var out = effective
        out = out.replacingOccurrences(of: "{datetime}", with: "\(dateStr)_\(timeStr)")
        out = out.replacingOccurrences(of: "{date}", with: dateStr)
        out = out.replacingOccurrences(of: "{time}", with: timeStr)
        out = out.replacingOccurrences(of: "{app}", with: safeApp.isEmpty ? "Screen" : safeApp)
        out = out.replacingOccurrences(of: "{window}", with: safeWindow)
        out = out.replacingOccurrences(of: "{w}", with: wStr)
        out = out.replacingOccurrences(of: "{h}", with: hStr)
        out = out.replacingOccurrences(of: "{seq}", with: seqStr)

        let ext = (fileExtension ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let hasExtToken = out.contains("{ext}")
        if hasExtToken {
            out = out.replacingOccurrences(of: "{ext}", with: ext)
        }

        out = sanitizeSegment(out, maxLength: 140)
        // Collapse repeated separators left by empty `{window}`
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "._- "))

        if out.isEmpty {
            out = "Clipo_\(dateStr)_\(timeStr)"
        }

        if !ext.isEmpty && !hasExtToken {
            out = "\(out).\(ext)"
        }
        return out
    }

    public static func sanitizeSegment(_ raw: String, maxLength: Int = 48) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t\0")
        let replaced = trimmed.unicodeScalars.map { forbidden.contains($0) ? Character("_") : Character($0) }
        var str = String(replaced)
        while str.contains("  ") { str = str.replacingOccurrences(of: "  ", with: " ") }
        if str.count > maxLength {
            str = String(str.prefix(maxLength))
        }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
