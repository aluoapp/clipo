import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import TinyClipboardCore

public enum ScreenRecordingTarget: Sendable {
    case area(appKitRect: CGRect)
    case display(displayID: CGDirectDisplayID, appKitRect: CGRect)
    case window(windowID: CGWindowID, appKitRect: CGRect, ownerName: String, title: String)

    public var appKitRect: CGRect {
        switch self {
        case .area(let r), .display(_, let r), .window(_, let r, _, _):
            return r
        }
    }
}

public struct FinishedRecordingResult: Sendable {
    public let projectDirectory: URL
    public let project: RecordingProject
}

public enum ScreenRecordingError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case writerSetupFailed(String)
    case startFailed(String)
    case emptyRecording

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Screen recording permission is required."
        case .displayNotFound: return "Could not locate target display for recording."
        case .writerSetupFailed(let msg): return "Video encoder setup failed: \(msg)"
        case .startFailed(let msg): return "Failed to start screen recording: \(msg)"
        case .emptyRecording: return "Recording ended with no video frames captured."
        }
    }
}

// MARK: - Sample Buffer Processor (Dedicated Serial Queue)

private final class RecordingStreamProcessor: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue: DispatchQueue
    private let assetWriter: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let sysAudioInput: AVAssetWriterInput?
    private let micAudioInput: AVAssetWriterInput?
    private let onError: (Error) -> Void

    private var sessionStarted = false
    private var firstVideoPTS: CMTime = .invalid
    private var lastVideoPTS: CMTime = .zero
    private var isPaused = false
    private var pauseBeganHostTime: CMTime = .invalid
    private var totalPausedOffset: CMTime = .zero
    private var writtenVideoFrames = 0
    private var hasReceivedSysAudio = false
    private var hasReceivedMicAudio = false
    private var isFinalizing = false

    init(
        queue: DispatchQueue,
        assetWriter: AVAssetWriter,
        videoInput: AVAssetWriterInput,
        sysAudioInput: AVAssetWriterInput?,
        micAudioInput: AVAssetWriterInput?,
        onError: @escaping (Error) -> Void
    ) {
        self.queue = queue
        self.assetWriter = assetWriter
        self.videoInput = videoInput
        self.sysAudioInput = sysAudioInput
        self.micAudioInput = micAudioInput
        self.onError = onError
        super.init()
    }

    func setPaused(_ paused: Bool) {
        queue.sync {
            guard isPaused != paused else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            if paused {
                isPaused = true
                pauseBeganHostTime = now
            } else {
                isPaused = false
                if pauseBeganHostTime.isValid {
                    let delta = CMTimeSubtract(now, pauseBeganHostTime)
                    if delta.isValid && delta > .zero {
                        totalPausedOffset = CMTimeAdd(totalPausedOffset, delta)
                    }
                }
                pauseBeganHostTime = .invalid
            }
        }
    }

    func beginFinalize() {
        queue.sync {
            isFinalizing = true
        }
    }

    var stats: (frames: Int, duration: TimeInterval, hasSysAudio: Bool, hasMicAudio: Bool) {
        queue.sync {
            let dur = sessionStarted && lastVideoPTS.isValid
                ? max(0, CMTimeGetSeconds(lastVideoPTS))
                : 0
            return (writtenVideoFrames, dur, hasReceivedSysAudio, hasReceivedMicAudio)
        }
    }

    // SCStreamOutput
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isFinalizing, !isPaused else { return }
        guard sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .screen:
            handleVideoBuffer(sampleBuffer)
        case .audio:
            handleSysAudioBuffer(sampleBuffer)
        default:
            break
        }
    }

    // AVCaptureAudioDataOutputSampleBufferDelegate (Microphone)
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isFinalizing, !isPaused, sessionStarted else { return }
        guard let micAudioInput, micAudioInput.isReadyForMoreMediaData else { return }
        guard sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        guard let rebased = adjustBufferTiming(sampleBuffer, subtracting: firstVideoPTS, pauseOffset: totalPausedOffset) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(rebased)
        guard pts >= .zero else { return }
        if micAudioInput.append(rebased) {
            hasReceivedMicAudio = true
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error)
    }

    private func handleVideoBuffer(_ sampleBuffer: CMSampleBuffer) {
        // Ignore idle/blank frames emitted by SCStream
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        if !sessionStarted {
            guard assetWriter.status == .unknown else { return }
            guard assetWriter.startWriting() else {
                if let err = assetWriter.error { onError(err) }
                return
            }
            firstVideoPTS = rawPTS
            assetWriter.startSession(atSourceTime: .zero)
            sessionStarted = true
        }

        guard videoInput.isReadyForMoreMediaData else { return }
        guard let rebased = adjustBufferTiming(sampleBuffer, subtracting: firstVideoPTS, pauseOffset: totalPausedOffset) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(rebased)
        guard pts.isValid && pts >= .zero else { return }
        if writtenVideoFrames > 0 && pts <= lastVideoPTS { return }

        if videoInput.append(rebased) {
            writtenVideoFrames += 1
            lastVideoPTS = pts
        }
    }

    private func handleSysAudioBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard sessionStarted, let sysAudioInput, sysAudioInput.isReadyForMoreMediaData else { return }
        guard let rebased = adjustBufferTiming(sampleBuffer, subtracting: firstVideoPTS, pauseOffset: totalPausedOffset) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(rebased)
        guard pts.isValid && pts >= .zero else { return }
        if sysAudioInput.append(rebased) {
            hasReceivedSysAudio = true
        }
    }

    private func adjustBufferTiming(
        _ sampleBuffer: CMSampleBuffer,
        subtracting origin: CMTime,
        pauseOffset: CMTime
    ) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else {
            return nil
        }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count) == noErr else {
            return nil
        }
        let totalShift = CMTimeAdd(origin, pauseOffset)
        for i in 0..<timings.count {
            if timings[i].presentationTimeStamp.isValid {
                timings[i].presentationTimeStamp = CMTimeSubtract(timings[i].presentationTimeStamp, totalShift)
            }
            if timings[i].decodeTimeStamp.isValid {
                timings[i].decodeTimeStamp = CMTimeSubtract(timings[i].decodeTimeStamp, totalShift)
            }
        }
        var adjusted: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &adjusted
        )
        return status == noErr ? adjusted : nil
    }
}

