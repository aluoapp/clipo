import CoreGraphics
import Foundation

// MARK: - Evaluated Motion States

public struct CameraViewportState: Equatable, Sendable {
    /// Normalized crop rectangle `[0, 1] x [0, 1]` in top-left video coordinates.
    public let cropRect: CGRect
    public let scale: Double
    public let centerX: Double
    public let centerY: Double

    public init(cropRect: CGRect, scale: Double, centerX: Double, centerY: Double) {
        self.cropRect = cropRect
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
    }

    public static let identity = CameraViewportState(
        cropRect: CGRect(x: 0, y: 0, width: 1, height: 1),
        scale: 1.0,
        centerX: 0.5,
        centerY: 0.5
    )
}

public struct CursorRenderSample: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let alpha: Double

    public init(x: Double, y: Double, alpha: Double) {
        self.x = x
        self.y = y
        self.alpha = alpha
    }
}

public struct ClickRippleSample: Equatable, Sendable {
    public let x: Double
    public let y: Double
    /// `0.0` at click instant, `1.0` when ripple completes.
    public let progress: Double
    public let isRightClick: Bool

    public init(x: Double, y: Double, progress: Double, isRightClick: Bool) {
        self.x = x
        self.y = y
        self.progress = progress
        self.isRightClick = isRightClick
    }
}

public struct KeystrokeHUDSample: Equatable, Sendable {
    public let label: String
    public let alpha: Double

    public init(label: String, alpha: Double) {
        self.label = label
        self.alpha = alpha
    }
}

public struct StudioCanvasLayout: Equatable, Sendable {
    public let outputSize: CGSize
    public let videoFrameRect: CGRect
    public let cornerRadius: CGFloat
    public let shadowRadius: CGFloat
    public let padding: CGFloat

    public init(
        outputSize: CGSize,
        videoFrameRect: CGRect,
        cornerRadius: CGFloat,
        shadowRadius: CGFloat,
        padding: CGFloat
    ) {
        self.outputSize = outputSize
        self.videoFrameRect = videoFrameRect
        self.cornerRadius = cornerRadius
        self.shadowRadius = shadowRadius
        self.padding = padding
    }
}

// MARK: - RecordingMotionEngine

/// Pure, deterministic motion engine bringing Screen Studio-style auto-zoom,
/// critically-damped spring cursor smoothing, click ripples, idle cursor auto-hide,
/// keystroke HUD timing, and non-destructive timeline cuts to Clipo with zero external deps.
public enum RecordingMotionEngine {

    // MARK: 1. Smoothstep Easing

