import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import TinyClipboardCore

/// Renders all screenshot annotations in top-left canvas coordinates (origin top-left, +y downward).
/// Shared between interactive preview canvas and final high-resolution export so WYSIWYG matches 100%.
public final class AnnotationRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var mosaicCache: [MosaicCacheKey: CGImage] = [:]
    private var stickerImageCache: [UUID: CGImage] = [:]

    private struct MosaicCacheKey: Hashable {
        let style: MosaicStyle
        let scale: Int
    }

    public init() {}

    public func invalidateCache() {
        mosaicCache.removeAll()
        stickerImageCache.removeAll()
    }

    /// Generates and caches a full pixelated / blurred / secure-blurred version of the base image.
    private func filteredMosaicImage(baseImage: CGImage, style: MosaicStyle, lineWidth: CGFloat) -> CGImage? {
        if style == .blackOut {
            return nil
        }
        let scaleVal = Int(max(8, min(44, (lineWidth * 4.0).rounded())))
        let key = MosaicCacheKey(style: style, scale: scaleVal)
        if let cached = mosaicCache[key] {
            return cached
        }

        let input = CIImage(cgImage: baseImage)
        let extent = input.extent
        let output: CIImage?

        switch style {
        case .pixelate:
            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(input, forKey: kCIInputImageKey)
            filter?.setValue(CGFloat(scaleVal), forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
            output = filter?.outputImage?.cropped(to: extent)
        case .blur:
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(CGFloat(scaleVal) * 0.65, forKey: kCIInputRadiusKey)
            output = filter?.outputImage?.cropped(to: extent)
        case .secureBlur:
            // Anti-deblur obfuscation: heavy pixelation + Gaussian blur + subtle color noise wash
            // so original glyphs cannot be recovered via deconvolution attacks.
            let pix = CIFilter(name: "CIPixellate")
            pix?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            pix?.setValue(CGFloat(max(20, Int(Double(scaleVal) * 1.45))), forKey: kCIInputScaleKey)
            pix?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
            let pixelated = (pix?.outputImage ?? input).cropped(to: extent)

            let blur = CIFilter(name: "CIGaussianBlur")
            blur?.setValue(pixelated.clampedToExtent(), forKey: kCIInputImageKey)
            blur?.setValue(CGFloat(max(18, Int(Double(scaleVal) * 1.1))), forKey: kCIInputRadiusKey)
            let blurred = (blur?.outputImage ?? pixelated).cropped(to: extent)

            let controls = CIFilter(name: "CIColorControls")
            controls?.setValue(blurred, forKey: kCIInputImageKey)
            controls?.setValue(0.65, forKey: kCIInputSaturationKey)
            controls?.setValue(0.92, forKey: kCIInputContrastKey)
            output = controls?.outputImage?.cropped(to: extent)
        case .blackOut:
            output = nil
        }

        guard let out = output, let cg = Self.ciContext.createCGImage(out, from: extent) else {
            return nil
        }
        mosaicCache[key] = cg
        return cg
    }

    /// Draws the list of annotations into a **flipped** (`isFlipped == true`, origin top-left, +y down) CGContext.
    /// `canvasSize` is the logical size in points matching the annotation coordinate space.
    public func drawAnnotations(
        _ annotations: [AnnotationItem],
        activeDraft: AnnotationItem? = nil,
        selectedID: UUID? = nil,
        baseImage: CGImage,
        in ctx: CGContext,
        canvasSize: CGSize
    ) {
        let all = activeDraft.map { annotations + [$0] } ?? annotations

        // Draw Spotlight overlays first (dimming rest of canvas with even-odd cutouts)
        let spotlights = all.filter { $0.tool == .spotlight }
        if !spotlights.isEmpty {
            drawSpotlights(spotlights, in: ctx, canvasSize: canvasSize)
        }

        for item in all where item.tool != .spotlight {
            drawSingle(item, baseImage: baseImage, in: ctx, canvasSize: canvasSize)
            if item.id == selectedID {
                drawSelectionOutline(for: item, in: ctx)
            }
        }

        if let selectedID, let selectedSpotlight = all.first(where: { $0.id == selectedID && $0.tool == .spotlight }) {
            drawSelectionOutline(for: selectedSpotlight, in: ctx)
        }
    }

    /// Composites the base image and all annotations into a crisp full-resolution `CGImage`.
    public func renderCompositeImage(
        baseImage: CGImage,
        annotations: [AnnotationItem],
        logicalCanvasSize: CGSize
    ) -> CGImage? {
        let pxW = baseImage.width
        let pxH = baseImage.height
        guard pxW > 0, pxH > 0 else { return nil }
        if annotations.isEmpty {
            return baseImage
        }

        let colorSpace = baseImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Draw base image in native unflipped coordinates
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))

        // Switch context to flipped top-left logical canvas space so annotation coordinates match 1:1
        ctx.saveGState()
        let scaleX = CGFloat(pxW) / max(1, logicalCanvasSize.width)
        let scaleY = CGFloat(pxH) / max(1, logicalCanvasSize.height)
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        drawAnnotations(
            annotations,
            activeDraft: nil,
            selectedID: nil,
            baseImage: baseImage,
            in: ctx,
            canvasSize: logicalCanvasSize
        )

        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// Wraps a rendered image inside a procedural gradient/solid/transparent frame with padding,
    /// rounded corners, drop shadow, and optional target aspect ratio (zero bundled wallpaper bloat).
    public static func renderWithBackground(
        image: CGImage,
        settings: ScreenshotBackgroundSettings
    ) -> CGImage? {
        guard settings.isEnabled else { return image }

        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        guard imgW > 0, imgH > 0 else { return image }

        // Scale padding/radius/shadow relative to image resolution so 1x & 2x captures look balanced
        let resFactor = max(1.0, min(3.0, max(imgW, imgH) / 960.0))
        let pad = max(0, settings.padding * resFactor)
        let cornerR = max(0, settings.cornerRadius * resFactor)
        let shadowR = max(0, settings.shadowRadius * resFactor)

        var outW = imgW + pad * 2
        var outH = imgH + pad * 2

        if let ratio = settings.aspectRatio.numericRatio {
            let currentRatio = outW / max(1, outH)
            if currentRatio < ratio {
                outW = outH * ratio
            } else if currentRatio > ratio {
                outH = outW / ratio
            }
        }

        let pxW = max(1, Int(outW.rounded()))
        let pxH = max(1, Int(outH.rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }

        let fullRect = CGRect(x: 0, y: 0, width: pxW, height: pxH)

        // 1. Background fill
        switch settings.preset {
        case .none, .transparent:
            ctx.clear(fullRect)
        case .solid:
            ctx.setFillColor(settings.customSolidColor.cgColor)
            ctx.fill(fullRect)
        default:
            if let grad = settings.preset.gradientColors,
               let cgGrad = CGGradient(
                   colorsSpace: colorSpace,
                   colors: [grad.start.cgColor, grad.end.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.drawLinearGradient(
                    cgGrad,
                    start: CGPoint(x: 0, y: CGFloat(pxH)),
                    end: CGPoint(x: CGFloat(pxW), y: 0),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }

        // 2. Centered image rect
        let imgRect = CGRect(
            x: ((CGFloat(pxW) - imgW) * 0.5).rounded(),
            y: ((CGFloat(pxH) - imgH) * 0.5).rounded(),
            width: imgW,
            height: imgH
        )
        let clippedPath = CGPath(
            roundedRect: imgRect,
            cornerWidth: min(cornerR, min(imgW, imgH) * 0.25),
            cornerHeight: min(cornerR, min(imgW, imgH) * 0.25),
            transform: nil
        )

        // 3. Soft realistic elevation shadow
        if shadowR > 0.5 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -shadowR * 0.35),
                blur: shadowR,
                color: CGColor(gray: 0, alpha: 0.34)
            )
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.addPath(clippedPath)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 4. Rounded image clip & crisp draw
        ctx.saveGState()
        ctx.addPath(clippedPath)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: imgRect)
        ctx.restoreGState()

        // 5. Hairline inner border for crisp edge separation
        ctx.saveGState()
        ctx.addPath(clippedPath)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.22))
        ctx.setLineWidth(max(1.0, resFactor * 0.75))
        ctx.strokePath()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    // MARK: - Spotlight Overlay

    private func drawSpotlights(_ spotlights: [AnnotationItem], in ctx: CGContext, canvasSize: CGSize) {
        let valid = spotlights.map(\.normalizedRect).filter { $0.width > 2 && $0.height > 2 }
        guard !valid.isEmpty else { return }

        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: canvasSize))
        for r in valid {
            path.addRoundedRect(in: r, cornerWidth: min(8, r.width * 0.15), cornerHeight: min(8, r.height * 0.15))
        }
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.56))
        ctx.fillPath(using: .evenOdd)

        // Subtle highlight ring around spotlight cutouts
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.80))
        ctx.setLineWidth(1.5)
        for r in valid {
            let outline = CGPath(roundedRect: r, cornerWidth: min(8, r.width * 0.15), cornerHeight: min(8, r.height * 0.15), transform: nil)
            ctx.addPath(outline)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    // MARK: - Individual Tool Renderers

    private func drawSingle(_ item: AnnotationItem, baseImage: CGImage, in ctx: CGContext, canvasSize: CGSize) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if item.opacity < 0.999 {
            ctx.setAlpha(CGFloat(max(0.05, min(1.0, item.opacity))))
        }

        switch item.tool {
        case .select, .spotlight:
            break

        case .rect:
            let r = item.normalizedRect
            guard r.width > 0.5 || r.height > 0.5 else { return }
            let path = CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)
            if item.isFilled {
                ctx.setFillColor(item.color.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.setLineJoin(.round)
                ctx.addPath(path)
                ctx.strokePath()
            }

        case .ellipse:
            let r = item.normalizedRect
            guard r.width > 0.5 || r.height > 0.5 else { return }
            if item.isFilled {
                ctx.setFillColor(item.color.cgColor)
                ctx.fillEllipse(in: r)
            } else {
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.strokeEllipse(in: r)
            }

        case .line:
            ctx.setStrokeColor(item.color.cgColor)
            ctx.setLineWidth(item.lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: item.startPoint)
            ctx.addLine(to: item.endPoint)
            ctx.strokePath()

        case .arrow:
            drawArrow(item, in: ctx)

        case .pen:
            guard !item.points.isEmpty else { return }
            ctx.setStrokeColor(item.color.cgColor)
            ctx.setLineWidth(item.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            strokeSmoothPath(item.points, in: ctx)

        case .highlighter:
            guard !item.points.isEmpty else { return }
            let alphaColor = CGColor(
                red: item.color.red,
                green: item.color.green,
                blue: item.color.blue,
                alpha: 0.36
            )
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(alphaColor)
            ctx.setLineWidth(max(12, item.lineWidth * 4.2))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            strokeSmoothPath(item.points, in: ctx)

        case .mosaic:
            drawMosaic(item, baseImage: baseImage, in: ctx, canvasSize: canvasSize)

        case .text:
            guard !item.text.isEmpty else { return }
            drawText(item, in: ctx)

        case .step:
            drawStepBadge(item, in: ctx)

        case .emoji:
            drawEmoji(item, in: ctx)

        case .image:
            drawImageSticker(item, in: ctx)
        }
    }

    private func drawArrow(_ item: AnnotationItem, in ctx: CGContext) {
        let start = item.startPoint
        let end = item.endPoint
        let color = item.color.cgColor
        let lineWidth = item.lineWidth
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }

        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2.5, color: CGColor(gray: 0, alpha: 0.25))

        switch item.arrowStyle {
        case .standard:
            drawTaperedArrow(from: start, to: end, color: color, lineWidth: lineWidth, in: ctx)
        case .straight:
            let angle = atan2(dy, dx)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
            drawArrowHead(at: end, angle: angle, headLength: max(12, lineWidth * 3.4), headWidth: max(9, lineWidth * 2.6), color: color, in: ctx)
        case .double:
            let angle = atan2(dy, dx)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
            let hl = max(12, lineWidth * 3.4)
            let hw = max(9, lineWidth * 2.6)
            drawArrowHead(at: end, angle: angle, headLength: hl, headWidth: hw, color: color, in: ctx)
            drawArrowHead(at: start, angle: angle + .pi, headLength: hl, headWidth: hw, color: color, in: ctx)
        case .curved:
            let ctrl = AnnotationItem.curvedArrowControlPoint(from: start, to: end, offset: item.curveControlOffset)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addQuadCurve(to: end, control: ctrl)
            ctx.strokePath()
            let tangentAngle = atan2(end.y - ctrl.y, end.x - ctrl.x)
            drawArrowHead(at: end, angle: tangentAngle, headLength: max(13, lineWidth * 3.6), headWidth: max(10, lineWidth * 2.8), color: color, in: ctx)
        }
    }

    private func drawTaperedArrow(from start: CGPoint, to end: CGPoint, color: CGColor, lineWidth: CGFloat, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let headLength = max(14, lineWidth * 4.0)
        let headWidth = max(10, lineWidth * 3.0)
        let shaftEndLen = max(0, length - headLength * 0.7)
        let shaftEnd = CGPoint(
            x: start.x + cos(angle) * shaftEndLen,
            y: start.y + sin(angle) * shaftEndLen
        )

        let startHalfW = max(1.0, lineWidth * 0.35)
        let endHalfW = max(1.8, lineWidth * 0.85)
        let perpX = -sin(angle)
        let perpY = cos(angle)

        let p1 = CGPoint(x: start.x + perpX * startHalfW, y: start.y + perpY * startHalfW)
        let p2 = CGPoint(x: start.x - perpX * startHalfW, y: start.y - perpY * startHalfW)
        let p3 = CGPoint(x: shaftEnd.x - perpX * endHalfW, y: shaftEnd.y - perpY * endHalfW)
        let p4 = CGPoint(x: shaftEnd.x + perpX * endHalfW, y: shaftEnd.y + perpY * endHalfW)

        let headLeft = CGPoint(
            x: end.x - cos(angle) * headLength + perpX * (headWidth * 0.55),
            y: end.y - sin(angle) * headLength + perpY * (headWidth * 0.55)
        )
        let headRight = CGPoint(
            x: end.x - cos(angle) * headLength - perpX * (headWidth * 0.55),
            y: end.y - sin(angle) * headLength - perpY * (headWidth * 0.55)
        )

        ctx.setFillColor(color)
        ctx.beginPath()
        ctx.move(to: p1)
        ctx.addLine(to: p4)
        ctx.addLine(to: headLeft)
        ctx.addLine(to: end)
        ctx.addLine(to: headRight)
        ctx.addLine(to: p3)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
    }

    private func drawArrowHead(at tip: CGPoint, angle: CGFloat, headLength: CGFloat, headWidth: CGFloat, color: CGColor, in ctx: CGContext) {
        let perpX = -sin(angle)
        let perpY = cos(angle)
        let left = CGPoint(
            x: tip.x - cos(angle) * headLength + perpX * (headWidth * 0.55),
            y: tip.y - sin(angle) * headLength + perpY * (headWidth * 0.55)
        )
        let right = CGPoint(
            x: tip.x - cos(angle) * headLength - perpX * (headWidth * 0.55),
            y: tip.y - sin(angle) * headLength - perpY * (headWidth * 0.55)
        )
        ctx.setFillColor(color)
        ctx.beginPath()
        ctx.move(to: tip)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
    }

    private func strokeSmoothPath(_ pts: [CGPoint], in ctx: CGContext) {
        if pts.count == 1 {
            let p = pts[0]
            ctx.move(to: p)
            ctx.addLine(to: CGPoint(x: p.x + 0.1, y: p.y + 0.1))
            ctx.strokePath()
            return
        }
        ctx.beginPath()
        ctx.move(to: pts[0])
        if pts.count == 2 {
            ctx.addLine(to: pts[1])
        } else {
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(
                    x: (pts[i].x + pts[i + 1].x) * 0.5,
                    y: (pts[i].y + pts[i + 1].y) * 0.5
                )
                ctx.addQuadCurve(to: mid, control: pts[i])
            }
            if let last = pts.last {
                ctx.addLine(to: last)
            }
        }
        ctx.strokePath()
    }

    private func drawMosaic(_ item: AnnotationItem, baseImage: CGImage, in ctx: CGContext, canvasSize: CGSize) {
        let clipPath = CGMutablePath()
        if item.points.count >= 2 {
            let strokeW = max(18, item.lineWidth * 5.0)
            let rawPath = CGMutablePath()
            rawPath.move(to: item.points[0])
            for p in item.points.dropFirst() {
                rawPath.addLine(to: p)
            }
            let stroked = rawPath.copy(strokingWithWidth: strokeW, lineCap: .round, lineJoin: .round, miterLimit: 2)
            clipPath.addPath(stroked)
        } else {
            let r = item.normalizedRect
            guard r.width > 1 && r.height > 1 else { return }
            clipPath.addRoundedRect(in: r, cornerWidth: 3, cornerHeight: 3)
        }

        ctx.addPath(clipPath)
        ctx.clip()

        if item.mosaicStyle == .blackOut {
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1.0))
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
            return
        }

        guard let filtered = filteredMosaicImage(baseImage: baseImage, style: item.mosaicStyle, lineWidth: item.lineWidth) else {
            return
        }

        // Draw filtered image aligned with the canvas rect (handling flipped CGContext!)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: canvasSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(filtered, in: CGRect(origin: .zero, size: canvasSize))
        ctx.restoreGState()
    }

    private func drawText(_ item: AnnotationItem, in ctx: CGContext) {
        let isLightColor = (item.color.red * 0.299 + item.color.green * 0.587 + item.color.blue * 0.114) > 0.68
        let primaryColor = NSColor(red: item.color.red, green: item.color.green, blue: item.color.blue, alpha: item.color.alpha)

        let font: NSFont
        switch item.textStyle {
        case .monospacedBox:
            font = NSFont.monospacedSystemFont(ofSize: item.fontSize, weight: .semibold)
        case .rounded, .roundedBox:
            if let desc = NSFont.systemFont(ofSize: item.fontSize, weight: .bold).fontDescriptor.withDesign(.rounded),
               let rounded = NSFont(descriptor: desc, size: item.fontSize) {
                font = rounded
            } else {
                font = NSFont.systemFont(ofSize: item.fontSize, weight: .bold)
            }
        default:
            font = NSFont.systemFont(ofSize: item.fontSize, weight: .semibold)
        }

        let isBoxed = (item.textStyle == .box || item.textStyle == .roundedBox || item.textStyle == .monospacedBox)
        let textColor: NSColor = isBoxed ? (isLightColor ? .black : .white) : primaryColor

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]

        if item.textStyle == .outline {
            attrs[.strokeColor] = isLightColor ? NSColor.black.withAlphaComponent(0.92) : NSColor.white.withAlphaComponent(0.95)
            attrs[.strokeWidth] = -4.0
        } else if !isBoxed {
            let shadow = NSShadow()
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 2.5
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            attrs[.shadow] = shadow
        }

        let attrStr = NSAttributedString(string: item.text, attributes: attrs)
        let measured = attrStr.size()

        if isBoxed {
            let padX: CGFloat = item.textStyle == .roundedBox ? 11 : 8
            let padY: CGFloat = 5
            let boxRect = CGRect(
                x: item.startPoint.x - padX * 0.5,
                y: item.startPoint.y - padY * 0.5,
                width: measured.width + padX,
                height: measured.height + padY
            )
            let radius: CGFloat = item.textStyle == .roundedBox ? (boxRect.height * 0.45) : 6
            let boxPath = CGPath(roundedRect: boxRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: CGColor(gray: 0, alpha: 0.25))
            ctx.setFillColor(item.color.cgColor)
            ctx.addPath(boxPath)
            ctx.fillPath()
            ctx.restoreGState()
        }

        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsCtx
        attrStr.draw(at: item.startPoint)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawStepBadge(_ item: AnnotationItem, in ctx: CGContext) {
        let radius: CGFloat = max(13, item.lineWidth * 2.8)
        let rect = CGRect(
            x: item.startPoint.x - radius,
            y: item.startPoint.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: CGColor(gray: 0, alpha: 0.30))
        ctx.setFillColor(item.color.cgColor)
        ctx.fillEllipse(in: rect)

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.75, dy: 0.75))

        let label = "\(item.stepNumber)"
        let font = NSFont.monospacedDigitSystemFont(ofSize: radius * 1.15, weight: .bold)
        let textColor: NSColor = (item.color.red * 0.299 + item.color.green * 0.587 + item.color.blue * 0.114) > 0.72
            ? .black
            : .white
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        let drawPt = CGPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        (label as NSString).draw(at: drawPt, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawEmoji(_ item: AnnotationItem, in ctx: CGContext) {
        let content = item.text.isEmpty ? "👍" : item.text
        let font = NSFont.systemFont(ofSize: max(22, item.fontSize * 1.45))
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let size = (content as NSString).size(withAttributes: attrs)
        let drawPt = CGPoint(x: item.startPoint.x - size.width / 2, y: item.startPoint.y - size.height / 2)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        (content as NSString).draw(at: drawPt, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawImageSticker(_ item: AnnotationItem, in ctx: CGContext) {
        let r = item.normalizedRect
        guard r.width > 1, r.height > 1 else { return }
        let cg: CGImage?
        if let cached = stickerImageCache[item.id] {
            cg = cached
        } else if let data = item.imagePNGData,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            stickerImageCache[item.id] = decoded
            cg = decoded
        } else {
            cg = nil
        }
        guard let cg else { return }

        ctx.saveGState()
        ctx.translateBy(x: r.origin.x, y: r.origin.y + r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private func drawSelectionOutline(for item: AnnotationItem, in ctx: CGContext) {
        let box = item.boundingBox.insetBy(dx: -3, dy: -3)
        guard !box.isEmpty else { return }

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(box)
        ctx.setLineDash(phase: 0, lengths: [])

        let handleR: CGFloat = 3.5
        let corners = [
            CGPoint(x: box.minX, y: box.minY),
            CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.minX, y: box.maxY),
            CGPoint(x: box.maxX, y: box.maxY)
        ]
        for c in corners {
            let hr = CGRect(x: c.x - handleR, y: c.y - handleR, width: handleR * 2, height: handleR * 2)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: hr)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: hr)
        }
        ctx.restoreGState()
    }

    // MARK: - Image Geometry Transforms (Crop / Rotate / Flip / Resize)

    public static func rotate90Clockwise(_ image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: h, height: w, bitsPerComponent: 8, bytesPerRow: h * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(w))
        ctx.rotate(by: -.pi / 2)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    public static func flipHorizontal(_ image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.translateBy(x: CGFloat(w), y: 0)
        ctx.scaleBy(x: -1, y: 1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    public static func flipVertical(_ image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    public static func resize(_ image: CGImage, toWidth targetW: Int, height targetH: Int) -> CGImage? {
        let w = max(1, targetW)
        let h = max(1, targetH)
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
