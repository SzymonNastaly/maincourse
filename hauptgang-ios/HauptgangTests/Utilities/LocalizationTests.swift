import Foundation
@testable import Hauptgang
import XCTest

final class LocalizationTests: XCTestCase {
    func testDurationStaysInMinutesAcrossLocales() {
        for (identifier, expected) in [("en_US", "90m"), ("pl_PL", "90min"), ("de_DE", "90min")] {
            let locale = Locale(identifier: identifier)
            XCTAssertEqual(RecipeDisplayFormatter.minutes(90, locale: locale), expected)
        }
    }

    func testDefaultCookbookNameUsesTheMarkerNotTheStoredName() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func cookbook(_ json: String) throws -> Cookbook {
            try decoder.decode(Cookbook.self, from: Data(json.utf8))
        }
        let personal = try cookbook(
            #"{"id":1,"name":"My Recipes","default_name":true,"personal":true,"recipe_count":0,"members":[]}"#
        )
        XCTAssertEqual(personal.displayName, "My Recipes")
        let shared = try cookbook(
            #"{"id":2,"name":"My Recipes","default_name":false,"personal":false,"recipe_count":0,"members":[]}"#
        )
        XCTAssertEqual(shared.displayName, "My Recipes")
        XCTAssertNotEqual(shared.defaultName, true)

        // Cookbooks cached before the marker existed still decode and keep their name.
        let cached = try JSONDecoder().decode(Cookbook.self, from: Data(
            #"{"id":3,"name":"Family","personal":false,"recipeCount":0,"members":[]}"#.utf8
        ))
        XCTAssertNil(cached.defaultName)
        XCTAssertEqual(cached.displayName, "Family")
    }

    func testGermanAndPolishLocalizationsAreBundledInAppAndExtension() throws {
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensionBundle = try XCTUnwrap(
            Bundle(url: plugins.appendingPathComponent("ImportRecipeExtension.appex"))
        )
        for language in ["de", "pl"] {
            for bundle in [Bundle.main, extensionBundle] {
                let name = bundle.bundleURL.lastPathComponent
                let path = try XCTUnwrap(
                    bundle.path(forResource: language, ofType: "lproj"),
                    "\(language) missing from \(name)"
                )
                XCTAssertNotNil(Bundle(path: path), "\(language).lproj failed to load in \(name)")
            }
        }
    }
}
