import AppKit
import Foundation
import TinyClipboardCore

/// FIFO sequential paste queue allowing users to enqueue multiple clipboard items
/// and paste them one by one into a target app (with graceful copy-only fallback in App Store builds).
@MainActor
public final class PasteQueueManager: ObservableObject {
    @Published public private(set) var queue: [ClipboardItem] = []

    public var isEmpty: Bool { queue.isEmpty }
    public var count: Int { queue.count }
    public var nextItem: ClipboardItem? { queue.first }

    public init() {}

    public func enqueue(_ item: ClipboardItem) {
        if !queue.contains(where: { $0.id == item.id }) {
            queue.append(item)
        }
    }

    public func enqueueAll(_ items: [ClipboardItem]) {
        for item in items {
            enqueue(item)
        }
    }

    @discardableResult
    public func dequeueNext() -> ClipboardItem? {
        guard !queue.isEmpty else { return nil }
        return queue.removeFirst()
    }

    public func remove(id: UUID) {
        queue.removeAll { $0.id == id }
    }

    public func clear() {
        queue.removeAll()
    }
}
