import CoreText
import SwiftUI
import UIKit
import WidgetKit
import XCTest

/// Renders every widget variant with sample data to `tmp/widget-shots/` at the
/// repository root. A design harness, not a test of behaviour.
@MainActor
final class WidgetSnapshotRenderTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let output = repoRoot.appendingPathComponent("tmp/widget-shots", isDirectory: true)

    private static let sizes: [WidgetFamily: CGSize] = [
        .systemSmall: CGSize(width: 170, height: 170),
        .systemMedium: CGSize(width: 364, height: 170),
        .systemLarge: CGSize(width: 364, height: 382),
        .accessoryRectangular: CGSize(width: 172, height: 76),
        .accessoryCircular: CGSize(width: 76, height: 76),
        .accessoryInline: CGSize(width: 300, height: 26)
    ]

    override func setUp() async throws {
        for font in ["IBMPlexMono-Medium", "IBMPlexMono-Regular"] {
            let url = Self.repoRoot.appendingPathComponent("hauptgang-ios/Hauptgang/Resources/Fonts/\(font).ttf")
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
    }

    func testRenderShoppingVariants() throws {
        let entry = ShoppingEntry(list: Self.shoppingList)
        let empty = ShoppingEntry(list: .empty)

        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            try self.render("shopping-\(family)", family: family) { ShoppingWidgetView(
                entry: entry,
                family: family
            ) }
        }
        try self.render("shopping-empty", family: .systemSmall) { ShoppingWidgetView(
            entry: empty,
            family: .systemSmall
        ) }
        for family in [WidgetFamily.accessoryRectangular, .accessoryCircular, .accessoryInline] {
            try self.render("lockscreen-\(family)", family: family, accessory: true) {
                ShoppingWidgetView(entry: entry, family: family)
            }
        }
    }

    func testRenderRecipeVariants() throws {
        let card = RecipeCard(recipe: Self.recipe, image: Self.photo(Self.recipe.imageFileName))
        let entry = RecipeEntry(date: .now, cookbookId: 1, card: card)
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            try self.render("rediscover-\(family)", family: family, margins: false) { RediscoverView(
                entry: entry,
                family: family
            ) }
        }
    }

    // MARK: - Rendering

    private func render(
        _ name: String,
        family: WidgetFamily,
        margins: Bool = true,
        accessory: Bool = false,
        @ViewBuilder content: () -> some View
    ) throws {
        let size = try XCTUnwrap(Self.sizes[family])
        let view = content()
            .padding(accessory ? 0 : (margins ? 16 : 0))
            .frame(width: size.width, height: size.height)
            .background(accessory ? Color.black.opacity(0.55) : Color.mcSurface)
            .foregroundStyle(accessory ? Color.white : Color.mcInk)
            .environment(\.colorScheme, accessory ? .dark : .light)
            .clipShape(RoundedRectangle(
                cornerRadius: accessory ? (family == .accessoryCircular ? 38 : 12) : 22,
                style: .continuous
            ))
            .padding(12)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let data = try XCTUnwrap(renderer.uiImage?.pngData(), "rendered \(name)")
        try data.write(to: Self.output.appendingPathComponent("\(name).png"))
    }

    private static func photo(_ name: String?) -> UIImage? {
        guard let name else { return nil }
        let url = self.repoRoot.appendingPathComponent("screenshots/photos/\(name)")
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return image.preparingThumbnail(of: CGSize(width: 600, height: 400)) ?? image
    }

    // MARK: - Sample data

    private static let shoppingList = WidgetShoppingList(
        cookbookId: 1,
        cookbookName: "Home",
        items: [
            .init(clientId: "1", name: "Cherry tomatoes", details: "500 g", category: "produce"),
            .init(clientId: "2", name: "Basil", details: "1 bunch", category: "produce"),
            .init(clientId: "3", name: "Lemons", details: "2", category: "produce"),
            .init(clientId: "4", name: "Sourdough", details: nil, category: "bakery"),
            .init(clientId: "5", name: "Salmon fillets", details: "4", category: "meat_seafood"),
            .init(clientId: "6", name: "Burrata", details: "2", category: "dairy_eggs"),
            .init(clientId: "7", name: "Greek yoghurt", details: "500 g", category: "dairy_eggs"),
            .init(clientId: "8", name: "Eggs", details: "10", category: "dairy_eggs"),
            .init(clientId: "9", name: "Orzo", details: "300 g", category: "pantry"),
            .init(clientId: "10", name: "Coconut milk", details: "2 tins", category: "pantry"),
            .init(clientId: "11", name: "Harissa", details: nil, category: "oils_spices_condiments"),
            .init(clientId: "12", name: "Frozen peas", details: nil, category: "frozen"),
            .init(clientId: "13", name: "Dish soap", details: nil, category: "household")
        ]
    )

    private static let recipe = WidgetRecipes.Recipe(
        id: 11,
        name: "Peach & burrata salad",
        totalMinutes: 15,
        savedAt: Date.now.addingTimeInterval(-24 * 86400),
        imageFileName: "peach-burrata-salad.png"
    )
}
