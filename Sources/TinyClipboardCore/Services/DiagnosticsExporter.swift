import Foundation

/// Lightweight thread-safe in-memory ring buffer for diagnostic events (no clipboard contents stored).
public final class DiagnosticLog: @unchecked Sendable {
    public static let shared = DiagnosticLog()

    private let lock = NSLock()
    private var entries: [String] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 200) {
        self.maxEntries = max(20, maxEntries)
    }

    public func record(_ category: String, _ message: String) {
        let ts = Self.isoFormatter.string(from: Date())
        let line = "[\(ts)] [\(category)] \(message)"
        lock.lock()
        entries.append(line)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        lock.unlock()
    }

    public func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}

public struct DiagnosticsReport: Codable, Sendable {
    public let generatedAt: String
    public let appVersion: String
    public let buildChannel: String
    public let osVersion: String
    public let totalItems: Int
    public let pinnedItems: Int
    public let imageItems: Int
    public let taggedItems: Int
    public let annotationHistoryCount: Int
    public let accessibilityTrusted: Bool
    public let screenRecordingTrusted: Bool
    public let isMonitoringPaused: Bool
    public let skipsUniversalClipboard: Bool
    public let maxHistoryCount: Int
    public let retentionDays: Int
    public let recentEvents: [String]

    public init(
        generatedAt: String = ISO8601DateFormatter().string(from: Date()),
        appVersion: String,
        buildChannel: String,
        osVersion: String,
        totalItems: Int,
        pinnedItems: Int,
        imageItems: Int,
        taggedItems: Int,
        annotationHistoryCount: Int,
        accessibilityTrusted: Bool,
        screenRecordingTrusted: Bool,
        isMonitoringPaused: Bool,
        skipsUniversalClipboard: Bool,
        maxHistoryCount: Int,
        retentionDays: Int,
        recentEvents: [String]
    ) {
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.buildChannel = buildChannel
        self.osVersion = osVersion
        self.totalItems = totalItems
        self.pinnedItems = pinnedItems
        self.imageItems = imageItems
        self.taggedItems = taggedItems
        self.annotationHistoryCount = annotationHistoryCount
        self.accessibilityTrusted = accessibilityTrusted
        self.screenRecordingTrusted = screenRecordingTrusted
        self.isMonitoringPaused = isMonitoringPaused
        self.skipsUniversalClipboard = skipsUniversalClipboard
        self.maxHistoryCount = maxHistoryCount
        self.retentionDays = retentionDays
        self.recentEvents = recentEvents
    }

    /// Exports a sanitized JSON report containing zero clipboard contents or secrets.
    public func toJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