// MARK: - Main Recording Service

@MainActor
public final class ScreenRecordingService: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var elapsedSeconds: TimeInterval = 0

    private var activeStream: SCStream?
    private var processor: RecordingStreamProcessor?
    private var assetWriter: AVAssetWriter?
    private var micSession: AVCaptureSession?
    private var streamQueue = DispatchQueue(label: "com.clipo.recording.stream", qos: .userInteractive)

    private var activeProjectID: UUID?
    private var activeProjectDir: URL?
    private var activeTargetRect: CGRect = .zero
    private var activeFormat: RecordingOutputFormat = .mp4
    private var activeVideoSize: (w: Int, h: Int) = (2, 2)
    private var activeFPS: Int = 60
    private var activeSourceApp: String?
    private var activeWindowTitle: String?
    private var cursorWasHiddenDuringCapture = false
    private var studioSettingsSnapshot: RecordingStudioSettings = .default

    // Interaction metadata tracking
    private var recordedEvents: [RecordedCursorEvent] = []
    private var recordingStartHostTime: CFAbsoluteTime = 0
    private var accumulatedPausedWall: TimeInterval = 0
    private var pauseWallStart: CFAbsoluteTime?
    private var pointerSampleTimer: Timer?
    private var uiTimer: Timer?
    private var globalMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localMouseMonitor: Any?

    public var onUnexpectedError: ((Error) -> Void)?

    public init() {}

    public static func recordingsBaseDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Clipo", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    // MARK: - Start Recording

    public func startRecording(
        target: ScreenRecordingTarget,
        format: RecordingOutputFormat,
        fps: Int,
        captureSystemAudio: Bool,
        captureMicrophone: Bool,
        studioSettings: RecordingStudioSettings
    ) async throws {
        guard !isRecording else { return }
        guard ScreenCaptureService.shared.hasScreenRecordingPermission else {
            _ = ScreenCaptureService.shared.requestScreenRecordingPermission()
            throw ScreenRecordingError.permissionDenied
        }

        let targetAppKitRect = target.appKitRect
        guard targetAppKitRect.width >= 40, targetAppKitRect.height >= 40 else {
            throw ScreenRecordingError.displayNotFound
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownPID }

        let targetCenter = CGPoint(x: targetAppKitRect.midX, y: targetAppKitRect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(targetCenter) })
                ?? NSScreen.main ?? NSScreen.screens.first else {
            throw ScreenRecordingError.displayNotFound
        }
        let displayID = ScreenCaptureService.displayID(for: screen)
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw ScreenRecordingError.displayNotFound
        }

        // Build content filter excluding Clipo's entire process so HUD/cards never appear in the recording
        let filter: SCContentFilter
        var sourceApp: String?
        var windowTitle: String?
        var captureRectAppKit = targetAppKitRect

        switch target {
        case .window(let wid, let rect, let owner, let title):
            sourceApp = owner
            windowTitle = title
            captureRectAppKit = rect
            if let scWin = content.windows.first(where: { $0.windowID == wid }) {
                filter = SCContentFilter(desktopIndependentWindow: scWin)
            } else {
                filter = SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])
            }
        case .display(_, let rect):
            captureRectAppKit = rect
            filter = SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])
        case .area(let rect):
            captureRectAppKit = rect
            filter = SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])
        }

        // Calculate output pixel size (even integers for VideoToolbox H.264!)
        let backingScale = min(2.0, max(1.0, screen.backingScaleFactor))
        let rawW = max(64, Int((captureRectAppKit.width * backingScale).rounded()))
        let rawH = max(64, Int((captureRectAppKit.height * backingScale).rounded()))
        // Keep max dimension reasonable for crisp performance (cap long edge at 3840)
        let maxEdge: CGFloat = 3840
        let downscale = min(1.0, maxEdge / max(CGFloat(rawW), CGFloat(rawH)))
        let videoW = max(64, Int(CGFloat(rawW) * downscale)) & ~1
        let videoH = max(64, Int(CGFloat(rawH) * downscale)) & ~1
        let effectiveFPS = max(15, min(60, fps))

        // Prepare project directory
        let projectID = UUID()
        let projectDir = Self.recordingsBaseDirectory().appendingPathComponent(projectID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let rawVideoURL = projectDir.appendingPathComponent("raw.mp4")
        try? FileManager.default.removeItem(at: rawVideoURL)

        // Setup AVAssetWriter (Hardware H.264)
        let writer = try AVAssetWriter(outputURL: rawVideoURL, fileType: .mp4)
        let pixelCount = Double(videoW * videoH)
        let targetBitrate = max(3_500_000, min(28_000_000, Int(pixelCount * Double(effectiveFPS) * 0.14)))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: videoW,
            AVVideoHeightKey: videoH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: effectiveFPS,
                AVVideoMaxKeyFrameIntervalKey: effectiveFPS * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw ScreenRecordingError.writerSetupFailed("Cannot add H.264 video input.")
        }
        writer.add(videoInput)

        // System audio input (optional)
        var sysAudioInput: AVAssetWriterInput?
        if captureSystemAudio {
            let aSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 160_000
            ]
            let inp = AVAssetWriterInput(mediaType: .audio, outputSettings: aSettings)
            inp.expectsMediaDataInRealTime = true
            if writer.canAdd(inp) {
                writer.add(inp)
                sysAudioInput = inp
            }
        }

        // Microphone input (optional)
        var micAudioInput: AVAssetWriterInput?
        var shouldStartMic = false
        if captureMicrophone {
            let micAuthorized = await requestMicrophonePermissionIfNeeded()
            if micAuthorized {
                let mSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 128_000
                ]
                let inp = AVAssetWriterInput(mediaType: .audio, outputSettings: mSettings)
                inp.expectsMediaDataInRealTime = true
                if writer.canAdd(inp) {
                    writer.add(inp)
                    micAudioInput = inp
                    shouldStartMic = true
                }
            }
        }

        // Hide system cursor during capture so Studio Mode draws the crisp spring-smoothed vector cursor!
        let canDrawSyntheticCursor = studioSettings.cursorSmoothingEnabled || studioSettings.clickRippleEnabled
        let hideSystemCursor = canDrawSyntheticCursor

        // SCStreamConfiguration
        let config = SCStreamConfiguration()
        config.width = videoW
        config.height = videoH
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(effectiveFPS))
        config.queueDepth = 6
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = !hideSystemCursor
        config.capturesAudio = (sysAudioInput != nil)
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        // Set sourceRect relative to display origin (Quartz top-left) for area/display targets
        if case .window = target {
            // desktopIndependentWindow captures full window automatically
        } else {
            let displayQuartz = ScreenCaptureService.quartzRect(fromAppKit: screen.frame)
            let areaQuartz = ScreenCaptureService.quartzRect(fromAppKit: captureRectAppKit)
            config.sourceRect = CGRect(
                x: max(0, areaQuartz.origin.x - displayQuartz.origin.x),
                y: max(0, areaQuartz.origin.y - displayQuartz.origin.y),
                width: min(screen.frame.width, areaQuartz.width),
                height: min(screen.frame.height, areaQuartz.height)
            )
        }

        let proc = RecordingStreamProcessor(
            queue: streamQueue,
            assetWriter: writer,
            videoInput: videoInput,
            sysAudioInput: sysAudioInput,
            micAudioInput: micAudioInput,
            onError: { [weak self] err in
                Task { @MainActor [weak self] in
                    self?.onUnexpectedError?(err)
                }
            }
        )

        let stream = SCStream(filter: filter, configuration: config, delegate: proc)
        try stream.addStreamOutput(proc, type: .screen, sampleHandlerQueue: streamQueue)
        if sysAudioInput != nil {
            try stream.addStreamOutput(proc, type: .audio, sampleHandlerQueue: streamQueue)
        }

        // Start microphone capture session if enabled
        if shouldStartMic {
            setupMicrophoneSession(processor: proc)
        }

        // Store session state
        self.activeStream = stream
        self.processor = proc
        self.assetWriter = writer
        self.activeProjectID = projectID
        self.activeProjectDir = projectDir
        self.activeTargetRect = captureRectAppKit
        self.activeFormat = format
        self.activeVideoSize = (videoW, videoH)
        self.activeFPS = effectiveFPS
        self.activeSourceApp = sourceApp
        self.activeWindowTitle = windowTitle
        self.cursorWasHiddenDuringCapture = hideSystemCursor
        self.studioSettingsSnapshot = studioSettings
        self.recordedEvents.removeAll()
        self.accumulatedPausedWall = 0
        self.pauseWallStart = nil
        self.recordingStartHostTime = CFAbsoluteTimeGetCurrent()
        self.elapsedSeconds = 0
        self.isPaused = false

        do {
            try await stream.startCapture()
        } catch {
            cleanupFailedStart(projectDir: projectDir)
            throw ScreenRecordingError.startFailed(error.localizedDescription)
        }

        self.isRecording = true
        startMetadataTracking()
        startUITimer()
    }

    // MARK: - Pause / Resume

    public func togglePause() {
        guard isRecording, let processor else { return }
        if isPaused {
            if let ps = pauseWallStart {
                accumulatedPausedWall += max(0, CFAbsoluteTimeGetCurrent() - ps)
            }
            pauseWallStart = nil
            isPaused = false
            processor.setPaused(false)
        } else {
            pauseWallStart = CFAbsoluteTimeGetCurrent()
            isPaused = true
            processor.setPaused(true)
        }
    }

    // MARK: - Stop & Finalize

    public func stopRecording() async throws -> FinishedRecordingResult {
        guard isRecording,
              let stream = activeStream,
              let processor = processor,
              let writer = assetWriter,
              let projectID = activeProjectID,
              let projectDir = activeProjectDir else {
            throw ScreenRecordingError.emptyRecording
        }

        stopMetadataTracking()
        stopUITimer()
        isRecording = false
        isPaused = false

        processor.beginFinalize()
        micSession?.stopRunning()
        micSession = nil

        try? await stream.stopCapture()
        self.activeStream = nil

        let stats = processor.stats
        guard stats.frames > 0 else {
            writer.cancelWriting()
            resetSessionState()
            try? FileManager.default.removeItem(at: projectDir)
            throw ScreenRecordingError.emptyRecording
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                cont.resume()
            }
        }

        let events = recordedEvents
        let finalDuration = max(0.2, stats.duration)
        let autoZooms = studioSettingsSnapshot.autoZoomEnabled
            ? RecordingMotionEngine.generateAutoZoomSegments(
                from: events,
                duration: finalDuration,
                zoomScale: studioSettingsSnapshot.zoomScale
            )
            : []

        let project = RecordingProject(
            id: projectID,
            rawVideoFilename: "raw.mp4",
            duration: finalDuration,
            videoWidth: activeVideoSize.w,
            videoHeight: activeVideoSize.h,
            fps: activeFPS,
            hasSystemAudio: stats.hasSysAudio,
            hasMicAudio: stats.hasMicAudio,
            cursorWasHiddenDuringCapture: cursorWasHiddenDuringCapture,
            preferredFormat: activeFormat,
            events: events,
            zoomSegments: autoZooms,
            trimStart: 0,
            trimEnd: finalDuration,
            removedRanges: [],
            studioSettings: studioSettingsSnapshot,
            sourceApp: activeSourceApp,
            windowTitle: activeWindowTitle,
            recordedAt: Date()
        )
        try project.save(to: projectDir)

        resetSessionState()
        return FinishedRecordingResult(projectDirectory: projectDir, project: project)
    }

    public func cancelRecording() async {
        guard isRecording else { return }
        stopMetadataTracking()
        stopUITimer()
        isRecording = false
        isPaused = false

        processor?.beginFinalize()
        micSession?.stopRunning()
        micSession = nil

        if let stream = activeStream {
            try? await stream.stopCapture()
        }
        assetWriter?.cancelWriting()
        if let dir = activeProjectDir {
            try? FileManager.default.removeItem(at: dir)
        }
        resetSessionState()
    }

    // MARK: - Helpers

    private func resetSessionState() {
        activeStream = nil
        processor = nil
        assetWriter = nil
        activeProjectID = nil
        activeProjectDir = nil
        recordedEvents.removeAll()
        elapsedSeconds = 0
        pauseWallStart = nil
        accumulatedPausedWall = 0
    }

    private func cleanupFailedStart(projectDir: URL) {
        micSession?.stopRunning()
        micSession = nil
        assetWriter?.cancelWriting()
        try? FileManager.default.removeItem(at: projectDir)
        resetSessionState()
    }

    private func requestMicrophonePermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func setupMicrophoneSession(processor: RecordingStreamProcessor) {
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard let device = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(processor, queue: streamQueue)
        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.commitConfiguration()
        self.micSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    // MARK: - Interaction Event Recording

    private func currentRecordingTime() -> TimeInterval {
        let now = CFAbsoluteTimeGetCurrent()
        let pausedExtra = pauseWallStart.map { max(0, now - $0) } ?? 0
        return max(0, now - recordingStartHostTime - accumulatedPausedWall - pausedExtra)
    }

    private func normalizedPoint(fromAppKit pt: NSPoint) -> (x: Double, y: Double) {
        let r = activeTargetRect
        guard r.width > 1, r.height > 1 else { return (0.5, 0.5) }
        let nx = Double((pt.x - r.minX) / r.width)
        let ny = Double((r.maxY - pt.y) / r.height) // Convert bottom-left AppKit to top-left normalized
        return (max(0, min(1, nx)), max(0, min(1, ny)))
    }

    private func appendCursorEvent(kind: CursorEventKind, appKitPoint: NSPoint, keyLabel: String? = nil) {
        guard !isPaused else { return }
        let norm = normalizedPoint(fromAppKit: appKitPoint)
        let t = currentRecordingTime()
        recordedEvents.append(RecordedCursorEvent(t: t, x: norm.x, y: norm.y, kind: kind, keyLabel: keyLabel))
    }

    private func startMetadataTracking() {
        // Initial pointer anchor
        appendCursorEvent(kind: .move, appKitPoint: NSEvent.mouseLocation)

        // 60 Hz pointer sampling (works without Accessibility permission!)
        pointerSampleTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused else { return }
                let pt = NSEvent.mouseLocation
                let norm = self.normalizedPoint(fromAppKit: pt)
                if let last = self.recordedEvents.last,
                   last.kind == .move,
                   hypot(norm.x - last.x, norm.y - last.y) < 0.0008 {
                    return
                }
                self.appendCursorEvent(kind: .move, appKitPoint: pt)
            }
        }

        // Global click & shortcut keystroke tracking (Direct build only per App Store sandbox rules)
        #if !APP_STORE
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .scrollWheel]) { [weak self] ev in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused else { return }
                let pt = NSEvent.mouseLocation
                switch ev.type {
                case .leftMouseDown: self.appendCursorEvent(kind: .leftDown, appKitPoint: pt)
                case .leftMouseUp: self.appendCursorEvent(kind: .leftUp, appKitPoint: pt)
                case .rightMouseDown: self.appendCursorEvent(kind: .rightDown, appKitPoint: pt)
                case .rightMouseUp: self.appendCursorEvent(kind: .rightUp, appKitPoint: pt)
                case .scrollWheel: self.appendCursorEvent(kind: .scroll, appKitPoint: pt)
                default: break
                }
            }
        }

        // Only capture shortcut combinations (with modifiers) or navigation keys — never plain typed text!
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused else { return }
                guard let label = Self.formatKeystrokeLabel(event: ev) else { return }
                self.appendCursorEvent(kind: .keyDown, appKitPoint: NSEvent.mouseLocation, keyLabel: label)
            }
        }
        #endif
    }

    private func stopMetadataTracking() {
        pointerSampleTimer?.invalidate()
        pointerSampleTimer = nil
        if let m = globalMouseMonitor {
            NSEvent.removeMonitor(m)
            globalMouseMonitor = nil
        }
        if let m = globalKeyMonitor {
            NSEvent.removeMonitor(m)
            globalKeyMonitor = nil
        }
        if let m = localMouseMonitor {
            NSEvent.removeMonitor(m)
            localMouseMonitor = nil
        }
    }

    private func startUITimer() {
        uiTimer?.invalidate()
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.elapsedSeconds = self.currentRecordingTime()
            }
        }
    }

    private func stopUITimer() {
        uiTimer?.invalidate()
        uiTimer = nil
    }

    private static func formatKeystrokeLabel(event: NSEvent) -> String? {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let specialNames: [UInt16: String] = [
            36: "↩", 76: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]

        // Capture either modified shortcuts (Cmd/Ctrl/Opt + key) or standalone special keys
        let hasPrimaryMod = mods.contains(.command) || mods.contains(.control) || mods.contains(.option)
        if !hasPrimaryMod && specialNames[event.keyCode] == nil {
            return nil
        }

        var parts: [String] = []
        if mods.contains(.control) { parts.append("⌃") }
        if mods.contains(.option) { parts.append("⌥") }
        if mods.contains(.shift) { parts.append("⇧") }
        if mods.contains(.command) { parts.append("⌘") }

        if let special = specialNames[event.keyCode] {
            parts.append(special)
        } else {
            let keyName = HotkeyConfig.keyName(for: UInt32(event.keyCode))
            if keyName.hasPrefix("Key(") { return nil }
            parts.append(keyName)
        }
        return parts.joined(separator: " ")
    }
}
