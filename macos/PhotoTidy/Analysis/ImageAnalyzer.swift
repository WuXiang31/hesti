import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Measures one photo from a small preview. Pure computation, safe to call off the main thread.
enum ImageAnalyzer {
    static func analyze(_ input: CGImage) -> PhotoFeatures {
        // Everything is measured on the same 512 px version, whether the picture came from
        // Photos or from an imported folder — otherwise sizes alone could tell them apart.
        let image = normalized(input, maxSide: 512)
        let gray = grayscale(image, maxSide: 512)
        let w = gray.width, h = gray.height

        // Brightness and dark share.
        var sum = 0
        var dark = 0
        var bright = 0
        for value in gray.pixels {
            sum += Int(value)
            if value < 25 { dark += 1 }
            if value > 245 { bright += 1 }
        }
        let count = max(1, gray.pixels.count)

        // Sharpness from the Laplacian, computed once with Accelerate.
        let laplacian = laplacianImage(gray)
        let whole = variance(laplacian, w, h, x0: 1, y0: 1, x1: w - 1, y1: h - 1)
        let center = variance(laplacian, w, h, x0: w / 4, y0: h / 4, x1: 3 * w / 4, y1: 3 * h / 4)
        var peak = 0.0
        for ty in 0..<4 {
            for tx in 0..<4 {
                let v = variance(laplacian, w, h,
                                 x0: max(1, tx * w / 4), y0: max(1, ty * h / 4),
                                 x1: min(w - 1, (tx + 1) * w / 4), y1: min(h - 1, (ty + 1) * h / 4))
                peak = max(peak, v)
            }
        }

        let vision = visionMeasurements(image)

        return PhotoFeatures(
            version: PhotoFeatures.currentVersion,
            sharpness: Float(log1p(whole)),
            sharpnessCenter: Float(log1p(center)),
            sharpnessPeak: Float(log1p(peak)),
            brightness: Float(sum) / Float(count) / 255,
            darkFraction: Float(dark) / Float(count),
            brightFraction: Float(bright) / Float(count),
            dhash: differenceHash(image),
            aesthetics: vision.aesthetics,
            isUtility: vision.isUtility,
            embedding: vision.embedding,
            embeddingScale: vision.embeddingScale,
            faceCount: vision.faceCount,
            faceQuality: vision.faceQuality
        )
    }

    // MARK: - Pixels

    /// Redraws the picture into an sRGB canvas at most `maxSide` pixels long, then passes it
    /// through JPEG (quality 80) once. Every photo — from Photos or from an imported folder —
    /// goes through exactly these steps, so colour profiles, resizing and compression can't
    /// tell the two sources apart.
    static func normalized(_ image: CGImage, maxSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        let scale = longest > maxSide ? Double(maxSide) / Double(longest) : 1
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let drawn = context.makeImage() else { return image }
        return jpegRoundTrip(drawn) ?? drawn
    }

    static func jpegRoundTrip(_ image: CGImage) -> CGImage? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality as String: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Loads an image file (used when importing previews exported by the command-line tool).
    static func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    struct GrayImage {
        let pixels: [UInt8]
        let width: Int
        let height: Int
    }

    static func grayscale(_ image: CGImage, maxSide: Int) -> GrayImage {
        let longest = max(image.width, image.height)
        let scale = longest > maxSide ? Double(maxSide) / Double(longest) : 1
        return grayscale(image, width: max(1, Int(Double(image.width) * scale)),
                         height: max(1, Int(Double(image.height) * scale)))
    }