    /// Quintic smoothstep (zero 1st & 2nd derivative at endpoints) for cinematic camera moves.
    public static func smootherStep(_ raw: Double) -> Double {
        let t = max(0.0, min(1.0, raw))
        return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    // MARK: 2. Auto-Zoom Segment Generation (Click Clustering)

    /// Generates smooth zoom segments around recorded click clusters.
    /// Nearby clicks within `mergeGap` seconds are grouped into a single segment with an averaged
    /// focal centroid so the camera glides cleanly instead of jolting on every click.
    public static func generateAutoZoomSegments(
        from events: [RecordedCursorEvent],
        duration: TimeInterval,
        zoomScale: Double = 1.75,
        preLead: TimeInterval = 0.35,
        tailHold: TimeInterval = 1.15,
        mergeGap: TimeInterval = 2.4,
        minSegmentDuration: TimeInterval = 1.65
    ) -> [ZoomSegment] {
        guard duration >= 0.8 else { return [] }
        let clicks = events
            .filter { $0.kind == .leftDown || $0.kind == .rightDown }
            .sorted { $0.t < $1.t }
        guard !clicks.isEmpty else { return [] }

        struct Cluster {
            var start: TimeInterval
            var end: TimeInterval
            var sumX: Double
            var sumY: Double
            var count: Int
        }

        var clusters: [Cluster] = []
        for click in clicks {
            if let lastIdx = clusters.indices.last {
                let gap = click.t - clusters[lastIdx].end
                let avgX = clusters[lastIdx].sumX / Double(clusters[lastIdx].count)
                let avgY = clusters[lastIdx].sumY / Double(clusters[lastIdx].count)
                let dist = hypot(click.x - avgX, click.y - avgY)

                // Merge clicks that happen close in time and reasonably close on screen.
                if gap <= mergeGap && dist <= 0.42 {
                    clusters[lastIdx].end = click.t
                    clusters[lastIdx].sumX += click.x
                    clusters[lastIdx].sumY += click.y
                    clusters[lastIdx].count += 1
                    continue
                }
            }
            clusters.append(Cluster(start: click.t, end: click.t, sumX: click.x, sumY: click.y, count: 1))
        }

        let clampedScale = max(1.15, min(3.0, zoomScale))
        var segments: [ZoomSegment] = []

        for cluster in clusters {
            let cx = cluster.sumX / Double(cluster.count)
            let cy = cluster.sumY / Double(cluster.count)
            var s = max(0, cluster.start - preLead)
            var e = min(duration, cluster.end + tailHold)

            if e - s < minSegmentDuration {
                let needed = minSegmentDuration - (e - s)
                s = max(0, s - needed * 0.25)
                e = min(duration, s + minSegmentDuration)
                if e - s < minSegmentDuration {
                    s = max(0, e - minSegmentDuration)
                }
            }

            if let prev = segments.last, s < prev.endTime + 0.15 {
                // Blend overlapping segments into one smooth hold if close, otherwise trim cleanly.
                let dist = hypot(cx - prev.centerX, cy - prev.centerY)
                if dist <= 0.30 {
                    segments[segments.count - 1].endTime = max(prev.endTime, e)
                    segments[segments.count - 1].centerX = (prev.centerX + cx) * 0.5
                    segments[segments.count - 1].centerY = (prev.centerY + cy) * 0.5
                    continue
                } else {
                    s = prev.endTime + 0.15
                }
            }

            if e - s >= 0.45 {
                segments.append(ZoomSegment(
                    startTime: s,
                    endTime: e,
                    centerX: cx,
                    centerY: cy,
                    scale: clampedScale,
                    isAuto: true
                ))
            }
        }

        return segments
    }

    // MARK: 3. Camera Viewport Evaluation

    /// Evaluates the zoomed viewport rectangle at `time`, strictly clamped to `[0, 1] x [0, 1]`
    /// so no out-of-bounds black bars ever appear during zoom-in/out transitions.
    public static func evaluateCamera(
        at time: TimeInterval,
        segments: [ZoomSegment],
        transitionIn: TimeInterval = 0.52,
        transitionOut: TimeInterval = 0.62
    ) -> CameraViewportState {
        guard !segments.isEmpty else { return .identity }

        var activeScale = 1.0
        var activeCX = 0.5
        var activeCY = 0.5
        var bestWeight = 0.0

        for seg in segments {
            let effIn = min(transitionIn, seg.duration * 0.45)
            let effOut = min(transitionOut, seg.duration * 0.45)
            guard time >= seg.startTime && time <= seg.endTime else { continue }

            let rawWeight: Double
            if effIn > 0 && time < seg.startTime + effIn {
                rawWeight = (time - seg.startTime) / effIn
            } else if effOut > 0 && time > seg.endTime - effOut {
                rawWeight = (seg.endTime - time) / effOut
            } else {
                rawWeight = 1.0
            }

            let weight = smootherStep(rawWeight)
            if weight > bestWeight {
                bestWeight = weight
                activeScale = 1.0 + (seg.scale - 1.0) * weight
                activeCX = 0.5 + (seg.centerX - 0.5) * weight
                activeCY = 0.5 + (seg.centerY - 0.5) * weight
            }
        }

        guard activeScale > 1.001 else { return .identity }

        let cropW = 1.0 / activeScale
        let cropH = 1.0 / activeScale
        let originX = max(0.0, min(1.0 - cropW, activeCX - cropW * 0.5))
        let originY = max(0.0, min(1.0 - cropH, activeCY - cropH * 0.5))

        return CameraViewportState(
            cropRect: CGRect(x: originX, y: originY, width: cropW, height: cropH),
            scale: activeScale,
            centerX: originX + cropW * 0.5,
            centerY: originY + cropH * 0.5
        )
    }

    // MARK: 4. Critically-Damped Spring Cursor Trajectory

    /// Pre-computes a smoothed cursor trajectory sampled at `sampleRate` Hz using a
    /// critically-damped 2nd-order spring filter. Deterministic for scrubbing & export.
    public static func buildSmoothedCursorTrack(
        events: [RecordedCursorEvent],
        duration: TimeInterval,
        smoothness: Double = 0.72,
        sampleRate: Double = 120.0
    ) -> [(t: TimeInterval, x: Double, y: Double)] {
        let motionEvents = events
            .filter { $0.kind == .move || $0.kind == .leftDown || $0.kind == .leftUp || $0.kind == .rightDown || $0.kind == .rightUp }
            .sorted { $0.t < $1.t }
        guard let first = motionEvents.first, duration > 0 else { return [] }

        let clampedRate = max(30.0, min(240.0, sampleRate))
        let dt = 1.0 / clampedRate
        let stepCount = max(2, Int(ceil(duration * clampedRate)) + 1)

        // Map smoothness [0, 1] -> spring natural frequency omega [36, 10] rad/s
        let clampedSmooth = max(0.0, min(1.0, smoothness))
        let omega = 36.0 - clampedSmooth * 26.0
        let omegaSq = omega * omega

        var x = first.x
        var y = first.y
        var vx = 0.0
        var vy = 0.0
        var targetIdx = 0
        var tx = first.x
        var ty = first.y

        var samples: [(t: TimeInterval, x: Double, y: Double)] = []
        samples.reserveCapacity(stepCount)

        for i in 0..<stepCount {
            let t = min(duration, Double(i) * dt)
            while targetIdx + 1 < motionEvents.count && motionEvents[targetIdx + 1].t <= t {
                targetIdx += 1
            }
            if targetIdx + 1 < motionEvents.count {
                let e0 = motionEvents[targetIdx]
                let e1 = motionEvents[targetIdx + 1]
                let span = e1.t - e0.t
                if span > 0.0001 && t >= e0.t {
                    let frac = max(0, min(1, (t - e0.t) / span))
                    tx = e0.x + (e1.x - e0.x) * frac
                    ty = e0.y + (e1.y - e0.y) * frac
                } else {
                    tx = e0.x
                    ty = e0.y
                }
            } else {
                tx = motionEvents[targetIdx].x
                ty = motionEvents[targetIdx].y
            }

            if clampedSmooth <= 0.02 {
                x = tx
                y = ty
            } else {
                // Symplectic Euler integration of critically-damped spring: a = w^2*(target - x) - 2*w*v
                let ax = omegaSq * (tx - x) - 2.0 * omega * vx
                let ay = omegaSq * (ty - y) - 2.0 * omega * vy
                vx += ax * dt
                vy += ay * dt
                x = max(0.0, min(1.0, x + vx * dt))
                y = max(0.0, min(1.0, y + vy * dt))
            }

            samples.append((t: t, x: x, y: y))
        }
        return samples
    }

    /// Samples the precomputed cursor track at `time` via binary search + linear interpolation.
    public static func sampleCursor(
        at time: TimeInterval,
        smoothedTrack: [(t: TimeInterval, x: Double, y: Double)],
        events: [RecordedCursorEvent],
        autoHideIdle: Bool,
        idleDelay: TimeInterval = 1.6,
        fadeDuration: TimeInterval = 0.35
    ) -> CursorRenderSample? {
        guard !smoothedTrack.isEmpty else { return nil }

        let alpha = idleCursorAlpha(
            at: time,
            events: events,
            autoHide: autoHideIdle,
            idleDelay: idleDelay,
            fadeDuration: fadeDuration
        )

        if time <= smoothedTrack[0].t {
            return CursorRenderSample(x: smoothedTrack[0].x, y: smoothedTrack[0].y, alpha: alpha)
        }
        if let last = smoothedTrack.last, time >= last.t {
            return CursorRenderSample(x: last.x, y: last.y, alpha: alpha)
        }

        // Binary search
        var lo = 0
        var hi = smoothedTrack.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if smoothedTrack[mid].t <= time {
                lo = mid
            } else {
                hi = mid
            }
        }
        let s0 = smoothedTrack[lo]
        let s1 = smoothedTrack[hi]
        let span = max(0.0001, s1.t - s0.t)
        let frac = max(0, min(1, (time - s0.t) / span))
        return CursorRenderSample(
            x: s0.x + (s1.x - s0.x) * frac,
            y: s0.y + (s1.y - s0.y) * frac,
            alpha: alpha
        )
    }

