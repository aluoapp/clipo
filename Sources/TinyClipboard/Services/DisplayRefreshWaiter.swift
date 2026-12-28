import AppKit
import CoreVideo
import Foundation

/// Synchronizes capture transitions with the actual display refresh cycle (VSync)
/// instead of relying on hardcoded sleep durations when retiring screenshot overlays.
@MainActor
public enum DisplayRefreshWaiter {
    /// Waits for `frameCount` vertical refresh ticks (up to `timeoutMs` fallback)
    /// so WindowServer finishes compositing away retired overlay windows before capturing.
    public static func wait(frames frameCount: Int = 2, timeoutMs: Int = 120) async {
        let clampedFrames = max(1, min(6, frameCount))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let state = WaitState(targetFrames: clampedFrames, continuation: continuation)

            var displayLink: CVDisplayLink?
            let status = CVDisplayLinkCreateWithActiveCGDisplays(&displayLink)
            guard status == kCVReturnSuccess, let link = displayLink else {
                // Fallback if no display link is available (e.g. headless)
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(min(timeoutMs, 50))) {
                    state.finish()
                }
                return
            }

            state.displayLink = link
            let refcon = Unmanaged.passRetained(state).toOpaque()
            CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, userInfo in
                guard let userInfo else { return kCVReturnSuccess }
                let s = Unmanaged<WaitState>.fromOpaque(userInfo).takeUnretainedValue()
                if s.tickAndShouldFinish() {
                    DispatchQueue.main.async {
                        s.finish()
                    }
                }
                return kCVReturnSuccess
            }, refcon)

            CVDisplayLinkStart(link)

            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
                state.finish()
            }
        }
    }

    private final class WaitState: @unchecked Sendable {
        private let lock = NSLock()
        private let targetFrames: Int
        private var seenFrames: Int = 0
        private var didFinish: Bool = false
        private var continuation: CheckedContinuation<Void, Never>?
        var displayLink: CVDisplayLink?

        init(targetFrames: Int, continuation: CheckedContinuation<Void, Never>) {
            self.targetFrames = targetFrames
            self.continuation = continuation
        }

        func tickAndShouldFinish() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if didFinish { return false }
            seenFrames += 1
            return seenFrames >= targetFrames
        }

        func finish() {
            lock.lock()
            guard !didFinish else {
                lock.unlock()
                return
            }
            didFinish = true
            let cont = continuation
            continuation = nil
            let link = displayLink
            displayLink = nil
            lock.unlock()

            if let link {
                CVDisplayLinkStop(link)
            }
            cont?.resume()
            Unmanaged.passUnretained(self).release()
        }
    }
}
