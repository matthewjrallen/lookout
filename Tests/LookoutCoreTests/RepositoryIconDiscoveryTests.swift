import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LookoutCore

struct RepositoryIconDiscoveryTests {
    @Test func ranksLocalIconsAndSkipsDuplicatesDependenciesAndSymlinks() async throws {
        let fixture = try IconFixture()
        let touch = try IconFixture.png(size: 180, red: 0.8)
        try fixture.write(touch, "public/apple-touch-icon-180x180-precomposed.png")
        try fixture.write(touch, "assets/images/apple-touch-icon.png")
        try fixture.write(IconFixture.png(size: 64, red: 0.3), "app/favicon.png")
        try fixture.write(IconFixture.png(size: 32, red: 0.5), "nested/frontend/static/favicon-32x32.png")
        try fixture.write(IconFixture.png(size: 512, red: 0.1), "node_modules/apple-touch-icon.png")
        try fixture.write(IconFixture.png(size: 512, red: 0.2), "backup/apple-touch-icon.png")
        try fixture.write(IconFixture.png(size: 512, red: 0.4), "public/logo.png")
        try fixture.write(Data("<svg><script /></svg>".utf8), "favicon.svg")
        let outside = try IconFixture()
        try outside.write(IconFixture.png(size: 600, red: 0.9), "public/apple-touch-icon.png")
        try FileManager.default.createSymbolicLink(at: fixture.root.appending(path: "static"),
                                                   withDestinationURL: outside.root.appending(path: "public"))
        try FileManager.default.createSymbolicLink(at: fixture.root.appending(path: "apple-touch-icon.png"),
                                                   withDestinationURL: outside.root.appending(path: "public/apple-touch-icon.png"))
        let result = await fixture.library.discovery(path: fixture.path, websites: .init())
        #expect(result.candidates.count == 3)
        #expect(result.recommended?.origin.width == 180)
        #expect(Set(result.candidates.map(\.origin.width)) == [180, 64, 32])
        #expect(result.candidates.contains { $0.origin.location == "nested/frontend/static/favicon-32x32.png" })
    }