    /// Computes cursor opacity based on time since last meaningful pointer movement or click.
    public static func idleCursorAlpha(
        at time: TimeInterval,
        events: [RecordedCursorEvent],
        autoHide: Bool,
        idleDelay: TimeInterval = 1.6,
        fadeDuration: TimeInterval = 0.35
    ) -> Double {
        guard autoHide else { return 1.0 }
        let relevant = events.filter {
            $0.t <= time && ($0.kind == .move || $0.kind == .leftDown || $0.kind == .rightDown || $0.kind == .scroll)
        }
        guard !relevant.isEmpty else { return 0.0 }

        var lastActiveTime = relevant[0].t
        var prevX = relevant[0].x
        var prevY = relevant[0].y

        for ev in relevant.dropFirst() {
            if ev.kind == .leftDown || ev.kind == .rightDown || ev.kind == .scroll {
                lastActiveTime = ev.t
                prevX = ev.x
                prevY = ev.y
            } else if hypot(ev.x - prevX, ev.y - prevY) >= 0.003 {
                lastActiveTime = ev.t
                prevX = ev.x
                prevY = ev.y
            }
        }

        let idleElapsed = time - lastActiveTime
        if idleElapsed <= idleDelay { return 1.0 }
        if idleElapsed >= idleDelay + fadeDuration { return 0.0 }
        return 1.0 - smootherStep((idleElapsed - idleDelay) / max(0.01, fadeDuration))
    }

