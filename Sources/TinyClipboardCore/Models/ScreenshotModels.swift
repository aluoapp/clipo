import CoreGraphics
import Foundation

public enum AnnotationTool: String, CaseIterable, Codable, Identifiable, Sendable {
    case select
    case rect
    case ellipse
    case arrow
    case line
    case pen
    case highlighter
    case mosaic
    case spotlight
    case text
    case step
    case emoji
    case image

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .mosaic: return "checkerboard.rectangle"
        case .spotlight: return "scope"
        case .text: return "textformat"
        case .step: return "1.circle.fill"
        case .emoji: return "face.smiling"
        case .image: return "photo.badge.plus"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .select: return "V"
        case .rect: return "1"
        case .ellipse: return "2"
        case .arrow: return "3"
        case .line: return "4"
        case .pen: return "5"
        case .highlighter: return "6"
        case .mosaic: return "7"
        case .spotlight: return "0"
        case .text: return "8"
        case .step: return "9"
        case .emoji: return "E"
        case .image: return "I"
        }
    }

    public var supportsStrokeColor: Bool {
        switch self {
        case .mosaic, .select, .spotlight, .emoji, .image:
            return false
        default:
            return true
        }
    }

    public var supportsLineWidth: Bool {
        switch self {
        case .rect, .ellipse, .arrow, .line, .pen, .highlighter, .mosaic:
            return true
        case .select, .spotlight, .text, .step, .emoji, .image:
            return false
        }
    }

    public var supportsFillToggle: Bool {
        self == .rect || self == .ellipse
    }
}

public enum MosaicStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case pixelate
    case blur
    case secureBlur
    case blackOut

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .pixelate: return "square.grid.3x3.fill"
        case .blur: return "drop.fill"
        case .secureBlur: return "eye.slash.fill"
        case .blackOut: return "rectangle.fill"
        }
    }
}

public enum ArrowStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case straight
    case curved
    case double

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .standard: return "arrow.up.right"
        case .straight: return "arrow.right"
        case .curved: return "arrow.turn.up.right"
        case .double: return "arrow.left.and.right"
        }
    }
}

public enum TextStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case outline
    case box
    case rounded
    case roundedBox
    case monospacedBox

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .standard: return "textformat"
        case .outline: return "textformat.alt"
        case .box: return "rectangle.and.text.magnifyingglass"
        case .rounded: return "a.circle"
        case .roundedBox: return "capsule"
        case .monospacedBox: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

