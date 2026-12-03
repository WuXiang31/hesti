import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Testing
@testable import Photo_Tidy

/// Draws fake screenshots and runs them through the same text recognition the app uses, so
/// the throwaway-screenshot rules are checked end to end (including Chinese).
@Suite("Screenshot reading")
struct ScreenshotTests {

    @Test("Throwaway screenshots are recognised", arguments: [
        ("McDonald's\nOrder Number\n284\nPlease wait for your number", "order"),
        ("取餐号\nA128\n请留意叫号", "order"),
        ("Coles Click & Collect\nCollection number 7", "order"),
        ("【某银行】您的验证码是 482913，5分钟内有效，请勿泄露。", "verification"),
        ("Your verification code is 1234. It expires in 10 minutes.", "verification"),
        ("Your parcel is on its way\nTracking number: AU123456789", "delivery"),
        ("您的快递已到驿站\n取件码 6-2-3018", "delivery"),
        ("支付成功\n¥32.00\n完成", "payment"),
        ("Payment successful\n$18.50 to Ichimaki", "payment"),
    ])
    func throwaway(text: String, expected: String) {
        #expect(ImageAnalyzer.screenshotTopic(screenshot(text)) == expected)
    }

    @Test("Notes and chats are left alone")
    func mostlyText() {
        let notes = """
        FIT2099 group meeting
        Hamish: finish the UML diagram by Friday
        Atharva: write the design rationale
        Next meeting on Monday after the lecture, bring laptops
        """
        #expect(ImageAnalyzer.screenshotTopic(screenshot(notes)) == "text")
    }

    @Test("A screenshot with almost nothing to read is 'unclear'")
    func littleText() {
        #expect(ImageAnalyzer.screenshotTopic(screenshot("OK")) == "")
    }

    @Test("A QR code counts as throwaway")
    func qrCode() {
        #expect(ImageAnalyzer.screenshotTopic(screenshot("", qr: "https://example.com/ticket/123")) == "code")
    }

    // MARK: - Helpers

    /// A phone-shaped white image with black text, at the size the app reads screenshots
    /// (1600 px tall).
    private func screenshot(_ text: String, qr: String? = nil) -> CGImage {
        let size = CGSize(width: 738, height: 1600)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))

        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 34),
            .foregroundColor: NSColor.black,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 40, y: 200, width: size.width - 80, height: size.height - 400), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil), context)

        if let qr {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(qr.utf8)
            let code = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
            let image = CIContext().createCGImage(code, from: code.extent)!
            context.draw(image, in: CGRect(x: (size.width - code.extent.width) / 2, y: 500,
                                           width: code.extent.width, height: code.extent.height))
        }
        return context.makeImage()!
    }
}