    static func grayscale(_ image: CGImage, width: Int, height: Int) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return GrayImage(pixels: pixels, width: width, height: height)
    }

    /// 4-neighbour Laplacian of the image (border pixels are 0).
    static func laplacianImage(_ gray: GrayImage) -> [Float] {
        let n = gray.pixels.count
        var input = [Float](repeating: 0, count: n)
        var output = [Float](repeating: 0, count: n)
        guard gray.width >= 3, gray.height >= 3 else { return output }
        gray.pixels.withUnsafeBufferPointer { src in
            input.withUnsafeMutableBufferPointer { dst in
                vDSP_vfltu8(src.baseAddress!, 1, dst.baseAddress!, 1, vDSP_Length(n))
            }
        }
        let kernel: [Float] = [0, 1, 0,
                               1, -4, 1,
                               0, 1, 0]
        input.withUnsafeBufferPointer { a in
            kernel.withUnsafeBufferPointer { k in
                output.withUnsafeMutableBufferPointer { c in
                    vDSP_imgfir(a.baseAddress!, vDSP_Length(gray.height), vDSP_Length(gray.width),
                                k.baseAddress!, c.baseAddress!, 3, 3)
                }
            }
        }
        return output
    }

    /// Variance of `values` inside a rectangle, using Accelerate row by row.
    static func variance(_ values: [Float], _ w: Int, _ h: Int,
                         x0: Int, y0: Int, x1: Int, y1: Int) -> Double {
        let left = max(0, x0), right = min(w, x1)
        let top = max(0, y0), bottom = min(h, y1)
        guard right > left, bottom > top else { return 0 }
        let length = right - left
        var sum: Float = 0
        var sumSquares: Float = 0
        values.withUnsafeBufferPointer { p in
            for y in top..<bottom {
                let start = p.baseAddress! + y * w + left
                var s: Float = 0
                var sq: Float = 0
                vDSP_sve(start, 1, &s, vDSP_Length(length))
                vDSP_svesq(start, 1, &sq, vDSP_Length(length))
                sum += s
                sumSquares += sq
            }
        }
        let n = Double(length * (bottom - top))
        let mean = Double(sum) / n
        return max(0, Double(sumSquares) / n - mean * mean)
    }

    /// 64-bit dHash: shrink to 9×8 gray, compare each pixel with its right neighbour.
    static func differenceHash(_ image: CGImage) -> UInt64 {
        let small = grayscale(image, width: 9, height: 8)
        var hash: UInt64 = 0
        var bit: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                if small.pixels[y * 9 + x] > small.pixels[y * 9 + x + 1] {
                    hash |= (UInt64(1) << bit)
                }
                bit += 1
            }
        }
        return hash
    }

    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    // MARK: - Apple Vision

    struct VisionMeasurements {
        var aesthetics: Float?
        var isUtility: Bool?
        var embedding: Data?
        var embeddingScale: Float?
        var faceCount: Int?
        var faceQuality: Float?
    }

    /// Apple's on-device models: aesthetics score, "utility" flag and an image feature print.
    static func visionMeasurements(_ image: CGImage) -> VisionMeasurements {
        let aestheticsRequest = VNCalculateImageAestheticsScoresRequest()
        let printRequest = VNGenerateImageFeaturePrintRequest()
        let faceRequest = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        var result = VisionMeasurements()
        // Faces separately, so a face-detection failure can't cost the other measurements.
        if (try? handler.perform([faceRequest])) != nil {
            (result.faceCount, result.faceQuality) = faceSummary(faceRequest)
        }
        do {
            try handler.perform([aestheticsRequest, printRequest])
        } catch {
            return result
        }
        if let scores = aestheticsRequest.results?.first {
            result.aesthetics = scores.overallScore
            result.isUtility = scores.isUtility
        }
        if let print = printRequest.results?.first, print.elementType == .float {
            let floats: [Float] = print.data.withUnsafeBytes { raw in
                Array(raw.bindMemory(to: Float.self).prefix(print.elementCount))
            }
            let (bytes, scale) = compress(floats)
            result.embedding = bytes
            result.embeddingScale = scale
        }
        return result
    }

    struct GroupExtras {
        var faceCount: Int
        var faceQuality: Float?
        var brightFraction: Float
    }

    /// Faces and blown-out highlights, for picking the best of a group of similar shots. Run on
    /// its own for photos measured before these were (same 512 px preparation as `analyze`).
    static func groupExtras(_ input: CGImage) -> GroupExtras {
        let image = normalized(input, maxSide: 512)
        let gray = grayscale(image, maxSide: 512)
        let bright = gray.pixels.reduce(0) { $0 + ($1 > 245 ? 1 : 0) }
        var extras = GroupExtras(faceCount: 0, faceQuality: nil,
                                 brightFraction: Float(bright) / Float(max(1, gray.pixels.count)))
        let request = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if (try? handler.perform([request])) != nil {
            let (count, quality) = faceSummary(request)
            extras.faceCount = count ?? 0
            extras.faceQuality = quality
        }
        return extras
    }

    /// Number of faces, and the capture quality (0…1: sharp, eyes open, facing the camera) of
    /// the worst one — a group photo is only as good as the person who blinked.
    private static func faceSummary(_ request: VNDetectFaceCaptureQualityRequest) -> (Int?, Float?) {
        guard let faces = request.results else { return (nil, nil) }
        let qualities = faces.compactMap(\.faceCaptureQuality)
        return (faces.count, qualities.min())
    }

    // MARK: - Screenshots

    /// Reads an old screenshot and says what kind of throwaway it is (see
    /// `PhotoFeatures.screenshotTopic`). The text itself is never stored.
    static func screenshotTopic(_ image: CGImage) -> String {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        // A QR code or barcode is quick to find and settles it: no need to read the text.
        let barcodes = VNDetectBarcodesRequest()
        try? handler.perform([barcodes])
        if !(barcodes.results ?? []).isEmpty { return "code" }

        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate          // needed for Chinese
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = false
        text.minimumTextHeight = 0.012             // skip tiny print (status bar etc.): faster
        try? handler.perform([text])

        let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let all = lines.joined(separator: "\n")
        let range = NSRange(all.startIndex..., in: all)
        for (topic, patterns) in screenshotPatterns
        where patterns.contains(where: { $0.firstMatch(in: all, range: range) != nil }) {
            return topic
        }
        return all.count >= 40 ? "text" : ""
    }

    /// Throwaway screenshots, checked in this order. Chinese and English.
    static let screenshotPatterns: [(String, [NSRegularExpression])] = {
        let raw: [(String, [String])] = [
            ("verification", [
                "验证码|校验码|动态码|动态密码",
                "(?i)\\b(verification|security|confirmation|one[- ]time|login)\\s+code\\b",
                "(?i)\\bOTP\\b",
                "(?i)\\byour code is\\b",
            ]),
            ("order", [
                "取餐|叫号|排队号|订单号|取货码",
                "(?i)\\border\\s*(no\\.?|number|#)",
                "(?i)\\bpick[- ]?up\\s*(no\\.?|number|code)\\b",
                "(?i)\\bcollection\\s+(no\\.?|number)\\b",
                "(?i)\\byour order\\b",
            ]),
            ("delivery", [
                "快递|取件码|运单号|物流|外卖|美团|饿了么",
                "(?i)\\btracking\\s*(no\\.?|number)\\b",
                "(?i)\\b(uber eats|doordash|menulog|deliveroo)\\b",
                "(?i)\\bparcel\\b",
            ]),
            ("payment", [
                "支付成功|付款成功|转账成功|已收款|交易成功",
                "(?i)\\bpayment\\s+(successful|received|complete|approved)\\b",
                "(?i)\\btransaction\\s+(successful|approved|complete)\\b",
            ]),
        ]
        return raw.map { entry in
            (entry.0, entry.1.compactMap { pattern in try? NSRegularExpression(pattern: pattern) })
        }
    }()

    static let embeddingSize = 128

    /// Random projection to 128 numbers (same matrix every time), unit length, 1 byte each.
    static func compress(_ input: [Float]) -> (Data, Float) {
        let n = input.count
        var projected = [Float](repeating: 0, count: embeddingSize)
        for i in 0..<embeddingSize {
            var acc: Float = 0
            for j in 0..<n {
                acc += input[j] * projectionWeight(i * n + j)
            }
            projected[i] = acc
        }
        let norm = sqrt(projected.reduce(0) { $0 + $1 * $1 })
        if norm > 0 { projected = projected.map { $0 / norm } }
        let scale = max(projected.map { abs($0) }.max() ?? 1, 1e-6)
        let bytes = projected.map { UInt8(bitPattern: Int8(clamping: Int(($0 / scale * 127).rounded()))) }
        return (Data(bytes), scale)
    }

    /// Deterministic pseudo-random weight in [-1, 1) (splitmix64 of the index).
    static func projectionWeight(_ index: Int) -> Float {
        var z = UInt64(truncatingIfNeeded: index) &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Float(z >> 40) / Float(1 << 23) - 1
    }
}
