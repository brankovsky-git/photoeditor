import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Turns a source photo and an `EditState` into a picture. The same code draws the preview and the full-size export.
enum RenderEngine {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let context = CIContext(options: [.cacheIntermediates: false])
    /// No color management: for masks.
    static let rawContext = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    struct Options { var geometry = true, frame = true }

    static func render(_ source: CGImage, _ state: EditState, face: FaceMap?, subject: CIImage? = nil, options: Options = .init()) -> CGImage? {
        let img = compose(CIImage(cgImage: source), state, face: face, subject: subject, options: options)
        let cutOut = state.background == .clear && subject != nil
        let opaque = (!ImageFile.hasAlpha(source) && !cutOut) || (options.frame && state.frame != .none)
        guard let out = context.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: sRGB) else { return nil }
        return opaque ? withoutAlpha(out) : out
    }

    /// Same pixels, but marked as opaque, so the result is stored as JPEG and not as PNG.
    private static func withoutAlpha(_ i: CGImage) -> CGImage {
        guard let data = i.dataProvider, let space = i.colorSpace else { return i }
        let order = i.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue
        return CGImage(width: i.width, height: i.height, bitsPerComponent: i.bitsPerComponent, bitsPerPixel: i.bitsPerPixel, bytesPerRow: i.bytesPerRow,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: order | CGImageAlphaInfo.noneSkipLast.rawValue), provider: data,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent) ?? i
    }

    static func compose(_ src: CIImage, _ s: EditState, face: FaceMap?, subject: CIImage?, options: Options) -> CIImage {
        var img = src
        if let face, !s.retouch.isEmpty { img = retouch(img, s, face) }
        if let fill = s.background, let subject { img = replaceBackground(img, fill, subject, s.geometry) }
        img = adjust(img, s)
        if s.filter != .original, s.filterIntensity > 0 {
            img = mix(img, filter(img, s.filter), s.filterIntensity / 100)
        }
        if let l = s.light, l.intensity > 0 { img = lit(img, l) }
        img = img.cropped(to: src.extent)
        var g = s.geometry
        if !options.geometry { g.rect = CGRect(x: 0, y: 0, width: 1, height: 1) }
        img = transform(img, g)
        if let v = s.vhs { img = vhs(img, v) }
        if options.frame { img = framed(img, s) }
        return img
    }

    // MARK: Adjust

    private static func adjust(_ i: CIImage, _ s: EditState) -> CIImage {
        guard !s.adjust.isEmpty else { return i }
        var img = i
        func v(_ k: AdjustKind) -> CGFloat { CGFloat(s[k] / 100) }
        if v(.exposure) != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: v(.exposure) * 1.6]) }
        if v(.highlights) != 0 || v(.shadows) != 0 {
            let sh = v(.shadows), hi = v(.highlights)
            let low: CGFloat = 0.25 + sh * 0.12, mid: CGFloat = 0.5 + (sh + hi) * 0.03
            let high: CGFloat = 0.75 + hi * 0.12, top: CGFloat = 1 + min(0, hi) * 0.08
            img = curve(img, [0, low, mid, high, top])
        }
        if v(.brightness) != 0 {
            let b = v(.brightness) * 0.85
            func y(_ x: CGFloat) -> CGFloat { x + b * x * (1 - x) }
            img = curve(img, [0, y(0.25), y(0.5), y(0.75), 1])
        }
        if v(.contrast) != 0 { let c = v(.contrast) * 0.13; img = curve(img, [0, 0.25 - c, 0.5, 0.75 + c, 1]) }
        if v(.saturation) != 0 { img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + v(.saturation)]) }
        return img
    }

    /// Five-point tone curve (x = 0, ¼, ½, ¾, 1).
    private static func curve(_ i: CIImage, _ y: [CGFloat]) -> CIImage {
        let f = CIFilter.toneCurve()
        f.inputImage = i
        f.point0 = CGPoint(x: 0, y: y[0]); f.point1 = CGPoint(x: 0.25, y: y[1]); f.point2 = CGPoint(x: 0.5, y: y[2])
        f.point3 = CGPoint(x: 0.75, y: y[3]); f.point4 = CGPoint(x: 1, y: y[4])
        return f.outputImage ?? i
    }

    // MARK: Filters

    static func filter(_ i: CIImage, _ k: FilterKind) -> CIImage {
        func color(_ img: CIImage, sat: CGFloat = 1, con: CGFloat = 1, bri: CGFloat = 0) -> CIImage {
            img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: sat, kCIInputContrastKey: con, kCIInputBrightnessKey: bri])
        }
        func tint(_ img: CIImage, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
        }
        switch k {
        case .original: return i
        case .natural: return curve(tint(i.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.45]), 1.02, 1.01, 0.97), [0, 0.26, 0.53, 0.78, 1])
        case .matte: return curve(color(i, sat: 0.82), [0.09, 0.29, 0.52, 0.74, 0.93])
        case .soft:
            let glow = i.clampedToExtent().applyingGaussianBlur(sigma: i.extent.width * 0.012).cropped(to: i.extent)
            let bloom = glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: i])
            return tint(mix(i, bloom, 0.28), 1.03, 0.995, 0.97)
        case .studio: return curve(tint(color(i, sat: 0.95), 0.975, 0.995, 1.05), [0, 0.23, 0.53, 0.81, 1])
        case .drama:
            let c = curve(color(i, sat: 0.72), [0, 0.15, 0.46, 0.80, 1])
            return c.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.9, kCIInputRadiusKey: 1.6])
        }
    }

    private static func mix(_ a: CIImage, _ b: CIImage, _ t: Double) -> CIImage {
        t >= 1 ? b : a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: t])
    }

    // MARK: Retouch

    private static func retouch(_ i: CIImage, _ s: EditState, _ f: FaceMap) -> CIImage {
        let e = i.extent, fw = f.faceWidth * e.width
        var img = i
        func fit(_ m: CIImage) -> CIImage {
            m.transformed(by: CGAffineTransform(scaleX: e.width / m.extent.width, y: e.height / m.extent.height))
        }
        func level(_ m: CIImage, _ k: CGFloat) -> CIImage {
            m.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
        }
        func blend(_ top: CIImage, _ mask: CIImage) -> CIImage {
            top.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask]).cropped(to: e)
        }
        func blur(_ x: CIImage, _ sigma: CGFloat) -> CIImage { x.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: e) }
        func amount(_ k: RetouchKind) -> CGFloat { CGFloat(s[k] / 100) }

        let skin = fit(f.skin), face = fit(f.face)
        if amount(.smooth) > 0 || amount(.wrinkles) > 0 {
            // Strong edges (nose, jaw, hair) stay sharp: smoothing fades out where the picture differs a lot from its blur.
            let soft = blur(img, fw * 0.016)
            func difference(_ a: CIImage, _ b: CIImage) -> CIImage {
                a.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: b]).applyingFilter("CIMaximumComponent")
            }
            // Coarse edges (nose, jaw) plus fine ones (lashes, hair); freckles and pores stay below both thresholds.
            let coarse = level(blur(difference(soft, blur(img, fw * 0.05)), fw * 0.008), 5)
            let fine = level(blur(difference(img, soft), fw * 0.012), 9)
            let edge = coarse.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: fine])
            let flat = edge.applyingFilter("CIColorClamp").applyingFilter("CIColorInvert")
            let mask = skin.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: flat]).cropped(to: e)
            if amount(.smooth) > 0 {
                // Keep a little of the finest detail, otherwise skin looks like plastic.
                let texture = mix(blur(img, fw * 0.016), img, 0.14)
                img = blend(texture, level(mask, amount(.smooth)))
            }
            if amount(.wrinkles) > 0 {
                let wide = blur(img, fw * 0.03)
                let lifted = wide.applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
                img = blend(lifted, level(mask, amount(.wrinkles) * 0.9))
            }
        }
        if amount(.brighten) > 0 {
            let a = amount(.brighten)
            img = blend(curve(img, [0, 0.25 + 0.07 * a, 0.5 + 0.12 * a, 0.75 + 0.09 * a, 1]), face)
        }
        if amount(.details) > 0 {
            let sharp = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(1, fw * 0.009), kCIInputIntensityKey: 0.6]).cropped(to: e)
            img = blend(sharp, level(face, amount(.details)))
        }
        if amount(.whiten) > 0 {
            let white = curve(img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.25]), [0, 0.27, 0.6, 0.88, 1])
            // Only bright pixels inside the mouth are teeth.
            let bright = level(img.applyingFilter("CIMinimumComponent"), 2.6).applyingFilter("CIColorClamp")
            let mask = fit(f.teeth).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: bright])
            img = blend(white, level(mask, amount(.whiten)))
        }
        if amount(.tan) > 0, let body = f.body {
            let d: CGFloat = switch s.tanShade ?? .medium { case .light: 0.4; case .medium: 0.7; case .deep: 1 }
            let dark = curve(img, [0, 0.25 - 0.07 * d, 0.5 - 0.12 * d, 0.75 - 0.12 * d, 1 - 0.07 * d])
            img = blend(tint(dark, 1.02, 1 - 0.12 * d, 1 - 0.32 * d), level(fit(body), amount(.tan)))
        }
        if amount(.eyes) > 0 {
            for eye in f.eyes {
                img = img.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
                    kCIInputCenterKey: CIVector(x: e.minX + eye.center.x * e.width, y: e.minY + eye.center.y * e.height),
                    kCIInputRadiusKey: eye.radius * e.width * 1.25, kCIInputScaleKey: amount(.eyes) * 0.24]).cropped(to: e)
            }
        }
        return img
    }

    private static func tint(_ i: CIImage, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
        i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
    }

    // MARK: Background

    private static func color(_ hex: String) -> CIColor {
        let c = BackgroundFill.rgb(hex)
        return CIColor(red: c.0, green: c.1, blue: c.2, colorSpace: sRGB) ?? .black
    }

    private static func replaceBackground(_ i: CIImage, _ fill: BackgroundFill, _ mask: CIImage, _ g: Geometry) -> CIImage {
        let e = i.extent
        // The new background is laid out for the picture as the person sees it, then turned back with the source photo.
        let size = g.orientedSize(e.size), box = CGRect(origin: .zero, size: size)
        let back: CIImage
        switch fill {
        case .clear: back = CIImage.empty()
        case .color(let hex): back = CIImage(color: color(hex)).cropped(to: e)
        case .gradient(let k):
            let grad = CIFilter.linearGradient()
            grad.point0 = CGPoint(x: 0, y: size.height); grad.color0 = color(k.colors.0)
            grad.point1 = CGPoint(x: size.width * 0.8, y: size.height * 0.2); grad.color1 = color(k.colors.1)
            back = unoriented((grad.outputImage ?? CIImage(color: .black)).cropped(to: box), g)
        case .photo(let data):
            guard let p = CIImage(data: data), p.extent.width > 0, p.extent.height > 0 else { return i }
            let k = max(size.width / p.extent.width, size.height / p.extent.height)
            let big = p.transformed(by: CGAffineTransform(scaleX: k, y: k))
            let moved = big.transformed(by: CGAffineTransform(translationX: size.width / 2 - big.extent.midX, y: size.height / 2 - big.extent.midY))
            back = unoriented(moved.clampedToExtent().cropped(to: box), g)
        }
        let m = mask.transformed(by: CGAffineTransform(scaleX: e.width / mask.extent.width, y: e.height / mask.extent.height))
        return i.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: m]).cropped(to: e)
    }

    /// Inverse of the rotation and mirroring in `transform`.
    private static func unoriented(_ i: CIImage, _ g: Geometry) -> CIImage {
        var img = i
        if g.turns != 0 { img = img.transformed(by: CGAffineTransform(rotationAngle: .pi / 2 * CGFloat(g.turns))) }
        if g.mirrored { img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        return img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
    }

    // MARK: Studio light

    /// A lamp: brighter and tinted around its position, darker away from it.
    private static func lit(_ i: CIImage, _ l: StudioLight) -> CIImage {
        let e = i.extent, diagonal = hypot(e.width, e.height), soft = CGFloat(l.softness / 100)
        let up: CGFloat, down: CGFloat, reach: CGFloat, rgb: (CGFloat, CGFloat, CGFloat)
        switch l.preset {
        case .natural: (up, down, reach, rgb) = (0.55, -0.12, 1.1, (1.02, 1, 0.97))
        case .studio: (up, down, reach, rgb) = (0.85, -0.5, 0.85, (1, 1, 1))
        case .softbox: (up, down, reach, rgb) = (0.75, -0.18, 1.25, (1, 1, 1.02))
        case .rim: (up, down, reach, rgb) = (0.95, -0.65, 0.6, (0.9, 0.97, 1.15))
        case .warm: (up, down, reach, rgb) = (0.7, -0.3, 0.95, (1.12, 0.99, 0.76))
        }
        func gain(_ b: CGFloat) -> CIImage {
            func y(_ x: CGFloat) -> CGFloat { x + b * x * (1 - x) }
            return curve(i, [0, y(0.25), y(0.5), y(0.75), 1])
        }
        let g = CIFilter.radialGradient()
        g.center = CGPoint(x: e.minX + l.position.x * e.width, y: e.minY + (1 - l.position.y) * e.height)
        g.radius0 = Float(diagonal * reach * 0.12 * soft)
        g.radius1 = Float(diagonal * reach * (0.35 + 0.55 * soft))
        g.color0 = .white; g.color1 = .black
        guard let mask = g.outputImage?.cropped(to: e) else { return i }
        let out = tint(gain(up), rgb.0, rgb.1, rgb.2)
            .applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: gain(down), kCIInputMaskImageKey: mask])
        return mix(i, out.cropped(to: e), l.intensity / 100)
    }

    // MARK: VHS

    private static func vhs(_ i: CIImage, _ v: VHSEffect) -> CIImage {
        let e = i.extent, d = CGFloat(v.distortion / 100)
        let wave: CGFloat, split: CGFloat, lines: Float, look: (CGFloat, CGFloat)
        switch v.kind {
        case .tape: (wave, split, lines, look) = (0.022, 0.008, 0.22, (0.85, 0.96))
        case .glitch: (wave, split, lines, look) = (0.110, 0.016, 0.12, (1.15, 1.05))
        case .camcorder: (wave, split, lines, look) = (0.007, 0.003, 0.14, (0.9, 0.98))
        }
        var img = curve(i.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: look.0, kCIInputContrastKey: look.1]),
                        [0.05, 0.28, 0.53, 0.77, 0.97]).cropped(to: e)
        // Rows are shifted one by one: that is a job for the CPU, not for a filter chain.
        let w = Int(e.width), h = Int(e.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        context.render(img, toBitmap: &px, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: sRGB)
        let rows = rowOffsets(v.kind, height: h).map { $0 * Float(wave * d * e.width) }
        // Lines and grain follow the picture size, so the export looks like the preview.
        pe_vhs(&px, Int32(w), Int32(h), Int32(w * 4), rows, Float(split * d * e.width), Float(v.noise / 100), lines,
               max(3, Float(h) / 220), Int32(max(1, (e.width / 700).rounded())))
        img = CIImage(bitmapData: Data(px), bytesPerRow: w * 4, size: CGSize(width: w, height: h), format: .RGBA8, colorSpace: sRGB)
        if v.stamp, let s = stamp(e.size, date: v.date) {
            let layer = CIImage(cgImage: s)
            img = layer.transformed(by: CGAffineTransform(scaleX: e.width / layer.extent.width, y: e.height / layer.extent.height)).composited(over: img)
        }
        return img.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Horizontal offset of every picture row, about -1…1. Always the same for one kind and any picture size.
    private static func rowOffsets(_ kind: VHSEffect.Kind, height: Int) -> [Float] {
        let n = 320
        var seed: UInt64 = 1984
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(UInt64(1) << 31) }
        var steps: [Float] = [], block = 0.0, left = 0
        for y in 0..<n {
            let t = Double(y) / Double(n)
            var f = 0.0
            switch kind {
            case .tape:
                f = 0.35 * sin(t * 40) + 0.2 * sin(t * 113 + 1) + (random() - 0.5) * 0.25
                if t > 0.93 { f += (t - 0.93) * 22 }                   // tracking error at the bottom edge
            case .camcorder: f = 0.5 * sin(t * 26) + (random() - 0.5) * 0.2
            case .glitch:
                if left == 0 { left = 3 + Int(random() * 22); block = random() < 0.45 ? (random() - 0.5) * 2 : 0 }
                left -= 1; f = block
            }
            steps.append(Float(f))
        }
        return (0..<height).map { steps[$0 * n / height] }
    }

    private static func stamp(_ size: CGSize, date: String) -> CGImage? {
        let k = min(1, 1600 / max(size.width, size.height, 1))
        let s = CGSize(width: max(1, (size.width * k).rounded()), height: max(1, (size.height * k).rounded()))
        let side = min(s.width, s.height), pad = side * 0.055, points = side * 0.04
        let font = UIFont(name: "PlusJakartaSans-Bold", size: points) ?? .boldSystemFont(ofSize: points)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: s, format: f).image { c in
            let white = UIColor.white.withAlphaComponent(0.92), dot = points * 0.72
            white.setFill(); c.cgContext.fillEllipse(in: CGRect(x: pad, y: pad + font.lineHeight / 2 - dot / 2, width: dot, height: dot))
            ("REC  00:12" as NSString).draw(at: CGPoint(x: pad + dot * 1.45, y: pad), withAttributes: [.font: font, .foregroundColor: white])
            (date as NSString).draw(at: CGPoint(x: pad, y: s.height - pad - font.lineHeight), withAttributes: [
                .font: font, .foregroundColor: UIColor(red: 0.85, green: 1, blue: 0.39, alpha: 0.95)])
        }.cgImage
    }

    // MARK: Geometry and frame

    private static func transform(_ i: CIImage, _ g: Geometry) -> CIImage {
        var img = i
        if g.mirrored { img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        if g.turns != 0 { img = img.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2 * CGFloat(g.turns))) }
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let w = img.extent.width, h = img.extent.height
        let r = CGRect(x: (g.rect.minX * w).rounded(), y: ((1 - g.rect.maxY) * h).rounded(),
                       width: max(1, (g.rect.width * w).rounded(.down)), height: max(1, (g.rect.height * h).rounded(.down)))
            .intersection(CGRect(x: 0, y: 0, width: w.rounded(.down), height: h.rounded(.down)))
        return img.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    private static func framed(_ i: CIImage, _ s: EditState) -> CIImage {
        guard s.frame != .none else { return i }
        let e = i.extent, pad = (min(e.width, e.height) * (0.02 + 0.16 * s.frameWidth / 100)).rounded()
        let canvas = CGRect(x: 0, y: 0, width: e.width + 2 * pad, height: e.height + 2 * pad)
        let back: CIImage
        switch s.frame {
        case .none: return i
        case .white: back = CIImage(color: .white)
        case .black: back = CIImage(color: CIColor(red: 0.03, green: 0.035, blue: 0.05))
        case .cream: back = CIImage(color: CIColor(red: 0.957, green: 0.937, blue: 0.902))
        case .lime: back = CIImage(color: CIColor(red: 0.847, green: 1, blue: 0.388))
        case .blur:
            back = i.transformed(by: CGAffineTransform(scaleX: canvas.width / e.width, y: canvas.height / e.height))
                .clampedToExtent().applyingGaussianBlur(sigma: canvas.width * 0.03)
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.5])
        }
        return i.transformed(by: CGAffineTransform(translationX: pad, y: pad)).composited(over: back.cropped(to: canvas)).cropped(to: canvas)
    }
}
