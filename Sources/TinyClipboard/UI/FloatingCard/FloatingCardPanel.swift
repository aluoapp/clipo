import AppKit

/// Always-on-top, non-activating, resizable desktop sticky panel for floating clipboard items.
/// Stays above all normal and full-screen windows without ever stealing focus from the user's active input field.
public final class FloatingCardPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // Must stay false so dragging the card content initiates cross-app NSDraggingSource
        // rather than moving the window. The top titlebar explicitly calls performDrag(with:).
        isMovableByWindowBackground = false
        animationBehavior = .utilityWindow
        minSize = NSSize(width: 210, height: 112)
        maxSize = NSSize(width: 820, height: 680)
    }

    public var onScrollOpacityDelta: ((CGFloat) -> Void)?

    public override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.04)
            if abs(delta) > 0.001 {
                onScrollOpacityDelta?(delta)
                return
            }
        }
        super.scrollWheel(with: event)
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}