    @Test func listsWordPressThemesWithoutRecommendingAnUnknownActiveTheme() async throws {
        let fixture = try IconFixture()
        let icon = try IconFixture.png(size: 180, red: 0.3)
        try fixture.write(icon, "web/wp-content/themes/first/assets/images/site-icon.png")
        try fixture.write(icon, "web/wp-content/themes/second/favicon.png")
        let unusedCatalogue = "web/wp-content/themes/second/Assets.xcassets/AppIcon.appiconset/"
        try fixture.write(Data(#"{"images":[{"filename":"theme.png","idiom":"mac"}]}"#.utf8), unusedCatalogue + "Contents.json")
        try fixture.write(icon, unusedCatalogue + "theme.png")
        let result = await fixture.library.discovery(path: fixture.path, websites: .init())
        #expect(result.recommended == nil)
        #expect(result.candidates.count == 2)
        #expect(result.candidates.allSatisfy { $0.origin.source == .wordPressTheme })
        #expect(Set(result.candidates.compactMap { LocalRepositoryIcons.theme(in: $0.origin.location) })
                == ["web/wp-content/themes/first", "web/wp-content/themes/second"])
    }

    @Test func usesMacAssetCatalogueMetadataAndHighestQualitySquareImage() async throws {
        let fixture = try IconFixture()
        let catalogue = "Sources/Application/Resources/Assets.xcassets/AppIcon.appiconset/"
        try fixture.write(Data("""
        {"images":[{"filename":"small.png","idiom":"mac","size":"16x16","scale":"2x"},
                   {"filename":"large.png","idiom":"mac","size":"256x256","scale":"2x"},
                   {"filename":"other.png","idiom":"iphone"},
                   {"filename":"../outside.png","idiom":"mac"}]}
        """.utf8), catalogue + "Contents.json")
        try fixture.write(IconFixture.png(size: 32, red: 0.3), catalogue + "small.png")
        try fixture.write(IconFixture.png(size: 512, red: 0.5), catalogue + "large.png")
        try fixture.write(IconFixture.png(size: 1024, red: 0.6), catalogue + "other.png")
        try fixture.write(IconFixture.png(size: 1024, red: 0.7), catalogue + "../outside.png")
        try fixture.write(IconFixture.png(size: 180, red: 0.8), "apple-touch-icon.png")
        let result = await fixture.library.discovery(path: fixture.path, websites: .init())
        #expect(result.candidates.count == 3)
        #expect(result.recommended?.origin.source == .applicationAsset)
        #expect(result.recommended?.origin.location == catalogue + "large.png")
        #expect(result.recommended?.origin.width == 512)
    }

    @Test func usesLargestRepresentationInICNSAndPreservesICOAsFallback() async throws {
        let fixture = try IconFixture()
        let small = try IconFixture.png(size: 16, red: 0.5)
        let large = try IconFixture.png(size: 256, red: 0.8)
        func word(_ value: Int) -> Data {
            withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
        }
        let icns = Data("icns".utf8) + word(24 + small.count + large.count)
            + Data("icp4".utf8) + word(8 + small.count) + small
            + Data("ic08".utf8) + word(8 + large.count) + large
        try fixture.write(icns, "Resources/AppIcon.icns")
        let result = await fixture.library.discovery(path: fixture.path, websites: .init())
        #expect(result.recommended?.origin.format == "ICNS")
        #expect(result.recommended?.origin.width == 256)

        var ico = Data([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0])
        ico.append(withUnsafeBytes(of: UInt32(small.count).littleEndian) { Data($0) })
        ico.append(contentsOf: [22, 0, 0, 0])
        ico.append(small)
        let website = try IconFixture()
        try website.write(ico, "favicon.ico")
        #expect(await website.library.discovery(path: website.path, websites: .init()).recommended?.origin.format == "ICO")
        try website.write(IconFixture.png(size: 180, red: 0.2), "apple-touch-icon.png")
        #expect(await website.library.rescan(path: website.path, websites: .init()).recommended?.origin.format == "PNG")
    }

    @Test func rescansOneRepositoryAndKeepsManualImagesIndependentOfSources() async throws {
        let fixture = try IconFixture()
        let second = try IconFixture()
        let library = fixture.library
        #expect(await library.displayData(.automatic, path: fixture.path) == nil)
        #expect(await library.displayData(.automatic, path: second.path) == nil)
        try fixture.write(IconFixture.png(size: 180, red: 0.2), "public/apple-touch-icon.png")
        try second.write(IconFixture.png(size: 256, red: 0.8), "assets/favicon.png")
        #expect(await library.displayData(.automatic, path: fixture.path) == nil)
        let result = await library.rescan(path: fixture.path, websites: .init())
        let candidate = try #require(result.recommended)
        let id = try await library.storeCandidate(candidate)
        #expect(id == candidate.id)
        #expect(await library.displayData(.automatic, path: second.path) == nil)
        try FileManager.default.removeItem(at: fixture.root.appending(path: "public"))
        let newImage = try IconFixture.png(size: 128, red: 0.5)
        try fixture.write(newImage, "favicon.png")
        _ = await library.rescan(path: fixture.path, websites: .init())
        #expect(await library.displayData(.automatic, path: fixture.path) != candidate.png)
        #expect(await library.displayData(.image(id), path: fixture.path) == candidate.png)
        #expect(await fixture.library.displayData(.image(id), path: fixture.path) == candidate.png)
        #expect(await library.displayData(.symbol("star"), path: fixture.path) == nil)
    }

    @Test func decodesWebPAndRejectsActiveSVGAndInvalidData() throws {
        let webp = try #require(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"))
        let decoded = try RepositoryIconLibrary.decode(webp)
        #expect(decoded.format == "WebP")
        #expect(decoded.width == 1)
        #expect(throws: RepositoryIconError.self) {
            try RepositoryIconLibrary.decode(Data("<svg xmlns='http://www.w3.org/2000/svg'><image href='http://example.com'/></svg>".utf8))
        }
        #expect(throws: RepositoryIconError.self) { try RepositoryIconLibrary.decode(Data([0, 2, 5])) }
    }

    @Test func decodesPreviousAppearancePreferencesWithoutOrigin() throws {
        struct OldAppearance: Encodable {
            let name = "Old Icon"
            let icon: RepositoryIcon
            let colour = "28948F"
        }
        for icon in [RepositoryIcon.automatic, .symbol("globe"), .image(String(repeating: "a", count: 64))] {
            let legacy = try PropertyListEncoder().encode(OldAppearance(icon: icon))
            let value = try PropertyListDecoder().decode(RepositoryPersonalisation.self, from: legacy)
            #expect(value.name == "Old Icon")
            #expect(value.icon == icon)
            #expect(value.iconOrigin == nil)
            #expect(value.colour == "28948F")
        }
    }
}

final class IconFixture {
    let root: URL
    var path: String { root.path }
    var library: RepositoryIconLibrary { RepositoryIconLibrary(directory: root.appending(path: "managed")) }

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "LookoutIconTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ data: Data, _ name: String) throws {
        let file = root.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    static func png(size: Int, red: CGFloat) throws -> Data {
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0.4, blue: 0.6, alpha: 0.6)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }
}
