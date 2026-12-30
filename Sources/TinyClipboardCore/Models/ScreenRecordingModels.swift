import CoreGraphics
import Foundation

// MARK: - Recording Formats & Aspect Ratios

public enum RecordingOutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case mp4
    case gif

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .mp4: return "MP4"
        case .gif: return "GIF"
        }
    }
}

public enum RecordingAspectRatio: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case ratio16x9
    case ratio4x3
    case ratio1x1
    case ratio9x16
    case ratio3x2

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio9x16: return "9:16"
        case .ratio3x2: return "3:2"
        }
    }

    public var numericRatio: CGFloat? {
        switch self {
        case .auto: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        case .ratio9x16: return 9.0 / 16.0
        case .ratio3x2: return 3.0 / 2.0
        }
    }
}

// MARK: - Non-Destructive Event Metadata (Screen Studio-style sidecar)

public enum CursorEventKind: String, Codable, Sendable {
    case move
    case leftDown
    case leftUp
    case rightDown
    case rightUp
    case scroll
    case keyDown
}

/// Recorded interaction event with coordinates normalized to `[0, 1]` (top-left origin)
/// relative to the captured display/window/area rectangle.
public struct RecordedCursorEvent: Codable, Equatable, Sendable {
    public var t: TimeInterval
    public var x: Double
    public var y: Double
    public var kind: CursorEventKind
    public var keyLabel: String?

    public init(
        t: TimeInterval,
        x: Double,
        y: Double,
        kind: CursorEventKind,
        keyLabel: String? = nil
    ) {
        self.t = t
        self.x = max(0, min(1, x))
        self.y = max(0, min(1, y))
        self.kind = kind
        self.keyLabel = keyLabel
    }
}

// MARK: - Zoom Segments & Timeline Cuts

public struct ZoomSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    /// Normalized focal center `(0...1, 0...1)` in top-left video coordinates.
    public var centerX: Double
    public var centerY: Double
    /// Magnification factor (e.g. `1.75` means 175%).
    public var scale: Double
    public var isAuto: Bool

    public init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        centerX: Double,
        centerY: Double,
        scale: Double = 1.75,
        isAuto: Bool = true
    ) {
        self.id = id
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime + 0.25, endTime)
        self.centerX = max(0, min(1, centerX))
        self.centerY = max(0, min(1, centerY))
        self.scale = max(1.05, min(3.5, scale))
        self.isAuto = isAuto
    }

    public var duration: TimeInterval {
        max(0, endTime - startTime)
    }
}

public struct RecordingTimeRange: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval

    public init(id: UUID = UUID(), startTime: TimeInterval, endTime: TimeInterval) {
        self.id = id
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime, endTime)
    }

    public var duration: TimeInterval {
        max(0, endTime - startTime)
    }
}

// MARK: - Studio Mode Rendering Settings

public struct RecordingStudioSettings: Codable, Equatable, Sendable {
    public var autoZoomEnabled: Bool
    public var zoomScale: Double
    public var cursorSmoothingEnabled: Bool
    /// `0.1` (snappy) to `1.0` (very silky spring glide).
    public var cursorSmoothness: Double
    public var cursorScale: Double
    public var clickRippleEnabled: Bool
    public var autoHideIdleCursor: Bool
    public var keystrokeHUDEnabled: Bool
    /// Reuses Clipo's procedural 11-gradient backdrop engine (zero static wallpaper bloat).
    public var background: ScreenshotBackgroundSettings
    public var aspectRatio: RecordingAspectRatio
    public var gifFPS: Int
    public var gifMaxWidth: Int
    public var isMuted: Bool

    public init(
        autoZoomEnabled: Bool = true,
        zoomScale: Double = 1.75,
        cursorSmoothingEnabled: Bool = true,
        cursorSmoothness: Double = 0.72,
        cursorScale: Double = 1.35,
        clickRippleEnabled: Bool = true,
        autoHideIdleCursor: Bool = true,
        keystrokeHUDEnabled: Bool = true,
        background: ScreenshotBackgroundSettings = ScreenshotBackgroundSettings(
            preset: .aurora,
            padding: 56,
            cornerRadius: 16,
            shadowRadius: 34,
            aspectRatio: .auto
        ),
        aspectRatio: RecordingAspectRatio = .auto,
        gifFPS: Int = 15,
        gifMaxWidth: Int = 960,
        isMuted: Bool = false
    ) {
        self.autoZoomEnabled = autoZoomEnabled
        self.zoomScale = max(1.15, min(3.0, zoomScale))
        self.cursorSmoothingEnabled = cursorSmoothingEnabled
        self.cursorSmoothness = max(0.0, min(1.0, cursorSmoothness))
        self.cursorScale = max(0.7, min(2.6, cursorScale))
        self.clickRippleEnabled = clickRippleEnabled
        self.autoHideIdleCursor = autoHideIdleCursor
        self.keystrokeHUDEnabled = keystrokeHUDEnabled
        self.background = background
        self.aspectRatio = aspectRatio
        self.gifFPS = max(8, min(24, gifFPS))
        self.gifMaxWidth = max(480, min(1600, gifMaxWidth))
        self.isMuted = isMuted
    }

