import CoreImage
import UIKit
import Vision

/// Face landmarks and person masks. Everything is stored in normalized coordinates, so it fits any image size.
struct FaceMap {
    struct Eye { let center: CGPoint; let radius: CGFloat }   // bottom-left origin; radius relative to image width
    let skin: CIImage, face: CIImage, teeth: CIImage
    let eyes: [Eye]
    /// Average face width relative to image width; drives blur radii.
    let faceWidth: CGFloat
    /// Normalized, bottom-left origin.
    let boxes: [CGRect]
    /// Visible skin of the whole person. Found separately, because it takes longer; needed for Tan only.
    var body: CIImage?
}

struct PersonRegion: Identifiable {
    let id: Int
    /// Normalized, top-left origin.
    let box: CGRect
    /// Grayscale mask, any resolution, covers the full image.
    let mask: CGImage
}

enum VisionService {
    private static func perform(_ handler: VNImageRequestHandler, _ request: VNImageBasedRequest) throws {
        #if targetEnvironment(simulator)
        // The simulator has no Neural Engine; the CPU works.
        let cpu = MLComputeDeviceLookup.cpu
        for (stage, _) in (try? request.supportedComputeStageDevices) ?? [:] { request.setComputeDevice(cpu, for: stage) }
        #endif
        try handler.perform([request])
    }

    static func faces(in image: CGImage) -> FaceMap? {
        let request = VNDetectFaceLandmarksRequest()
        try? perform(VNImageRequestHandler(cgImage: image), request)
        let faces = (request.results ?? []).filter { $0.boundingBox.width > 0.04 }
        guard !faces.isEmpty else { return nil }

        // Masks are drawn at a modest size and scaled up; they are blurred anyway.
        let k = min(1, 1000 / CGFloat(max(image.width, image.height)))
        let w = CGFloat(image.width) * k, h = CGFloat(image.height) * k
        let size = CGSize(width: w, height: h)
        func points(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] { r?.pointsInImage(imageSize: size) ?? [] }
        func path(_ p: [CGPoint]) -> CGPath {
            let c = CGMutablePath(); if p.count > 2 { c.addLines(between: p); c.closeSubpath() }; return c
        }
        func grow(_ p: [CGPoint], _ by: CGFloat) -> CGPath {
            path(p).copy(strokingWithWidth: by, lineCap: .round, lineJoin: .round, miterLimit: 1).union(path(p))
        }
        func facePath(_ f: VNFaceObservation) -> CGPath {
            let b = CGRect(x: f.boundingBox.minX * w, y: f.boundingBox.minY * h, width: f.boundingBox.width * w, height: f.boundingBox.height * h)
            let oval = CGPath(ellipseIn: CGRect(x: b.minX + b.width * 0.07, y: b.minY, width: b.width * 0.86, height: b.height * 1.14), transform: nil)
            return oval.union(path(points(f.landmarks?.faceContour)))
        }
        func mask(feather: CGFloat, _ draw: (CGContext) -> Void) -> CIImage {
            let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            draw(ctx)
            let img = CIImage(cgImage: ctx.makeImage()!, options: [.colorSpace: NSNull()])
            return img.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: img.extent)
        }
        let fw = faces.map { $0.boundingBox.width * w }.reduce(0, +) / CGFloat(faces.count)