    // MARK: 5. Click Ripple & Keystroke HUD

    public static func activeClickRipple(
        at time: TimeInterval,
        events: [RecordedCursorEvent],
        rippleDuration: TimeInterval = 0.44
    ) -> ClickRippleSample? {
        var latest: RecordedCursorEvent?
        for ev in events where (ev.kind == .leftDown || ev.kind == .rightDown) && ev.t <= time {
            if time - ev.t <= rippleDuration {
                latest = ev
            }
        }
        guard let click = latest else { return nil }
        let progress = max(0, min(1, (time - click.t) / max(0.05, rippleDuration)))
        return ClickRippleSample(
            x: click.x,
            y: click.y,
            progress: progress,
            isRightClick: click.kind == .rightDown
        )
    }

    public static func activeKeystrokeHUD(
        at time: TimeInterval,
        events: [RecordedCursorEvent],
        holdDuration: TimeInterval = 0.95,
        fadeDuration: TimeInterval = 0.25
    ) -> KeystrokeHUDSample? {
        var latest: RecordedCursorEvent?
        for ev in events where ev.kind == .keyDown && ev.t <= time && ev.keyLabel != nil {
            if time - ev.t <= holdDuration + fadeDuration {
                latest = ev
            }
        }
        guard let ev = latest, let label = ev.keyLabel, !label.isEmpty else { return nil }
        let elapsed = time - ev.t
        let alpha: Double
        if elapsed <= holdDuration {
            alpha = min(1.0, elapsed / 0.08)
        } else {
            alpha = max(0.0, 1.0 - smootherStep((elapsed - holdDuration) / max(0.01, fadeDuration)))
        }
        return KeystrokeHUDSample(label: label, alpha: alpha)
    }

    // MARK: 6. Non-Destructive Trim & Cut Mapping