public struct AnnotationColor: Equatable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public static let red = AnnotationColor(red: 0.96, green: 0.24, blue: 0.24)
    public static let orange = AnnotationColor(red: 1.00, green: 0.56, blue: 0.14)
    public static let yellow = AnnotationColor(red: 1.00, green: 0.82, blue: 0.14)
    public static let green = AnnotationColor(red: 0.19, green: 0.78, blue: 0.35)
    public static let blue = AnnotationColor(red: 0.11, green: 0.53, blue: 0.98)
    public static let purple = AnnotationColor(red: 0.69, green: 0.32, blue: 0.87)
    public static let white = AnnotationColor(red: 1.0, green: 1.0, blue: 1.0)
    public static let black = AnnotationColor(red: 0.08, green: 0.08, blue: 0.10)

    public static let palette: [AnnotationColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

public enum AnnotationLineWidth: CGFloat, CaseIterable, Identifiable, Sendable {
    case thin = 2.5
    case medium = 4.5
    case thick = 8.0

    public var id: CGFloat { rawValue }

    public var dotSize: CGFloat {
        switch self {
        case .thin: return 5
        case .medium: return 8
        case .thick: return 12
        }
    }

    public var mosaicScale: CGFloat {
        switch self {
        case .thin: return 12
        case .medium: return 20
        case .thick: return 32
        }
    }

    public var highlighterWidth: CGFloat {
        switch self {
        case .thin: return 12
        case .medium: return 20
        case .thick: return 30
        }
    }
}

public struct CodablePoint: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// Immutable annotation element stored in top-left image/canvas coordinates (origin at top-left, +y downward).
public struct AnnotationItem: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var tool: AnnotationTool
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    public var points: [CGPoint]
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    public var isFilled: Bool
    public var mosaicStyle: MosaicStyle
    public var arrowStyle: ArrowStyle
    public var textStyle: TextStyle
    public var curveControlOffset: CGFloat
    public var text: String
    public var fontSize: CGFloat
    public var stepNumber: Int
    public var imagePNGData: Data?
    public var opacity: Double

    public init(
        id: UUID = UUID(),
        tool: AnnotationTool,
        startPoint: CGPoint,
        endPoint: CGPoint,
        points: [CGPoint] = [],
        color: AnnotationColor = .red,
        lineWidth: CGFloat = AnnotationLineWidth.medium.rawValue,
        isFilled: Bool = false,
        mosaicStyle: MosaicStyle = .pixelate,
        arrowStyle: ArrowStyle = .standard,
        textStyle: TextStyle = .standard,
        curveControlOffset: CGFloat = 0,
        text: String = "",
        fontSize: CGFloat = 18,
        stepNumber: Int = 1,
        imagePNGData: Data? = nil,
        opacity: Double = 1.0
    ) {
        self.id = id
        self.tool = tool
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.isFilled = isFilled
        self.mosaicStyle = mosaicStyle
        self.arrowStyle = arrowStyle
        self.textStyle = textStyle
        self.curveControlOffset = curveControlOffset
        self.text = text
        self.fontSize = fontSize
        self.stepNumber = stepNumber
        self.imagePNGData = imagePNGData
        self.opacity = opacity
    }

    private enum CodingKeys: String, CodingKey {
        case id, tool, startPoint, endPoint, points, color, lineWidth, isFilled
        case mosaicStyle, arrowStyle, textStyle, curveControlOffset
        case text, fontSize, stepNumber, imagePNGData, opacity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        tool = try c.decode(AnnotationTool.self, forKey: .tool)
        startPoint = try c.decode(CGPoint.self, forKey: .startPoint)
        endPoint = try c.decode(CGPoint.self, forKey: .endPoint)
        points = (try? c.decode([CGPoint].self, forKey: .points)) ?? []
        color = (try? c.decode(AnnotationColor.self, forKey: .color)) ?? .red
        lineWidth = (try? c.decode(CGFloat.self, forKey: .lineWidth)) ?? AnnotationLineWidth.medium.rawValue
        isFilled = (try? c.decode(Bool.self, forKey: .isFilled)) ?? false
        mosaicStyle = (try? c.decode(MosaicStyle.self, forKey: .mosaicStyle)) ?? .pixelate
        arrowStyle = (try? c.decode(ArrowStyle.self, forKey: .arrowStyle)) ?? .standard
        textStyle = (try? c.decode(TextStyle.self, forKey: .textStyle)) ?? .standard
        curveControlOffset = (try? c.decode(CGFloat.self, forKey: .curveControlOffset)) ?? 0
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        fontSize = (try? c.decode(CGFloat.self, forKey: .fontSize)) ?? 18
        stepNumber = (try? c.decode(Int.self, forKey: .stepNumber)) ?? 1
        imagePNGData = try? c.decode(Data.self, forKey: .imagePNGData)
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? 1.0
    }

    public var normalizedRect: CGRect {
        let x = min(startPoint.x, endPoint.x)
        let y = min(startPoint.y, endPoint.y)
        let w = abs(endPoint.x - startPoint.x)
        let h = abs(endPoint.y - startPoint.y)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public func translated(by delta: CGPoint) -> AnnotationItem {
        var copy = self
        copy.startPoint = CGPoint(x: startPoint.x + delta.x, y: startPoint.y + delta.y)
        copy.endPoint = CGPoint(x: endPoint.x + delta.x, y: endPoint.y + delta.y)
        copy.points = points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) }
        return copy
    }

    /// Bounding box in canvas coordinates including stroke padding for hit-testing & selection handles.
    public var boundingBox: CGRect {
        switch tool {
        case .select:
            return .zero
        case .rect, .ellipse, .mosaic:
            if points.count >= 2 && tool == .mosaic {
                return Self.pointsBounds(points).insetBy(dx: -lineWidth * 2.5, dy: -lineWidth * 2.5)
            }
            return normalizedRect.insetBy(dx: -max(4, lineWidth), dy: -max(4, lineWidth))
        case .spotlight, .image:
            return normalizedRect
        case .arrow, .line:
            var box = normalizedRect.insetBy(dx: -max(10, lineWidth * 2), dy: -max(10, lineWidth * 2))
            if tool == .arrow && arrowStyle == .curved {
                let extra = max(24, abs(curveControlOffset) * 0.65)
                box = box.insetBy(dx: -extra, dy: -extra)
            }
            return box
        case .pen, .highlighter:
            let pad = tool == .highlighter ? max(12, lineWidth) : max(6, lineWidth)
            return Self.pointsBounds(points).insetBy(dx: -pad, dy: -pad)
        case .text:
            let lines = max(1, text.components(separatedBy: "\n").count)
            let maxLineChars = max(1, text.components(separatedBy: "\n").map(\.count).max() ?? 1)
            let padX: CGFloat = (textStyle == .box || textStyle == .roundedBox || textStyle == .monospacedBox) ? 20 : 12
            let padY: CGFloat = (textStyle == .box || textStyle == .roundedBox || textStyle == .monospacedBox) ? 14 : 8
            let estW = max(60, CGFloat(maxLineChars) * fontSize * 0.65 + padX)
            let estH = max(fontSize * 1.45, CGFloat(lines) * fontSize * 1.32 + padY)
            return CGRect(x: startPoint.x, y: startPoint.y, width: estW, height: estH)
        case .step:
            let r: CGFloat = max(13, lineWidth * 2.8)
            return CGRect(x: startPoint.x - r, y: startPoint.y - r, width: r * 2, height: r * 2)
        case .emoji:
            let s = max(28, fontSize * 1.6)
            return CGRect(x: startPoint.x - s / 2, y: startPoint.y - s / 2, width: s, height: s)
        }
    }

    public func hitTest(point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch tool {
        case .select:
            return false
        case .rect:
            let r = normalizedRect
            if isFilled {
                return r.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
            }
            let outer = r.insetBy(dx: -tolerance, dy: -tolerance)
            let inner = r.insetBy(dx: tolerance, dy: tolerance)
            return outer.contains(point) && (inner.isEmpty || !inner.contains(point))
        case .ellipse:
            let r = normalizedRect
            guard r.width > 0, r.height > 0 else { return false }
            let cx = r.midX, cy = r.midY
            let rx = max(1, r.width / 2), ry = max(1, r.height / 2)
            let nx = (point.x - cx) / rx
            let ny = (point.y - cy) / ry
            let dist = sqrt(nx * nx + ny * ny)
            if isFilled {
                return dist <= 1.0 + tolerance / min(rx, ry)
            }
            let band = tolerance / max(1, min(rx, ry))
            return abs(dist - 1.0) <= max(0.18, band)
        case .spotlight, .image:
            return normalizedRect.insetBy(dx: -tolerance * 0.5, dy: -tolerance * 0.5).contains(point)
        case .arrow, .line:
            if tool == .arrow && arrowStyle == .curved {
                let ctrl = Self.curvedArrowControlPoint(from: startPoint, to: endPoint, offset: curveControlOffset)
                var prev = startPoint
                let thresh = max(tolerance, lineWidth + 6)
                for step in 1...16 {
                    let t = CGFloat(step) / 16.0
                    let mt = 1.0 - t
                    let pt = CGPoint(
                        x: mt * mt * startPoint.x + 2 * mt * t * ctrl.x + t * t * endPoint.x,
                        y: mt * mt * startPoint.y + 2 * mt * t * ctrl.y + t * t * endPoint.y
                    )
                    if Self.distanceFromPoint(point, toSegmentA: prev, b: pt) <= thresh {
                        return true
                    }
                    prev = pt
                }
                return false
            }
            return Self.distanceFromPoint(point, toSegmentA: startPoint, b: endPoint) <= max(tolerance, lineWidth + 4)
        case .pen, .highlighter:
            guard points.count >= 1 else { return false }
            if points.count == 1 {
                return hypot(point.x - points[0].x, point.y - points[0].y) <= max(tolerance, lineWidth + 4)
            }
            let thresh = max(tolerance, lineWidth + 4)
            for i in 1..<points.count {
                if Self.distanceFromPoint(point, toSegmentA: points[i - 1], b: points[i]) <= thresh {
                    return true
                }
            }
            return false
        case .mosaic:
            if points.count >= 2 {
                let thresh = max(tolerance, lineWidth * 3.0)
                for i in 1..<points.count {
                    if Self.distanceFromPoint(point, toSegmentA: points[i - 1], b: points[i]) <= thresh {
                        return true
                    }
                }
                return false
            }
            return normalizedRect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .text, .emoji:
            return boundingBox.insetBy(dx: -4, dy: -4).contains(point)
        case .step:
            let r: CGFloat = max(14, lineWidth * 2.8) + 4
            return hypot(point.x - startPoint.x, point.y - startPoint.y) <= r
        }
    }

    public static func curvedArrowControlPoint(from start: CGPoint, to end: CGPoint, offset: CGFloat) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = max(1, hypot(dx, dy))
        let mid = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
        let effOffset = abs(offset) > 0.5 ? offset : min(72, len * 0.24)
        let nx = -dy / len
        let ny = dx / len
        return CGPoint(x: mid.x + nx * effOffset, y: mid.y + ny * effOffset)
    }

    private static func pointsBounds(_ pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentA a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }
}