    public static let `default` = RecordingStudioSettings()
}

// MARK: - Complete Sidecar Recording Project

public struct RecordingProject: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var rawVideoFilename: String
    public var duration: TimeInterval
    public var videoWidth: Int
    public var videoHeight: Int
    public var fps: Int
    public var hasSystemAudio: Bool
    public var hasMicAudio: Bool
    /// True when the raw video was captured with `showsCursor = false` so Studio Mode
    /// renders the crisp spring-smoothed vector cursor without double-cursor ghosting.
    public var cursorWasHiddenDuringCapture: Bool
    public var preferredFormat: RecordingOutputFormat
    public var events: [RecordedCursorEvent]
    public var zoomSegments: [ZoomSegment]
    public var trimStart: TimeInterval
    public var trimEnd: TimeInterval
    public var removedRanges: [RecordingTimeRange]
    public var studioSettings: RecordingStudioSettings
    public var sourceApp: String?
    public var windowTitle: String?
    public var recordedAt: Date

    public init(
        id: UUID = UUID(),
        rawVideoFilename: String = "raw.mp4",
        duration: TimeInterval,
        videoWidth: Int,
        videoHeight: Int,
        fps: Int = 60,
        hasSystemAudio: Bool = false,
        hasMicAudio: Bool = false,
        cursorWasHiddenDuringCapture: Bool = false,
        preferredFormat: RecordingOutputFormat = .mp4,
        events: [RecordedCursorEvent] = [],
        zoomSegments: [ZoomSegment] = [],
        trimStart: TimeInterval = 0,
        trimEnd: TimeInterval? = nil,
        removedRanges: [RecordingTimeRange] = [],
        studioSettings: RecordingStudioSettings = .default,
        sourceApp: String? = nil,
        windowTitle: String? = nil,
        recordedAt: Date = Date()
    ) {
        self.id = id
        self.rawVideoFilename = rawVideoFilename
        self.duration = max(0, duration)
        self.videoWidth = max(2, videoWidth)
        self.videoHeight = max(2, videoHeight)
        self.fps = max(15, min(60, fps))
        self.hasSystemAudio = hasSystemAudio
        self.hasMicAudio = hasMicAudio
        self.cursorWasHiddenDuringCapture = cursorWasHiddenDuringCapture
        self.preferredFormat = preferredFormat
        self.events = events
        self.zoomSegments = zoomSegments
        self.trimStart = max(0, min(self.duration, trimStart))
        self.trimEnd = max(self.trimStart, min(self.duration, trimEnd ?? self.duration))
        self.removedRanges = removedRanges
        self.studioSettings = studioSettings
        self.sourceApp = sourceApp
        self.windowTitle = windowTitle
        self.recordedAt = recordedAt
    }

    public func projectFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("project.json")
    }

    public func rawVideoURL(in directory: URL) -> URL {
        directory.appendingPathComponent(rawVideoFilename)
    }

    public func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: projectFileURL(in: directory), options: .atomic)
    }

    public static func load(from directory: URL) throws -> RecordingProject {
        let url = directory.appendingPathComponent("project.json")
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RecordingProject.self, from: data)
    }
}

// MARK: - Default Recording Hotkey & URL Command Extension

public extension HotkeyConfig {
    /// Default shortcut for screen recording: Option + R (kVK_ANSI_R = 15)
    static let defaultScreenRecord = HotkeyConfig(keyCode: 15, carbonModifiers: optionMask)

    static let screenRecordPresets: [(label: String, config: HotkeyConfig)] = [
        ("⌥ R", HotkeyConfig(keyCode: 15, carbonModifiers: optionMask)),
        ("⌘ ⇧ R", HotkeyConfig(keyCode: 15, carbonModifiers: cmdMask | shiftMask)),
        ("⌃ ⌥ R", HotkeyConfig(keyCode: 15, carbonModifiers: controlMask | optionMask))
    ]
}
