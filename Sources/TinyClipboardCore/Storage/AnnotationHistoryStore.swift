import Foundation

public struct AnnotationHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let baseImageRelativePath: String
    public let annotations: [AnnotationItem]
    public let imageWidth: Int
    public let imageHeight: Int
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        baseImageRelativePath: String,
        annotations: [AnnotationItem],
        imageWidth: Int,
        imageHeight: Int,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.baseImageRelativePath = baseImageRelativePath
        self.annotations = annotations
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.updatedAt = updatedAt
    }
}

/// Persists recent annotation projects (base PNG + vector annotations JSON)
/// so users can reopen and continue editing annotations instead of restarting from scratch.
public final class AnnotationHistoryStore: @unchecked Sendable {
    private let lock = NSLock()
    private let baseDirectory: URL
    private let manifestURL: URL
    private let maxEntries: Int

    public init(baseDirectory: URL, maxEntries: Int = 20) throws {
        self.baseDirectory = baseDirectory.appendingPathComponent("annotation_history", isDirectory: true)
        self.manifestURL = self.baseDirectory.appendingPathComponent("manifest.json")
        self.maxEntries = max(1, maxEntries)
        try FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    public func listEntries() -> [AnnotationHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return loadEntriesUnlocked().sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    public func saveProject(
        id: UUID = UUID(),
        title: String,
        basePNGData: Data,
        annotations: [AnnotationItem],
        imageWidth: Int,
        imageHeight: Int,
        now: Date = Date()
    ) throws -> AnnotationHistoryEntry {
        lock.lock()
        defer { lock.unlock() }

        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let fileName = "\(id.uuidString).png"
        let imgURL = baseDirectory.appendingPathComponent(fileName)
        try basePNGData.write(to: imgURL, options: .atomic)

        var entries = loadEntriesUnlocked()
        entries.removeAll { $0.id == id }
        let entry = AnnotationHistoryEntry(
            id: id,
            title: title,
            baseImageRelativePath: fileName,
            annotations: annotations,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            updatedAt: now
        )
        entries.insert(entry, at: 0)

        if entries.count > maxEntries {
            let overflow = entries.dropFirst(maxEntries)
            for old in overflow {
                let oldURL = baseDirectory.appendingPathComponent(old.baseImageRelativePath)
                try? FileManager.default.removeItem(at: oldURL)
            }
            entries = Array(entries.prefix(maxEntries))
        }

        try persistEntriesUnlocked(entries)
        return entry
    }

    public func baseImageURL(for entry: AnnotationHistoryEntry) -> URL {
        baseDirectory.appendingPathComponent(entry.baseImageRelativePath)
    }

    public func deleteEntry(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadEntriesUnlocked()
        if let idx = entries.firstIndex(where: { $0.id == id }) {
            let removed = entries.remove(at: idx)
            let oldURL = baseDirectory.appendingPathComponent(removed.baseImageRelativePath)
            try? FileManager.default.removeItem(at: oldURL)
            try? persistEntriesUnlocked(entries)
        }
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        let entries = loadEntriesUnlocked()
        for entry in entries {
            let oldURL = baseDirectory.appendingPathComponent(entry.baseImageRelativePath)
            try? FileManager.default.removeItem(at: oldURL)
        }
        try? persistEntriesUnlocked([])
    }

    private func loadEntriesUnlocked() -> [AnnotationHistoryEntry] {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([AnnotationHistoryEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistEntriesUnlocked(_ entries: [AnnotationHistoryEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: manifestURL, options: .atomic)
    }
}