// MARK: - Procedural Background Beautification

public enum BackgroundPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case transparent
    case sunset
    case ocean
    case lavender
    case mint
    case peach
    case aurora
    case midnight
    case berry
    case forest
    case slate
    case sand
    case solid

    public var id: String { rawValue }

    /// Start & end gradient colors in sRGB `(r, g, b)` (0...1).
    public var gradientColors: (start: AnnotationColor, end: AnnotationColor)? {
        switch self {
        case .none, .transparent, .solid:
            return nil
        case .sunset:
            return (AnnotationColor(red: 1.00, green: 0.49, blue: 0.37), AnnotationColor(red: 0.99, green: 0.78, blue: 0.42))
        case .ocean:
            return (AnnotationColor(red: 0.09, green: 0.39, blue: 0.92), AnnotationColor(red: 0.22, green: 0.74, blue: 0.97))
        case .lavender:
            return (AnnotationColor(red: 0.56, green: 0.36, blue: 0.98), AnnotationColor(red: 0.92, green: 0.47, blue: 0.82))
        case .mint:
            return (AnnotationColor(red: 0.16, green: 0.78, blue: 0.67), AnnotationColor(red: 0.45, green: 0.92, blue: 0.69))
        case .peach:
            return (AnnotationColor(red: 0.99, green: 0.71, blue: 0.62), AnnotationColor(red: 0.98, green: 0.88, blue: 0.83))
        case .aurora:
            return (AnnotationColor(red: 0.14, green: 0.22, blue: 0.49), AnnotationColor(red: 0.19, green: 0.71, blue: 0.66))
        case .midnight:
            return (AnnotationColor(red: 0.08, green: 0.10, blue: 0.17), AnnotationColor(red: 0.21, green: 0.26, blue: 0.40))
        case .berry:
            return (AnnotationColor(red: 0.68, green: 0.14, blue: 0.45), AnnotationColor(red: 0.95, green: 0.40, blue: 0.51))
        case .forest:
            return (AnnotationColor(red: 0.10, green: 0.33, blue: 0.26), AnnotationColor(red: 0.34, green: 0.63, blue: 0.42))
        case .slate:
            return (AnnotationColor(red: 0.24, green: 0.30, blue: 0.39), AnnotationColor(red: 0.53, green: 0.60, blue: 0.70))
        case .sand:
            return (AnnotationColor(red: 0.92, green: 0.87, blue: 0.78), AnnotationColor(red: 0.78, green: 0.71, blue: 0.60))
        }
    }
}