    /// Returns merged, sorted kept source intervals within `[trimStart, trimEnd]` minus `removedRanges`.
    public static func keptSegments(
        duration: TimeInterval,
        trimStart: TimeInterval,
        trimEnd: TimeInterval,
        removedRanges: [RecordingTimeRange]
    ) -> [RecordingTimeRange] {
        let lo = max(0, min(duration, trimStart))
        let hi = max(lo, min(duration, trimEnd))
        guard hi > lo + 0.01 else { return [] }

        // Clamp and merge removed ranges inside [lo, hi]
        let clampedRemoved = removedRanges
            .map { (start: max(lo, $0.startTime), end: min(hi, $0.endTime)) }
            .filter { $0.end > $0.start + 0.01 }
            .sorted { $0.start < $1.start }

        var mergedRemoved: [(start: TimeInterval, end: TimeInterval)] = []
        for r in clampedRemoved {
            if let last = mergedRemoved.last, r.start <= last.end + 0.01 {
                mergedRemoved[mergedRemoved.count - 1].end = max(last.end, r.end)
            } else {
                mergedRemoved.append(r)
            }
        }

        var kept: [RecordingTimeRange] = []
        var cursor = lo
        for rem in mergedRemoved {
            if rem.start > cursor + 0.01 {
                kept.append(RecordingTimeRange(startTime: cursor, endTime: rem.start))
            }
            cursor = max(cursor, rem.end)
        }
        if hi > cursor + 0.01 {
            kept.append(RecordingTimeRange(startTime: cursor, endTime: hi))
        }
        return kept
    }

    public static func totalOutputDuration(kept: [RecordingTimeRange]) -> TimeInterval {
        kept.reduce(0) { $0 + $1.duration }
    }

    public static func mapOutputTimeToSourceTime(
        _ outputTime: TimeInterval,
        kept: [RecordingTimeRange]
    ) -> TimeInterval? {
        guard !kept.isEmpty else { return nil }
        var remaining = max(0, outputTime)
        for seg in kept {
            if remaining <= seg.duration {
                return seg.startTime + remaining
            }
            remaining -= seg.duration
        }
        return kept.last?.endTime
    }

    // MARK: 7. Output Canvas Layout (Even Pixel Dimensions for H.264)

    /// Computes output canvas size and framed inner video rect honoring padding & aspect ratio.
    /// Ensures output width and height are even integers (required by H.264/VideoToolbox).
    public static func computeCanvasLayout(
        sourceSize: CGSize,
        settings: RecordingStudioSettings
    ) -> StudioCanvasLayout {
        let srcW = max(2, sourceSize.width)
        let srcH = max(2, sourceSize.height)

        let hasBackdrop = settings.background.preset != .none
        let pad = hasBackdrop ? max(0, settings.background.padding) : 0
        let corner = hasBackdrop ? max(0, settings.background.cornerRadius) : 0
        let shadow = hasBackdrop ? max(0, settings.background.shadowRadius) : 0

        var outW = srcW + pad * 2
        var outH = srcH + pad * 2

        if let targetRatio = settings.aspectRatio.numericRatio {
            let currentRatio = outW / max(1, outH)
            if currentRatio < targetRatio {
                outW = outH * targetRatio
            } else {
                outH = outW / targetRatio
            }
        }

        // Round up to even integers for VideoToolbox H.264 compliance
        let evenW = CGFloat((Int(ceil(outW)) + 1) & ~1)
        let evenH = CGFloat((Int(ceil(outH)) + 1) & ~1)

        let availW = max(2, evenW - pad * 2)
        let availH = max(2, evenH - pad * 2)
        let fitScale = min(availW / srcW, availH / srcH)
        let vidW = srcW * fitScale
        let vidH = srcH * fitScale
        let vidRect = CGRect(
            x: (evenW - vidW) * 0.5,
            y: (evenH - vidH) * 0.5,
            width: vidW,
            height: vidH
        )

        return StudioCanvasLayout(
            outputSize: CGSize(width: evenW, height: evenH),
            videoFrameRect: vidRect,
            cornerRadius: corner * fitScale,
            shadowRadius: shadow,
            padding: pad
        )
    }
}
