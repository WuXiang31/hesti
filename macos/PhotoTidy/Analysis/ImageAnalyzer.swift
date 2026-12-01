import CoreGraphics
import Foundation
import Vision

/// Measures one photo from a small preview. Pure computation, safe to call off the main thread.
enum ImageAnalyzer {
    static func analyze(_ image: CGImage) -> PhotoFeatures {
        let gray = grayscale(image, maxSide: 512)
        let w = gray.width, h = gray.height
        let whole = laplacianVariance(gray.pixels, w, h, x0: 0, y0: 0, x1: w, y1: h)
        let center = laplacianVariance(gray.pixels, w, h, x0: w / 4, y0: h / 4, x1: 3 * w / 4, y1: 3 * h / 4)

        var sum = 0
        var dark = 0
        for value in gray.pixels {
            sum += Int(value)
            if value < 25 { dark += 1 }
        }
        let count = max(1, gray.pixels.count)
        let scores = aestheticsScores(image)

        return PhotoFeatures(
            sharpness: Float(log1p(whole)),
            sharpnessCenter: Float(log1p(center)),
            brightness: Float(sum) / Float(count) / 255,
            darkFraction: Float(dark) / Float(count),
            dhash: differenceHash(image),
            aesthetics: scores?.overall,
            isUtility: scores?.isUtility
        )
    }

    // MARK: - Pixels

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

    /// Variance of the 4-neighbour Laplacian inside a rectangle — the classic blur measure.
    static func laplacianVariance(_ p: [UInt8], _ w: Int, _ h: Int,
                                  x0: Int, y0: Int, x1: Int, y1: Int) -> Double {
        guard w >= 3, h >= 3 else { return 0 }
        var sum = 0.0
        var sumSquares = 0.0
        var n = 0.0
        for y in stride(from: max(1, y0), to: min(h - 1, y1), by: 1) {
            let row = y * w
            for x in stride(from: max(1, x0), to: min(w - 1, x1), by: 1) {
                let i = row + x
                let v = Double(p[i - 1]) + Double(p[i + 1]) + Double(p[i - w]) + Double(p[i + w]) - 4 * Double(p[i])
                sum += v
                sumSquares += v * v
                n += 1
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n
        return max(0, sumSquares / n - mean * mean)
    }

    /// 64-bit dHash: shrink to 9×8 gray, compare each pixel with its right neighbour.
    static func differenceHash(_ image: CGImage) -> UInt64 {
        let small = grayscale(image, width: 9, height: 8)
        var hash: UInt64 = 0
        var bit: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                if small.pixels[y * 9 + x] > small.pixels[y * 9 + x + 1] {
                    hash |= (1 << bit)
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

    /// Apple's on-device aesthetics model: overall score (-1…1) and whether it's a "utility" shot.
    static func aestheticsScores(_ image: CGImage) -> (overall: Float, isUtility: Bool)? {
        let request = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let result = request.results?.first else { return nil }
        return (result.overallScore, result.isUtility)
    }
}