public enum BackgroundAspectRatio: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case ratio16x9
    case ratio4x3
    case ratio1x1
    case ratio3x2

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio3x2: return "3:2"
        }
    }

    public var numericRatio: CGFloat? {
        switch self {
        case .auto: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        case .ratio3x2: return 3.0 / 2.0
        }
    }
}

public struct ScreenshotBackgroundSettings: Equatable, Codable, Sendable {
    public var preset: BackgroundPreset
    public var customSolidColor: AnnotationColor
    public var padding: CGFloat
    public var cornerRadius: CGFloat
    public var shadowRadius: CGFloat
    public var aspectRatio: BackgroundAspectRatio

    public init(
        preset: BackgroundPreset = .none,
        customSolidColor: AnnotationColor = AnnotationColor(red: 0.94, green: 0.95, blue: 0.97),
        padding: CGFloat = 48,
        cornerRadius: CGFloat = 14,
        shadowRadius: CGFloat = 28,
        aspectRatio: BackgroundAspectRatio = .auto
    ) {
        self.preset = preset
        self.customSolidColor = customSolidColor
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadowRadius = shadowRadius
        self.aspectRatio = aspectRatio
    }

    public var isEnabled: Bool {
        preset != .none
    }

    public static let `default` = ScreenshotBackgroundSettings()
}

