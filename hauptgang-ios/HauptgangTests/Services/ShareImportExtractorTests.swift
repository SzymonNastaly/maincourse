@testable import Hauptgang
import UniformTypeIdentifiers
import XCTest

final class ShareImportExtractorTests: XCTestCase {
    func testPropertyList_withValidJSResults_returnsSuccessPageContent() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/recipe"))
        let provider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.propertyList.identifier],
            loadItemResults: [
                UTType.propertyList.identifier: .success(self.makePropertyList(jsValues: [
                    "url": url.absoluteString,
                    "jsonLd": ["{\"@type\":\"Recipe\"}"],
                    "metaTags": ["og:title": "Example Recipe"],
                    "coverImageCandidates": ["https://example.com/cover.jpg"],
                    "html": "<body><article>Recipe</article></body>"
                ]))
            ]
        )

        let result = await ShareImportExtractor.extractWebPageData(from: [provider])
        guard case let .success(pageContent) = result else {
            return XCTFail("Expected .success but got \(result)")
        }

        XCTAssertEqual(pageContent.url, url)
        XCTAssertEqual(pageContent.jsonLd.count, 1)
        XCTAssertEqual(pageContent.metaTags["og:title"], "Example Recipe")
        XCTAssertEqual(pageContent.coverImageCandidates, ["https://example.com/cover.jpg"])
        XCTAssertEqual(pageContent.html, "<body><article>Recipe</article></body>")
    }

    func testPropertyList_withEmptyJSResults_butURLInside_returnsUrlOnly() async throws {
        let fallbackURL = try XCTUnwrap(URL(string: "https://example.com/from-plist"))
        let provider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.propertyList.identifier],
            loadItemResults: [
                UTType.propertyList.identifier: .success([
                    NSExtensionJavaScriptPreprocessingResultsKey: [:] as NSDictionary,
                    "URL": fallbackURL.absoluteString
                ] as NSDictionary)
            ]
        )

        let result = await ShareImportExtractor.extractWebPageData(from: [provider])
        guard case let .urlOnly(url) = result else {
            return XCTFail("Expected .urlOnly but got \(result)")
        }

        XCTAssertEqual(url, fallbackURL)
    }

    func testNoURL_thenImageAttachment_returnsImageURL() async throws {
        let sourceImageURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jpg")
        try Data([0x01, 0x02, 0x03]).write(to: sourceImageURL)

        let provider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.image.identifier],
            loadFileRepresentationResults: [UTType.image.identifier: .success(sourceImageURL)]
        )

        let extractedURL = await ShareImportExtractor.extractImageFileURL(from: [provider])
        XCTAssertNotNil(extractedURL)
        if let extractedURL {
            XCTAssertTrue(FileManager.default.fileExists(atPath: extractedURL.path))
            try? FileManager.default.removeItem(at: extractedURL)
        }
        try? FileManager.default.removeItem(at: sourceImageURL)
    }

    func testPropertyList_withError_doesNotCrash_andFallsBack() async throws {
        struct TestError: Error {}

        let propertyListProvider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.propertyList.identifier],
            loadItemResults: [UTType.propertyList.identifier: .failure(TestError())]
        )
        let plainTextURL = try XCTUnwrap(URL(string: "https://example.com/fallback-after-error"))
        let plainTextProvider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.plainText.identifier],
            loadItemResults: [UTType.plainText.identifier: .success(plainTextURL.absoluteString as NSString)]
        )

        let webResult = await ShareImportExtractor.extractWebPageData(from: [propertyListProvider, plainTextProvider])
        if case .none = webResult {
            // expected
        } else {
            XCTFail("Expected .none after property-list error but got \(webResult)")
        }

        let url = await ShareImportExtractor.extractURL(from: [propertyListProvider, plainTextProvider])
        XCTAssertEqual(url, plainTextURL)
    }

    func testPropertyList_urlFallbackSearch_respectsDepthLimit() async throws {
        let withinURL = try XCTUnwrap(URL(string: "https://example.com/deep-url"))
        let withinProvider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.propertyList.identifier],
            loadItemResults: [
                UTType.propertyList.identifier: .success([
                    NSExtensionJavaScriptPreprocessingResultsKey: self.makeDeepNestedDictionary(
                        depth: 12,
                        leafKey: "url",
                        leafValue: withinURL.absoluteString
                    )
                ] as NSDictionary)
            ]
        )
        let withinResult = await ShareImportExtractor.extractWebPageData(from: [withinProvider])
        guard case let .urlOnly(url) = withinResult else {
            return XCTFail("Expected .urlOnly within depth limit but got \(withinResult)")
        }
        XCTAssertEqual(url, withinURL)

        let tooDeepProvider = FakeShareItemProvider(
            registeredTypeIdentifiers: [UTType.propertyList.identifier],
            loadItemResults: [
                UTType.propertyList.identifier: .success([
                    NSExtensionJavaScriptPreprocessingResultsKey: self.makeDeepNestedDictionary(
                        depth: 25,
                        leafKey: "url",
                        leafValue: "https://example.com/too-deep"
                    )
                ] as NSDictionary)
            ]
        )
        let tooDeepResult = await ShareImportExtractor.extractWebPageData(from: [tooDeepProvider])
        guard case .none = tooDeepResult else {
            return XCTFail("Expected .none beyond depth limit but got \(tooDeepResult)")
        }
    }

    private func makePropertyList(jsValues: [String: Any]) -> NSDictionary {
        [NSExtensionJavaScriptPreprocessingResultsKey: jsValues] as NSDictionary
    }

    private func makeDeepNestedDictionary(depth: Int, leafKey: String, leafValue: String) -> NSDictionary {
        var current: NSDictionary = [leafKey: leafValue]
        for _ in 0 ..< depth {
            current = ["child": current]
        }
        return current
    }
}

private final class FakeShareItemProvider: ShareItemProviding {
    let registeredTypeIdentifiers: [String]
    private let loadItemResults: [String: Result<NSSecureCoding?, Error>]
    private let loadFileRepresentationResults: [String: Result<URL?, Error>]

    init(
        registeredTypeIdentifiers: [String],
        loadItemResults: [String: Result<NSSecureCoding?, Error>] = [:],
        loadFileRepresentationResults: [String: Result<URL?, Error>] = [:]
    ) {
        self.registeredTypeIdentifiers = registeredTypeIdentifiers
        self.loadItemResults = loadItemResults
        self.loadFileRepresentationResults = loadFileRepresentationResults
    }

    func hasItemConformingToTypeIdentifier(_ typeIdentifier: String) -> Bool {
        self.registeredTypeIdentifiers.contains(typeIdentifier)
    }

    func loadItem(
        forTypeIdentifier typeIdentifier: String,
        options _: [AnyHashable: Any]?
    ) async throws -> NSSecureCoding? {
        guard let result = loadItemResults[typeIdentifier] else {
            return nil
        }
        return try result.get()
    }

    func loadFileRepresentation(forTypeIdentifier typeIdentifier: String) async throws -> URL? {
        guard let result = loadFileRepresentationResults[typeIdentifier] else {
            return nil
        }
        return try result.get()
    }
}