        let face = mask(feather: fw * 0.05) { c in
            c.setFillColor(gray: 1, alpha: 1); for f in faces { c.addPath(facePath(f)); c.fillPath() }
        }
        let skin = mask(feather: fw * 0.025) { c in
            c.setFillColor(gray: 1, alpha: 1); for f in faces { c.addPath(facePath(f)); c.fillPath() }
            c.setFillColor(gray: 0, alpha: 1)
            for f in faces {
                guard let l = f.landmarks else { continue }
                for r in [l.leftEye, l.rightEye] { c.addPath(grow(points(r), fw * 0.13)); c.fillPath() }
                for r in [l.leftEyebrow, l.rightEyebrow] { c.addPath(grow(points(r), fw * 0.07)); c.fillPath() }
                c.addPath(grow(points(l.outerLips), fw * 0.025)); c.fillPath()
            }
        }
        let teeth = mask(feather: fw * 0.008) { c in
            c.setFillColor(gray: 1, alpha: 1)
            for f in faces { c.addPath(path(points(f.landmarks?.innerLips))); c.fillPath() }
        }
        var eyes: [FaceMap.Eye] = []
        for f in faces {
            for r in [f.landmarks?.leftEye, f.landmarks?.rightEye] {
                let p = points(r); guard p.count > 2 else { continue }
                let box = path(p).boundingBox
                eyes.append(.init(center: CGPoint(x: box.midX / w, y: box.midY / h), radius: box.width * 0.95 / w))
            }
        }
        return FaceMap(skin: skin, face: face, teeth: teeth, eyes: eyes, faceWidth: fw / w, boxes: faces.map(\.boundingBox))
    }

    /// Skin outside the face too (neck, arms, hands): pixels of a person whose color is close to the color of the face.
    /// Clothes, hair, eyes and the background are left out.
    static func bodySkin(in image: CGImage, boxes: [CGRect]) -> CIImage? {
        let k = min(1, 640 / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: RenderEngine.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }
        guard ok, !boxes.isEmpty else { return nil }
        func tone(_ i: Int) -> (y: Float, cb: Float, cr: Float) {
            let r = Float(px[i * 4]), g = Float(px[i * 4 + 1]), b = Float(px[i * 4 + 2])
            return (0.299 * r + 0.587 * g + 0.114 * b, -0.169 * r - 0.331 * g + 0.5 * b, 0.5 * r - 0.419 * g - 0.081 * b)
        }
        // Row 0 is on top here, the boxes start at the bottom.
        let rects = boxes.map { CGRect(x: $0.minX * CGFloat(w), y: (1 - $0.maxY) * CGFloat(h), width: $0.width * CGFloat(w), height: $0.height * CGFloat(h)) }
        var tones: [(y: Float, cb: Float, cr: Float)] = []
        for r in rects {
            var all: [(y: Float, cb: Float, cr: Float)] = []
            let cheeks = r.insetBy(dx: r.width * 0.22, dy: r.height * 0.25)
            for y in max(0, Int(cheeks.minY))..<max(1, min(h, Int(cheeks.maxY) + 1)) {
                for x in max(0, Int(cheeks.minX))..<max(1, min(w, Int(cheeks.maxX) + 1)) { all.append(tone(y * w + x)) }
            }
            guard !all.isEmpty else { continue }
            let mid = all.count / 2         // medians ignore lashes, lips and highlights
            tones.append((all.map(\.y).sorted()[mid], all.map(\.cb).sorted()[mid], all.map(\.cr).sorted()[mid]))
        }
        guard !tones.isEmpty else { return nil }

        var allowed = [UInt8](repeating: 0, count: w * h)
        for p in people(in: image) {
            guard let m = Masks.bytes(p.mask, width: w, height: h) else { continue }
            for i in 0..<w * h where m[i] > 100 { allowed[i] = 255 }
        }
        for r in rects {                    // the face itself always counts
            let b = r.insetBy(dx: -r.width * 0.08, dy: -r.height * 0.12).intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !b.isNull else { continue }
            for y in Int(b.minY)..<Int(b.maxY) { for x in Int(b.minX)..<Int(b.maxX) { allowed[y * w + x] = 255 } }
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for i in 0..<w * h where allowed[i] > 0 {
            let p = tone(i)
            var best: Float = 0
            for t in tones where p.y > t.y * 0.3 {
                let d = hypot(p.cb - t.cb, p.cr - t.cr), x = min(max((22 - d) / 12, 0), 1)
                best = max(best, x * x * (3 - 2 * x))
            }
            out[i] = UInt8(best * 255)
        }
        let gray = out.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        guard let gray else { return nil }
        let img = CIImage(cgImage: gray, options: [.colorSpace: NSNull()])
        return img.clampedToExtent().applyingGaussianBlur(sigma: Double(max(w, h)) * 0.004).cropped(to: img.extent)
    }

    static func people(in image: CGImage) -> [PersonRegion] {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGeneratePersonInstanceMaskRequest()
        try? perform(handler, request)
        var out: [PersonRegion] = []
        if let obs = request.results?.first {
            for i in obs.allInstances {
                guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler),
                      let mask = grayMask(buf), isClean(mask), let box = bounds(of: mask), box.width * box.height > 0.004 else { continue }
                out.append(PersonRegion(id: out.count + 1, box: box, mask: mask))
            }
        }
        if out.isEmpty {        // older hardware or a very small figure: rectangles still allow a removal
            let rects = VNDetectHumanRectanglesRequest(); rects.upperBodyOnly = false
            try? perform(handler, rects)
            for r in rects.results ?? [] {
                let b = r.boundingBox, box = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
                if let m = Masks.make(aspect: CGFloat(image.width) / CGFloat(image.height), draw: { c, s in
                    let r = CGRect(x: box.minX * s.width, y: box.minY * s.height, width: box.width * s.width, height: box.height * s.height)
                    c.addPath(CGPath(roundedRect: r, cornerWidth: r.width * 0.3, cornerHeight: r.width * 0.3, transform: nil)); c.fillPath()
                }) { out.append(PersonRegion(id: out.count + 1, box: box, mask: m)) }
            }
        }
        return out
    }

    /// Cut-out of the main subject with a transparent background.
    static func removeBackground(_ image: CGImage) -> CGImage? {
        subjectMask(image).flatMap { cutOut(image, $0) }
    }

    /// White where the main subject is; same size as the photo.
    static func subjectMask(_ image: CGImage) -> CIImage? {
        #if DEBUG
        // The simulator cannot find a subject. This stand-in lets the UI tests look at the backgrounds.
        if DebugLaunch.value("subject") == "oval" {
            return Masks.make(aspect: CGFloat(image.width) / CGFloat(image.height)) { c, s in
                c.fillEllipse(in: CGRect(x: s.width * 0.14, y: s.height * 0.1, width: s.width * 0.72, height: s.height * 1.1))
            }.map { m in
                CIImage(cgImage: m, options: [.colorSpace: NSNull()])
                    .transformed(by: CGAffineTransform(scaleX: CGFloat(image.width) / CGFloat(m.width), y: CGFloat(image.height) / CGFloat(m.height)))
            }
        }
        #endif
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try? perform(handler, request)
        if let obs = request.results?.first,
           let buf = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler),
           let check = grayMask(buf), isClean(check) {
            return CIImage(cvPixelBuffer: buf)
        }
        let person = VNGeneratePersonSegmentationRequest(); person.qualityLevel = .accurate
        person.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? perform(handler, person)
        guard let buf = person.results?.first?.pixelBuffer, let check = grayMask(buf), isClean(check) else { return nil }
        let m = CIImage(cvPixelBuffer: buf, options: [.colorSpace: NSNull()])
        return m.transformed(by: CGAffineTransform(scaleX: CGFloat(image.width) / m.extent.width, y: CGFloat(image.height) / m.extent.height))
    }

    private static func cutOut(_ image: CGImage, _ mask: CIImage) -> CGImage? {
        let src = CIImage(cgImage: image)
        let out = src.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
        return RenderEngine.context.createCGImage(out, from: src.extent, format: .RGBA8, colorSpace: RenderEngine.sRGB)
    }

    private static func grayMask(_ buf: CVPixelBuffer) -> CGImage? {
        let img = CIImage(cvPixelBuffer: buf, options: [.colorSpace: NSNull()])
        let k = min(1, 1200 / max(img.extent.width, img.extent.height))
        let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let e = CGRect(x: 0, y: 0, width: floor(small.extent.width), height: floor(small.extent.height))
        return RenderEngine.rawContext.createCGImage(small, from: e, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }

    /// A usable mask is almost black and white. Mostly gray means the model did not work (this happens in the simulator).
    private static func isClean(_ mask: CGImage) -> Bool {
        guard let g = Masks.bytes(mask, width: 160, height: 160) else { return false }
        let white = g.lazy.filter { $0 > 127 }.count, gray = g.lazy.filter { $0 > 40 && $0 < 215 }.count
        return white > 60 && Double(gray) < Double(white) * 0.45
    }

    private static func bounds(of mask: CGImage) -> CGRect? {
        guard let g = Masks.bytes(mask, width: 160, height: 160) else { return nil }
        var x0 = 160, y0 = 160, x1 = -1, y1 = -1
        for y in 0..<160 { for x in 0..<160 where g[y * 160 + x] > 127 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= 0 else { return nil }
        return CGRect(x: CGFloat(x0) / 160, y: CGFloat(y0) / 160, width: CGFloat(x1 - x0 + 1) / 160, height: CGFloat(y1 - y0 + 1) / 160)
    }
}

enum Masks {
    /// Grayscale mask with a top-left origin; white = selected.
    static func make(aspect: CGFloat, maxSide: CGFloat = 1200, draw: (CGContext, CGSize) -> Void) -> CGImage? {
        let s = aspect >= 1 ? CGSize(width: maxSide, height: (maxSide / aspect).rounded()) : CGSize(width: (maxSide * aspect).rounded(), height: maxSide)
        guard let c = CGContext(data: nil, width: max(1, Int(s.width)), height: max(1, Int(s.height)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.translateBy(x: 0, y: s.height); c.scaleBy(x: 1, y: -1)
        c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1)
        draw(c, s)
        return c.makeImage()
    }

    /// Mask resampled to w×h, row 0 on top.
    static func bytes(_ mask: CGImage, width: Int, height: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: width * height)
        let ok = out.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? out : nil
    }
}

/// Fills the masked area with matching texture from the rest of the photo.
enum ObjectRemover {
    static func remove(_ masks: [CGImage], avoiding others: [CGImage] = [], from image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let hole = combined(masks, w, h, grow: true) else { return nil }
        let avoid = others.isEmpty ? nil : combined(others, w, h, grow: true)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        return px.withUnsafeMutableBytes { raw -> CGImage? in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: RenderEngine.sRGB, bitmapInfo: info) else { return nil }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = raw.bindMemory(to: UInt8.self).baseAddress!
            let rc = hole.withUnsafeBufferPointer { m in
                avoid?.withUnsafeBufferPointer { a in pe_inpaint(p, Int32(w), Int32(h), m.baseAddress, a.baseAddress) }
                    ?? pe_inpaint(p, Int32(w), Int32(h), m.baseAddress, nil)
            }
            guard rc == 0, let out = c.makeImage() else { return nil }
            return ImageFile.hasAlpha(image) ? out : opaque(out)
        }
    }

    private static func opaque(_ img: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: RenderEngine.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return c.makeImage()
    }

    /// Union of the masks, grown a little so no outline of the object is left behind.
    private static func combined(_ masks: [CGImage], _ w: Int, _ h: Int, grow: Bool) -> [UInt8]? {
        guard let first = masks.first else { return nil }
        let e = CGRect(x: 0, y: 0, width: first.width, height: first.height)
        var sum = CIImage(color: .black).cropped(to: e)
        for m in masks {
            let c = CIImage(cgImage: m, options: [.colorSpace: NSNull()])
            let fit = c.transformed(by: CGAffineTransform(scaleX: e.width / c.extent.width, y: e.height / c.extent.height))
            sum = fit.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: sum])
        }
        if grow {
            sum = sum.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(3, max(e.width, e.height) * 0.007)]).cropped(to: e)
        }
        guard let img = RenderEngine.rawContext.createCGImage(sum, from: e, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { return nil }
        return Masks.bytes(img, width: w, height: h)
    }
}
