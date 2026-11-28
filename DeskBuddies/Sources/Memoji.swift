import AppKit
import Collaboration
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Turns one Memoji (or any portrait with a transparent background) into a
/// normalised head-and-shoulders avatar, and finds the face so props can be
/// placed on it.
enum MemojiProcessor {
    static let outputSize = 320

    /// Face rectangle in pixel coordinates with a top-left origin.
    static func detectFace(_ img: CGImage) -> CGRect? {
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: img).perform([req])
        guard let box = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox else { return nil }
        let w = CGFloat(img.width), h = CGFloat(img.height)
        return CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
    }

    /// Crops to head and shoulders, sized so faces look alike for everyone.
    /// Returns PNG data and the face rectangle normalised to the output (top-left origin).
    static func prepare(_ data: Data) -> (png: Data, face: CGRect)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var img: CGImage?
        for i in 0..<CGImageSourceGetCount(src) {
            if let c = CGImageSourceCreateImageAtIndex(src, i, nil), c.width > (img?.width ?? 0) { img = c }
        }
        guard let img else { return nil }
        let W = CGFloat(img.width), H = CGFloat(img.height)
        let face = detectFace(img) ?? CGRect(x: W * 0.3, y: H * 0.18, width: W * 0.4, height: H * 0.4)

        let f = max(face.width, face.height)
        let side = f * 2.6
        var crop = CGRect(x: face.midX - side / 2, y: face.minY - f * 0.45, width: side, height: side)
        // Keep the body reaching the bottom edge when the source ends there.
        if crop.maxY > H { crop.origin.y = H - side }

        let out = CGFloat(outputSize)
        guard let ctx = CGContext(data: nil, width: outputSize, height: outputSize, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let scale = out / side
        let drawH = H * scale
        let maxY = out + crop.minY * scale
        ctx.draw(img, in: CGRect(x: -crop.minX * scale, y: maxY - drawH, width: W * scale, height: drawH))
        guard let result = ctx.makeImage(), let png = pngData(result) else { return nil }

        let normFace = CGRect(x: (face.minX - crop.minX) / side, y: (face.minY - crop.minY) / side,
                              width: face.width / side, height: face.height / side)
        return (png, normFace)
    }

    /// Keeps the whole sticker (e.g. Memoji behind a laptop): trims empty space and
    /// places it bottom-centred in a square. Returns PNG and the normalised face.
    static func fitWhole(_ data: Data) -> (png: Data, face: CGRect?)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var img: CGImage?
        for i in 0..<CGImageSourceGetCount(src) {
            if let c = CGImageSourceCreateImageAtIndex(src, i, nil), c.width > (img?.width ?? 0) { img = c }
        }
        guard let img else { return nil }
        let w = img.width, h = img.height
        guard let sctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let px = sctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        sctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 10 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= minX, maxY >= minY,
              let trimmed = img.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return nil }

        let out = CGFloat(outputSize)
        let tw = CGFloat(trimmed.width), th = CGFloat(trimmed.height)
        let scale = min((out - 4) / tw, (out - 4) / th)
        let dw = tw * scale, dh = th * scale
        let dx = (out - dw) / 2
        guard let ctx = CGContext(data: nil, width: outputSize, height: outputSize, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(trimmed, in: CGRect(x: dx, y: 0, width: dw, height: dh))
        guard let result = ctx.makeImage(), let png = pngData(result) else { return nil }
        // Often not found when a laptop hides the lower face; the head outline is used then.
        let face = detectFace(result).map {
            CGRect(x: $0.minX / out, y: $0.minY / out, width: $0.width / out, height: $0.height / out)
        }
        return (png, face)
    }

    /// Finds Apple's silver laptop at the bottom of a sticker and returns it alone,
    /// in the same frame. Nil if the sticker has no laptop.
    static func cutLaptop(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let out = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let p = ctx.data?.assumingMemoryBound(to: UInt8.self),
              let q = out.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))

        func silver(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            let a = Double(p[i + 3])
            guard a >= 200 else { return false }
            let r = Double(p[i]) / a, g = Double(p[i + 1]) / a, b = Double(p[i + 2]) / a
            let mx = max(r, g, b), mn = min(r, g, b)
            return mx > 0.5 && (mx - mn) / mx < 0.10
        }
        // Memory row 0 is the top of the image. Find the lowest wide band of silver rows.
        var counts = [Int](repeating: 0, count: h)
        for y in 0..<h { for x in 0..<w where silver(x, y) { counts[y] += 1 } }
        let wide = Int(Double(w) * 0.25)
        var last = h - 1
        while last > 0 && counts[last] < wide { last -= 1 }
        var top = last
        while top > 0 && counts[top - 1] >= wide { top -= 1 }
        // Must be a real slab near the bottom, not a stray grey stripe.
        guard last - top >= h / 8, last >= h * 3 / 4 else { return nil }

        var minX = w, maxX = 0
        for y in top...last { for x in 0..<w where silver(x, y) { minX = min(minX, x); maxX = max(maxX, x) } }
        guard maxX - minX >= w / 3 else { return nil }
        let inset = 4
        for y in top...last {
            for x in minX...maxX where (x > minX + inset && x < maxX - inset && y > top + inset) || silver(x, y) {
                let i = (y * w + x) * 4
                for k in 0..<4 { q[i + k] = p[i + k] }
            }
        }
        return out.makeImage()
    }

    // MARK: Head outline

    private static var headCache: [ObjectIdentifier: CGRect] = [:]

    /// Head outline from the sticker's transparency, normalised (top-left origin):
    /// x/width = sides of the head at ear height, y = top of the hair, maxY = ear height.
    /// Works even when the lower face is hidden behind a laptop.
    static func head(in image: NSImage, face: CGRect?) -> CGRect {
        let key = ObjectIdentifier(image)
        if let cached = headCache[key] { return cached }
        let fallback = CGRect(x: 0.2, y: 0.05, width: 0.6, height: 0.4)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return fallback }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return fallback }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func opaque(_ x: Int, _ y: Int) -> Bool { px[(y * w + x) * 4 + 3] > 60 }

        let cx = Int((face?.midX ?? 0.5) * CGFloat(w))
        // Top of the hair: first row with something in the middle columns.
        var top = 0
        search: for y in 0..<h {
            for x in max(0, cx - w / 8)..<min(w, cx + w / 8) where opaque(x, y) { top = y; break search }
        }
        func span(at y: Int) -> (Int, Int) {
            var l = cx, r = cx
            while l > 0 && opaque(l - 1, y) { l -= 1 }
            while r < w - 1 && opaque(r + 1, y) { r += 1 }
            return (l, r)
        }
        // Ear height: from the face when detected, otherwise from the head's proportions.
        let ear: Int
        if let face {
            ear = Int((face.minY + face.height * 0.55) * CGFloat(h))
        } else {
            let probe = min(h - 1, top + h / 4)
            let (l, r) = span(at: probe)
            ear = min(h - 1, top + Int(Double(r - l) * 0.6))
        }
        let (l, r) = span(at: ear)
        let result = CGRect(x: CGFloat(l) / CGFloat(w), y: CGFloat(top) / CGFloat(h),
                            width: CGFloat(r - l) / CGFloat(w), height: CGFloat(ear - top) / CGFloat(h))
        headCache[key] = result
        return result
    }

    // MARK: Profile picture

    /// The picture set for this Mac user account (System Settings → Users & Groups).
    static func profilePicture() -> NSImage? {
        CBIdentity(name: NSUserName(), authority: .local())?.image
    }

    /// Profile picture with its background removed (Memoji profile pictures sit on a colour).
    static func liftedProfilePicture() -> Data? {
        guard let img = profilePicture(),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first,
              let buffer = try? obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler,
                                                        croppedToInstancesExtent: false) else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let lifted = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
        return pngData(lifted)
    }

    static func pngData(_ img: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
