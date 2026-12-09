import Foundation
@testable import Hauptgang
import XCTest

final class IngredientFormatterTests: XCTestCase {
    func testFormatQuantity_amountsUnitsRangesAndNilCases() {
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "200"), amountMax: nil, unit: "g"),
            "200 g"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "200.0"), amountMax: nil, unit: "g"),
            "200 g"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(
                amount: Decimal(string: "200"),
                amountMax: Decimal(string: "250"),
                unit: "g"
            ),
            "200\u{2013}250 g"
        )
        XCTAssertEqual(IngredientFormatter.formatQuantity(amount: nil, amountMax: nil, unit: "pinch"), "pinch")
        XCTAssertEqual(IngredientFormatter.formatQuantity(amount: nil, amountMax: nil, unit: nil), "")
    }

    func testFormatQuantity_fractionsAndScaling() {
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "0.5"), amountMax: nil, unit: "tsp"),
            "½ tsp"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "0.25"), amountMax: nil, unit: "cup"),
            "¼ cup"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "200"), amountMax: nil, unit: "g", scale: 2),
            "400 g"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(
                amount: Decimal(string: "200"),
                amountMax: Decimal(string: "250"),
                unit: "g",
                scale: 2
            ),
            "400\u{2013}500 g"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(amount: Decimal(string: "0.3333"), amountMax: nil, unit: "tsp"),
            "⅓ tsp"
        )
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(
                amount: Decimal(string: "0.3333"),
                amountMax: nil,
                unit: "tsp",
                scale: 2
            ),
            "⅔ tsp"
        )
    }

    func testFormatAmount_andLocaleFormatting() throws {
        let usLocale = Locale(identifier: "en_US")
        XCTAssertEqual(
            try IngredientFormatter.formatAmount(XCTUnwrap(Decimal(string: "200.00")), locale: usLocale),
            "200"
        )
        XCTAssertEqual(try IngredientFormatter.formatAmount(XCTUnwrap(Decimal(string: "1.5")), locale: usLocale), "1.5")
        XCTAssertEqual(try IngredientFormatter.formatAmount(XCTUnwrap(Decimal(string: "0.5")), locale: usLocale), "½")

        let plLocale = Locale(identifier: "pl_PL")
        XCTAssertEqual(
            IngredientFormatter.formatQuantity(
                amount: Decimal(string: "1.5"),
                amountMax: Decimal(string: "2.75"),
                unit: "kg",
                locale: plLocale
            ),
            "1,5–2,75 kg"
        )
        XCTAssertEqual(try IngredientFormatter.formatAmount(XCTUnwrap(Decimal(string: "0.5")), locale: plLocale), "½")
        XCTAssertEqual(
            try IngredientFormatter.formatAmount(XCTUnwrap(Decimal(string: "1.234")), locale: plLocale),
            "1,23"
        )
    }
}
