import Foundation

public struct WidgetClipboardSnapshotItem: Codable, Equatable, Sendable {
    public let id: String
    public let type: String
    public let title: String
    public let subtitle: String
    public let tags: [String]
    public let isPinned: Bool
    public let updatedAt: TimeInterval

    public init(
        id: String,
        type: String,
        title: String,
        subtitle: String,
        tags: [String],
        isPinned: Bool,
        updatedAt: TimeInterval
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.tags = tags
        self.isPinned = isPinned
        self.updatedAt = updatedAt
    }
}

public struct WidgetClipboardSnapshot: Codable, Equatable, Sendable {
    public let version: Int
    public let generatedAt: TimeInterval
    public let pinnedCount: Int
    public let items: [WidgetClipboardSnapshotItem]

    public init(version: Int = 1, generatedAt: TimeInterval, pinnedCount: Int, items: [WidgetClipboardSnapshotItem]) {
        self.version = version
        self.generatedAt = generatedAt
        self.pinnedCount = pinnedCount
        self.items = items
    }
}

/// Writes a lightweight read-only JSON snapshot of pinned & recent clipboard items
/// for WidgetKit extensions, Shortcuts, or external scripts without exposing SQLite directly.
public final class WidgetSnapshotStore: @unchecked Sendable {
    private let lock = NSLock()
    public let snapshotURL: URL

    public init(snapshotURL: URL) {
        self.snapshotURL = snapshotURL
    }

    @discardableResult
    public func writeSnapshot(from items: [ClipboardItem], maxItems: Int = 12, language: ResolvedLanguage = .zhHans, now: Date = Date()) throws -> WidgetClipboardSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let pinned = items.filter(\.isPinned)
        let selected = Array((pinned + items.filter { !$0.isPinned }).prefix(max(1, maxItems)))
        let mapped = selected.map { item in
            WidgetClipboardSnapshotItem(
                id: item.id.uuidString,
                type: item.type.rawValue,
                title: item.previewTitle(in: language),
                subtitle: item.sourceApp ?? item.formattedSize(in: language),
                tags: item.tags,
                isPinned: item.isPinned,
                updatedAt: item.lastUsedAt.timeIntervalSince1970
            )
        }
        let snapshot = WidgetClipboardSnapshot(
            generatedAt: now.timeIntervalSince1970,
            pinnedCount: pinned.count,
            items: mapped
        )

        let dir = snapshotURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: snapshotURL, options: .atomic)
        return snapshot
    }

    public func readSnapshot() -> WidgetClipboardSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? JSONDecoder().decode(WidgetClipboardSnapshot.self, from: data)
    }
}