// MARK: - Annotation Presets

public struct AnnotationPreset: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var tool: AnnotationTool
    public var color: AnnotationColor
    public var lineWidthRaw: CGFloat
    public var isFilled: Bool
    public var mosaicStyle: MosaicStyle
    public var arrowStyle: ArrowStyle
    public var textStyle: TextStyle
    public var fontSize: CGFloat

    public init(
        id: UUID = UUID(),
        name: String,
        tool: AnnotationTool,
        color: AnnotationColor,
        lineWidthRaw: CGFloat,
        isFilled: Bool = false,
        mosaicStyle: MosaicStyle = .pixelate,
        arrowStyle: ArrowStyle = .standard,
        textStyle: TextStyle = .standard,
        fontSize: CGFloat = 20
    ) {
        self.id = id
        self.name = name
        self.tool = tool
        self.color = color
        self.lineWidthRaw = lineWidthRaw
        self.isFilled = isFilled
        self.mosaicStyle = mosaicStyle
        self.arrowStyle = arrowStyle
        self.textStyle = textStyle
        self.fontSize = fontSize
    }
}

// MARK: - Alignment Snapping Helper

public struct AnnotationSnapGuide: Equatable, Sendable {
    public enum Axis: Sendable {
        case vertical
        case horizontal
    }

    public let axis: Axis
    public let position: CGFloat

    public init(axis: Axis, position: CGFloat) {
        self.axis = axis
        self.position = position
    }
}

public enum AnnotationSnapper {
    /// Computes snapped translation delta and visible alignment guides when dragging an annotation.
    public static func snap(
        movingBox: CGRect,
        canvasSize: CGSize,
        otherBoxes: [CGRect],
        threshold: CGFloat = 6.0
    ) -> (delta: CGPoint, guides: [AnnotationSnapGuide]) {
        var bestDX: CGFloat?
        var bestAbsDX = threshold + 0.001
        var vGuidePos: CGFloat?

        var bestDY: CGFloat?
        var bestAbsDY = threshold + 0.001
        var hGuidePos: CGFloat?

        var xTargets: [CGFloat] = [0, canvasSize.width / 2, canvasSize.width]
        var yTargets: [CGFloat] = [0, canvasSize.height / 2, canvasSize.height]

        for b in otherBoxes where !b.isEmpty {
            xTargets.append(b.minX)
            xTargets.append(b.midX)
            xTargets.append(b.maxX)
            yTargets.append(b.minY)
            yTargets.append(b.midY)
            yTargets.append(b.maxY)
        }

        let movingXs = [movingBox.minX, movingBox.midX, movingBox.maxX]
        let movingYs = [movingBox.minY, movingBox.midY, movingBox.maxY]

        for mx in movingXs {
            for tx in xTargets {
                let d = tx - mx
                let ad = abs(d)
                if ad <= threshold && ad < bestAbsDX {
                    bestAbsDX = ad
                    bestDX = d
                    vGuidePos = tx
                }
            }
        }

        for my in movingYs {
            for ty in yTargets {
                let d = ty - my
                let ad = abs(d)
                if ad <= threshold && ad < bestAbsDY {
                    bestAbsDY = ad
                    bestDY = d
                    hGuidePos = ty
                }
            }
        }

        var guides: [AnnotationSnapGuide] = []
        if let vx = vGuidePos {
            guides.append(AnnotationSnapGuide(axis: .vertical, position: vx))
        }
        if let hy = hGuidePos {
            guides.append(AnnotationSnapGuide(axis: .horizontal, position: hy))
        }
        return (CGPoint(x: bestDX ?? 0, y: bestDY ?? 0), guides)
    }
}

