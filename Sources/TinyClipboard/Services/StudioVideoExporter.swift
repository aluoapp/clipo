import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import TinyClipboardCore
import UniformTypeIdentifiers

public enum StudioExportError: LocalizedError {
    case missingSourceVideo
    case emptyTimeline
    case encoderFailed(String)
    case gifDestinationFailed

    public var errorDescription: String? {
        switch self {
        case .missingSourceVideo: return "Source recording file is missing."
        case .emptyTimeline: return "No kept duration remains after trimming."
        case .encoderFailed(let msg): return "Video export failed: \(msg)"
        case .gifDestinationFailed: return "Failed to create GIF image destination."
        }
    }
}

// MARK: - Shared Frame Renderer (100% WYSIWYG Preview & Export)

public enum StudioFrameRenderer {
    /// Renders a single composited Studio Mode frame at `sourceTime` into a `CGContext`
    /// configured in standard bottom-left CoreGraphics space (width x height = `layout.outputSize`).
    public static func renderFrame(
        videoFrame: CGImage,
        sourceTime: TimeInterval,
        project: RecordingProject,
        smoothedTrack: [(t: TimeInterval, x: Double, y: Double)],
        layout: StudioCanvasLayout,
        into ctx: CGContext
    ) {
        let outW = layout.outputSize.width
        let outH = layout.outputSize.height
        let settings = project.studioSettings
        let bg = settings.background

        ctx.saveGState()
        // Flip into top-left origin coordinate space so layout, cursor, ripple, and HUD align cleanly.
        ctx.translateBy(x: 0, y: outH)
        ctx.scaleBy(x: 1, y: -1)

        // 1. Background (reuses Clipo's procedural 11-gradient presets)
        let fullRect = CGRect(x: 0, y: 0, width: outW, height: outH)
        drawBackdrop(bg: bg, rect: fullRect, in: ctx)

        // 2. Soft drop shadow behind framed video
        let frameRect = layout.videoFrameRect
        let corner = max(0, min(layout.cornerRadius, min(frameRect.width, frameRect.height) * 0.5))
        let framePath = CGPath(roundedRect: frameRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        if layout.shadowRadius > 0.5 && bg.preset != .none {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: min(24, layout.shadowRadius * 0.42)),
                blur: layout.shadowRadius * 1.15,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
            )
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1))
            ctx.addPath(framePath)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 3. Clip to rounded video frame & draw zoomed/cropped source video
        ctx.saveGState()
        ctx.addPath(framePath)
        ctx.clip()

        let activeZooms = settings.autoZoomEnabled ? project.zoomSegments : project.zoomSegments.filter { !$0.isAuto }
        let camera = RecordingMotionEngine.evaluateCamera(at: sourceTime, segments: activeZooms)

        // Map normalized top-left cropRect onto source CGImage pixels
        let srcW = CGFloat(videoFrame.width)
        let srcH = CGFloat(videoFrame.height)
        let cropPixelRect = CGRect(
            x: camera.cropRect.origin.x * srcW,
            y: camera.cropRect.origin.y * srcH,
            width: max(1, camera.cropRect.width * srcW),
            height: max(1, camera.cropRect.height * srcH)
        ).integral

        let cropped = videoFrame.cropping(to: cropPixelRect) ?? videoFrame

        // Draw CGImage upright inside flipped context by flipping locally
        ctx.saveGState()
        ctx.translateBy(x: frameRect.minX, y: frameRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(origin: .zero, size: frameRect.size))
        ctx.restoreGState()

        // Helper mapping normalized video coordinate (0...1, top-left) -> output pixel coordinate
        func mapPoint(normX: Double, normY: Double) -> CGPoint {
            let localX = (normX - camera.cropRect.minX) / max(0.0001, camera.cropRect.width)
            let localY = (normY - camera.cropRect.minY) / max(0.0001, camera.cropRect.height)
            return CGPoint(
                x: frameRect.minX + CGFloat(localX) * frameRect.width,
                y: frameRect.minY + CGFloat(localY) * frameRect.height
            )
        }

        // 4. Click Ripple
        if settings.clickRippleEnabled,
           let ripple = RecordingMotionEngine.activeClickRipple(at: sourceTime, events: project.events) {
            let center = mapPoint(normX: ripple.x, normY: ripple.y)
            let eased = RecordingMotionEngine.smootherStep(ripple.progress)
            let baseRadius = max(14, min(frameRect.width, frameRect.height) * 0.032) * CGFloat(settings.cursorScale)
            let radius = baseRadius * CGFloat(0.45 + eased * 1.45)
            let alpha = CGFloat((1.0 - ripple.progress) * 0.72)
            let strokeColor = ripple.isRightClick
                ? CGColor(red: 1.0, green: 0.62, blue: 0.22, alpha: alpha)
                : CGColor(red: 0.30, green: 0.68, blue: 1.0, alpha: alpha)
            let fillColor = ripple.isRightClick
                ? CGColor(red: 1.0, green: 0.62, blue: 0.22, alpha: alpha * 0.22)
                : CGColor(red: 0.30, green: 0.68, blue: 1.0, alpha: alpha * 0.22)

            ctx.saveGState()
            let oval = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(fillColor)
            ctx.fillEllipse(in: oval)
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(max(2.0, frameRect.width * 0.0024))
            ctx.strokeEllipse(in: oval)
            ctx.restoreGState()
        }

        // 5. High-DPI Smoothed Vector Cursor (only when system cursor was hidden during capture to avoid double cursor!)
        if project.cursorWasHiddenDuringCapture,
           let sample = RecordingMotionEngine.sampleCursor(
               at: sourceTime,
               smoothedTrack: settings.cursorSmoothingEnabled ? smoothedTrack : rawTrack(from: project.events),
               events: project.events,
               autoHideIdle: settings.autoHideIdleCursor
           ),
           sample.alpha > 0.01 {
            let pt = mapPoint(normX: sample.x, normY: sample.y)
            let baseSize = max(18, min(frameRect.width, frameRect.height) * 0.026) * CGFloat(settings.cursorScale)
            drawVectorArrowCursor(at: pt, size: baseSize, alpha: CGFloat(sample.alpha), in: ctx)
        }

        // 6. Subtle Keystroke HUD Pill
        if settings.keystrokeHUDEnabled,
           let hud = RecordingMotionEngine.activeKeystrokeHUD(at: sourceTime, events: project.events),
           hud.alpha > 0.02 {
            drawKeystrokePill(label: hud.label, alpha: CGFloat(hud.alpha), in: frameRect, ctx: ctx)
        }

        ctx.restoreGState() // End rounded clip

        // Subtle inner rim highlight for polished frame separation
        if bg.preset != .none {
            ctx.saveGState()
            ctx.addPath(framePath)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
            ctx.setLineWidth(max(1.0, outW * 0.001))
            ctx.strokePath()
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    public static func renderCGImage(
        videoFrame: CGImage,
        sourceTime: TimeInterval,
        project: RecordingProject,
        smoothedTrack: [(t: TimeInterval, x: Double, y: Double)],
        maxPreviewWidth: CGFloat? = nil
    ) -> CGImage? {
        var layout = RecordingMotionEngine.computeCanvasLayout(
            sourceSize: CGSize(width: videoFrame.width, height: videoFrame.height),
            settings: project.studioSettings
        )
        if let maxW = maxPreviewWidth, layout.outputSize.width > maxW {
            let s = maxW / layout.outputSize.width
            let w = CGFloat(max(2, Int(layout.outputSize.width * s) & ~1))
            let h = CGFloat(max(2, Int(layout.outputSize.height * s) & ~1))
            let sx = w / layout.outputSize.width
            let sy = h / layout.outputSize.height
            layout = StudioCanvasLayout(
                outputSize: CGSize(width: w, height: h),
                videoFrameRect: CGRect(
                    x: layout.videoFrameRect.origin.x * sx,
                    y: layout.videoFrameRect.origin.y * sy,
                    width: layout.videoFrameRect.width * sx,
                    height: layout.videoFrameRect.height * sy
                ),
                cornerRadius: layout.cornerRadius * sx,
                shadowRadius: layout.shadowRadius * sx,
                padding: layout.padding * sx
            )
        }

        let w = max(2, Int(layout.outputSize.width))
        let h = max(2, Int(layout.outputSize.height))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        renderFrame(videoFrame: videoFrame, sourceTime: sourceTime, project: project, smoothedTrack: smoothedTrack, layout: layout, into: ctx)
        return ctx.makeImage()
    }

    private static func rawTrack(from events: [RecordedCursorEvent]) -> [(t: TimeInterval, x: Double, y: Double)] {
        events
            .filter { $0.kind == .move || $0.kind == .leftDown || $0.kind == .leftUp || $0.kind == .rightDown || $0.kind == .rightUp }
            .sorted { $0.t < $1.t }
            .map { ($0.t, $0.x, $0.y) }
    }

    private static func drawBackdrop(bg: ScreenshotBackgroundSettings, rect: CGRect, in ctx: CGContext) {
        switch bg.preset {
        case .none:
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(rect)
        case .transparent:
            // MP4/H.264 doesn't support alpha — render an elegant dark studio slate
            ctx.setFillColor(CGColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 1))
            ctx.fill(rect)
        case .solid:
            ctx.setFillColor(bg.customSolidColor.cgColor)
            ctx.fill(rect)
        default:
            if let pair = bg.preset.gradientColors,
               let gradient = CGGradient(
                   colorsSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                   colors: [pair.start.cgColor, pair.end.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: rect.minX, y: rect.minY),
                    end: CGPoint(x: rect.maxX, y: rect.maxY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            } else {
                ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1))
                ctx.fill(rect)
            }
        }
    }

    private static func drawVectorArrowCursor(at tip: CGPoint, size: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: tip.x, y: tip.y)
        let s = size / 24.0
        ctx.scaleBy(x: s, y: s)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: 20))
        path.addLine(to: CGPoint(x: 5.2, y: 15.2))
        path.addLine(to: CGPoint(x: 9.0, y: 23.0))
        path.addLine(to: CGPoint(x: 12.2, y: 21.5))
        path.addLine(to: CGPoint(x: 8.5, y: 13.8))
        path.addLine(to: CGPoint(x: 14.8, y: 13.8))
        path.closeSubpath()

        ctx.setShadow(offset: CGSize(width: 0.8, height: 1.8), blur: 3.5, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0))
        ctx.fillPath()

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
        ctx.setLineWidth(1.5)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawKeystrokePill(label: String, alpha: CGFloat, in frameRect: CGRect, ctx: CGContext) {
        let fontSize = max(16, min(40, frameRect.height * 0.036))
        let font = CTFontCreateWithName("SFProDisplay-Semibold" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        let padX = fontSize * 0.72
        let padY = fontSize * 0.36
        let pillW = bounds.width + padX * 2
        let pillH = bounds.height + padY * 2
        let pillRect = CGRect(
            x: frameRect.midX - pillW * 0.5,
            y: frameRect.maxY - pillH - frameRect.height * 0.06,
            width: pillW,
            height: pillH
        )

        ctx.saveGState()
        ctx.setAlpha(alpha)
        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 16, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.4))
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.84))
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
        ctx.setLineWidth(1.2)
        ctx.strokePath()

        // Draw CTLine upright
        ctx.translateBy(x: pillRect.minX + padX - bounds.minX, y: pillRect.maxY - padY + bounds.minY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

// MARK: - Studio Video & GIF Exporter

public enum StudioVideoExporter {
    public static func generateThumbnail(
        project: RecordingProject,
        projectDir: URL,
        at sourceTime: TimeInterval = 0,
        maxWidth: CGFloat = 640
    ) async -> CGImage? {
        let videoURL = project.rawVideoURL(in: projectDir)
        let asset = AVURLAsset(url: videoURL)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .init(seconds: 0.1, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = .init(seconds: 0.1, preferredTimescale: 600)
        let time = CMTime(seconds: max(0, min(project.duration, sourceTime)), preferredTimescale: 600)
        guard let rawFrame = try? await gen.image(at: time).image else { return nil }
        let track = RecordingMotionEngine.buildSmoothedCursorTrack(
            events: project.events,
            duration: project.duration,
            smoothness: project.studioSettings.cursorSmoothness
        )
        return StudioFrameRenderer.renderCGImage(
            videoFrame: rawFrame,
            sourceTime: sourceTime,
            project: project,
            smoothedTrack: track,
            maxPreviewWidth: maxWidth
        )
    }

    /// Exports a full Studio Mode MP4 (with background, auto-zoom, spring cursor, ripples, keystroke HUD, trims & mixed audio).
    public static func exportMP4(
        project: RecordingProject,
        projectDir: URL,
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let rawURL = project.rawVideoURL(in: projectDir)
        guard FileManager.default.fileExists(atPath: rawURL.path) else {
            throw StudioExportError.missingSourceVideo
        }

        let kept = RecordingMotionEngine.keptSegments(
            duration: project.duration,
            trimStart: project.trimStart,
            trimEnd: project.trimEnd,
            removedRanges: project.removedRanges
        )
        let totalOutDuration = RecordingMotionEngine.totalOutputDuration(kept: kept)
        guard !kept.isEmpty, totalOutDuration > 0.05 else {
            throw StudioExportError.emptyTimeline
        }

        // First render composited video track to a temp silent MP4
        let tempVideoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipo-studio-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tempVideoURL) }

        let asset = AVURLAsset(url: rawURL)
        let layout = RecordingMotionEngine.computeCanvasLayout(
            sourceSize: CGSize(width: project.videoWidth, height: project.videoHeight),
            settings: project.studioSettings
        )
        let outW = max(2, Int(layout.outputSize.width) & ~1)
        let outH = max(2, Int(layout.outputSize.height) & ~1)
        let fps = max(15, min(60, project.fps))

        let smoothedTrack = RecordingMotionEngine.buildSmoothedCursorTrack(
            events: project.events,
            duration: project.duration,
            smoothness: project.studioSettings.cursorSmoothness
        )

        let writer = try AVAssetWriter(outputURL: tempVideoURL, fileType: .mp4)
        let pixelCount = Double(outW * outH)
        let bitrate = max(3_500_000, min(28_000_000, Int(pixelCount * Double(fps) * 0.14)))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: outW,
            kCVPixelBufferHeightKey as String: outH
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pixelAttrs
        )

        guard writer.canAdd(videoInput) else {
            throw StudioExportError.encoderFailed("Cannot add video track to exporter.")
        }
        writer.add(videoInput)
        guard writer.startWriting() else {
            throw StudioExportError.encoderFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let tol = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        let totalFrames = max(1, Int(ceil(totalOutDuration * Double(fps))))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        for frameIdx in 0..<totalFrames {
            let outTime = Double(frameIdx) / Double(fps)
            guard let srcTime = RecordingMotionEngine.mapOutputTimeToSourceTime(outTime, kept: kept) else { break }

            let cmSrc = CMTime(seconds: srcTime, preferredTimescale: 600)
            guard let rawCG = try? await gen.image(at: cmSrc).image else { continue }

            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }

            var pbOut: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut) == kCVReturnSuccess,
                  let pb = pbOut else { continue }

            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(pb),
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            ) {
                StudioFrameRenderer.renderFrame(
                    videoFrame: rawCG,
                    sourceTime: srcTime,
                    project: project,
                    smoothedTrack: smoothedTrack,
                    layout: layout,
                    into: ctx
                )
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
            adaptor.append(pb, withPresentationTime: pts)
            onProgress(Double(frameIdx + 1) / Double(totalFrames) * 0.88)
        }

        videoInput.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }

        // Remove existing output if overwriting
        try? FileManager.default.removeItem(at: outputURL)

        // Mux audio tracks (if present and unmuted) using AVMutableComposition
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if !project.studioSettings.isMuted && !audioTracks.isEmpty {
            try await muxAudio(
                videoURL: tempVideoURL,
                audioAsset: asset,
                audioTracks: audioTracks,
                keptSegments: kept,
                outputURL: outputURL
            )
        } else {
            try FileManager.default.moveItem(at: tempVideoURL, to: outputURL)
        }
        onProgress(1.0)
    }

    private static func muxAudio(
        videoURL: URL,
        audioAsset: AVURLAsset,
        audioTracks: [AVAssetTrack],
        keptSegments: [RecordingTimeRange],
        outputURL: URL
    ) async throws {
        let comp = AVMutableComposition()
        let vidAsset = AVURLAsset(url: videoURL)
        guard let srcVidTrack = try await vidAsset.loadTracks(withMediaType: .video).first,
              let dstVidTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            try FileManager.default.moveItem(at: videoURL, to: outputURL)
            return
        }
        let vidDur = try await vidAsset.load(.duration)
        try dstVidTrack.insertTimeRange(CMTimeRange(start: .zero, duration: vidDur), of: srcVidTrack, at: .zero)

        // Insert all kept ranges across every recorded audio track (system + mic mixed automatically)
        for srcAudio in audioTracks {
            guard let dstAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            var insertAt: CMTime = .zero
            for seg in keptSegments {
                let start = CMTime(seconds: seg.startTime, preferredTimescale: 600)
                let dur = CMTime(seconds: seg.duration, preferredTimescale: 600)
                try? dstAudio.insertTimeRange(CMTimeRange(start: start, duration: dur), of: srcAudio, at: insertAt)
                insertAt = CMTimeAdd(insertAt, dur)
            }
        }

        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            try FileManager.default.moveItem(at: videoURL, to: outputURL)
            return
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await session.export()

        if session.status != .completed {
            try? FileManager.default.removeItem(at: outputURL)
            try FileManager.default.moveItem(at: videoURL, to: outputURL)
        }
    }

    /// Exports a pure native GIF via ImageIO (zero external dependencies!).
    public static func exportGIF(
        project: RecordingProject,
        projectDir: URL,
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let rawURL = project.rawVideoURL(in: projectDir)
        guard FileManager.default.fileExists(atPath: rawURL.path) else {
            throw StudioExportError.missingSourceVideo
        }

        let kept = RecordingMotionEngine.keptSegments(
            duration: project.duration,
            trimStart: project.trimStart,
            trimEnd: project.trimEnd,
            removedRanges: project.removedRanges
        )
        let totalOutDuration = RecordingMotionEngine.totalOutputDuration(kept: kept)
        guard !kept.isEmpty, totalOutDuration > 0.05 else {
            throw StudioExportError.emptyTimeline
        }

        let gifFPS = max(8, min(24, project.studioSettings.gifFPS))
        let maxWidth = CGFloat(max(480, min(1600, project.studioSettings.gifMaxWidth)))
        let frameDelay = 1.0 / Double(gifFPS)
        let totalFrames = max(1, Int(ceil(totalOutDuration * Double(gifFPS))))

        let asset = AVURLAsset(url: rawURL)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let tol = CMTime(seconds: frameDelay * 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        let smoothedTrack = RecordingMotionEngine.buildSmoothedCursorTrack(
            events: project.events,
            duration: project.duration,
            smoothness: project.studioSettings.cursorSmoothness
        )

        try? FileManager.default.removeItem(at: outputURL)
        guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.gif.identifier as CFString, totalFrames, nil) else {
            throw StudioExportError.gifDestinationFailed
        }

        let gifProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, gifProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime: frameDelay
            ]
        ]

        for idx in 0..<totalFrames {
            let outTime = Double(idx) * frameDelay
            guard let srcTime = RecordingMotionEngine.mapOutputTimeToSourceTime(outTime, kept: kept) else { break }
            let cmSrc = CMTime(seconds: srcTime, preferredTimescale: 600)
            guard let rawCG = try? await gen.image(at: cmSrc).image else { continue }
            guard let composited = StudioFrameRenderer.renderCGImage(
                videoFrame: rawCG,
                sourceTime: srcTime,
                project: project,
                smoothedTrack: smoothedTrack,
                maxPreviewWidth: maxWidth
            ) else { continue }

            CGImageDestinationAddImage(dest, composited, frameProps as CFDictionary)
            onProgress(Double(idx + 1) / Double(totalFrames))
        }

        guard CGImageDestinationFinalize(dest) else {
            throw StudioExportError.gifDestinationFailed
        }
        onProgress(1.0)
    }
}
