import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Photo_Tidy

/// Reading a folder of image files: what's picked up, and what's known about each file.
@Suite("Folder of photos")
struct FolderTests {

    @Test("Finds images in subfolders, skips other files, oldest first")
    func listing() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeJPEG(folder.appendingPathComponent("trip/IMG_0002.jpg"), taken: "2024:05:02 10:00:00", camera: true)
        try writeJPEG(folder.appendingPathComponent("IMG_0001.jpg"), taken: "2024:05:01 09:00:00", camera: true)
        try Data("not a photo".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data().write(to: folder.appendingPathComponent("clip.mov"))

        let items = FolderLibrary.fetchPhotos(in: folder)
        #expect(items.map(\.filename) == ["IMG_0001.jpg", "IMG_0002.jpg"])
        #expect(items.allSatisfy { $0.isFromCamera == true && !$0.isScreenshot })
    }

    @Test("Uses the date the photo was taken, not when the file was copied")
    func takenDate() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeJPEG(folder.appendingPathComponent("IMG_0001.jpg"), taken: "2019:12:25 08:30:00", camera: true)

        let date = try #require(FolderLibrary.fetchPhotos(in: folder).first?.creationDate)
        #expect(Calendar.current.component(.year, from: date) == 2019)
    }

    @Test("Recognises screenshots by name, and saved images by missing camera details")
    func kinds() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeJPEG(folder.appendingPathComponent("Screenshot 2024-05-01 at 10.00.00.png"), taken: nil, camera: false)
        try writeJPEG(folder.appendingPathComponent("mmexport1714550400000.jpg"), taken: nil, camera: false)

        let items = Dictionary(uniqueKeysWithValues: FolderLibrary.fetchPhotos(in: folder).map { ($0.filename, $0) })
        let screenshot = try #require(items["Screenshot 2024-05-01 at 10.00.00.png"])
        let saved = try #require(items["mmexport1714550400000.jpg"])
        #expect(screenshot.isScreenshot)
        #expect(!saved.isScreenshot)
        #expect(Rules().isSavedImage(saved))
        #expect(!Rules().isSavedImage(screenshot))
    }

    @Test("Thumbnails come straight from the file")
    func thumbnail() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("IMG_0001.jpg")
        try writeJPEG(url, taken: nil, camera: true)

        let item = try #require(FolderLibrary.fetchPhotos(in: folder).first)
        let image = try #require(await item.cgImage(side: 100))
        #expect(max(image.width, image.height) <= 100)
    }

    // MARK: - Helpers

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A small grey image, with the EXIF "taken" date and camera make if given.
    private func writeJPEG(_ url: URL, taken: String?, camera: Bool) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let image = context.makeImage()!

        let type = url.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let taken { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
        if camera { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "Apple"] }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }
}