// MARK: - URL Scheme Router

public enum ClipoURLCommand: Equatable, Sendable {
    case captureArea(delaySeconds: Int?)
    case captureWindow
    case captureScroll(horizontal: Bool)
    case recordScreen(format: RecordingOutputFormat, delaySeconds: Int?)
    case openHistory
    case openSettings
    case toggleDesktopIcons
    case toggleFloatingCards
    case captureOCR

    public static func parse(url: URL) -> ClipoURLCommand? {
        guard url.scheme?.lowercased() == "clipo" else { return nil }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let action = host.isEmpty ? path : host
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        let delayParam = queryItems.first(where: { $0.name == "delay" })?.value.flatMap(Int.init).map { max(0, min(10, $0)) }
        let directionParam = queryItems.first(where: { $0.name == "direction" })?.value?.lowercased()
        let formatParam = queryItems.first(where: { $0.name == "format" })?.value?.lowercased()

        switch action {
        case "capture-area", "area", "screenshot":
            return .captureArea(delaySeconds: delayParam)
        case "capture-window", "window":
            return .captureWindow
        case "scroll", "capture-scroll", "scrolling":
            return .captureScroll(horizontal: directionParam == "horizontal" || directionParam == "h")
        case "record", "record-screen", "screen-record":
            return .recordScreen(format: formatParam == "gif" ? .gif : .mp4, delaySeconds: delayParam)
        case "ocr", "capture-ocr":
            return .captureOCR
        case "history", "open":
            return .openHistory
        case "settings", "preferences":
            return .openSettings
        case "toggle-desktop-icons", "hide-desktop-icons":
            return .toggleDesktopIcons
        case "toggle-floats", "toggle-pins":
            return .toggleFloatingCards
        default:
            return nil
        }
    }
}

public extension HotkeyConfig {
    /// Default shortcut for area screenshot: Option + A (kVK_ANSI_A = 0)
    static let defaultScreenshot = HotkeyConfig(keyCode: 0, carbonModifiers: optionMask)

    /// Default shortcut for scrolling screenshot: Option + S (kVK_ANSI_S = 1)
    static let defaultScrollScreenshot = HotkeyConfig(keyCode: 1, carbonModifiers: optionMask)

    static let screenshotPresets: [(label: String, config: HotkeyConfig)] = [
        ("⌥ A", HotkeyConfig(keyCode: 0, carbonModifiers: optionMask)),
        ("⌘ ⇧ A", HotkeyConfig(keyCode: 0, carbonModifiers: cmdMask | shiftMask)),
        ("⌃ ⌥ A", HotkeyConfig(keyCode: 0, carbonModifiers: controlMask | optionMask))
    ]

    static let scrollScreenshotPresets: [(label: String, config: HotkeyConfig)] = [
        ("⌥ S", HotkeyConfig(keyCode: 1, carbonModifiers: optionMask)),
        ("⌘ ⇧ S", HotkeyConfig(keyCode: 1, carbonModifiers: cmdMask | shiftMask)),
        ("⌃ ⌥ S", HotkeyConfig(keyCode: 1, carbonModifiers: controlMask | optionMask))
    ]
}

public struct ScreenshotSaveDirectory: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var path: String
    public var bookmarkData: Data?

    public init(id: UUID = UUID(), path: String, bookmarkData: Data? = nil) {
        self.id = id
        self.path = path
        self.bookmarkData = bookmarkData
    }

    public var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
