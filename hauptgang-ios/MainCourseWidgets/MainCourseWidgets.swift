import AppIntents
import SwiftUI
import UIKit
import WidgetKit

@main
struct MainCourseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ShoppingListWidget()
        RediscoverWidget()
        ShoppingListControl()
    }
}

// MARK: - Shopping

struct ShoppingProvider: TimelineProvider {
    func placeholder(in _: Context) -> ShoppingEntry {
        ShoppingEntry(list: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (ShoppingEntry) -> Void) {
        completion(context.isPreview ? ShoppingEntry(list: .sample) : Self.current())
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<ShoppingEntry>) -> Void) {
        completion(Timeline(entries: [Self.current()], policy: .never))
    }

    static func current() -> ShoppingEntry {
        ShoppingEntry(list: WidgetShared.read(WidgetShoppingList.self, from: WidgetShoppingList.file) ?? .empty)
    }
}

struct ShoppingListWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.shoppingList, provider: ShoppingProvider()) { entry in
            WidgetFamilyReader { family in
                ShoppingWidgetView(entry: entry, family: family)
            }
            .widgetURL(WidgetLink.shoppingList(cookbookId: entry.list.cookbookId))
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Shopping List")
        .description("See what’s left to buy. Tap anywhere to open your list.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryCircular, .accessoryInline
        ])
    }
}

private struct WidgetFamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View {
        self.content(self.family)
    }
}

// MARK: - Recipes

struct RecipeProvider: TimelineProvider {
    func placeholder(in _: Context) -> RecipeEntry {
        RecipeEntry(date: .now, cookbookId: nil, card: RecipeCard(recipe: WidgetRecipes.sample, image: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (RecipeEntry) -> Void) {
        let recipes = Self.load()
        if context.isPreview, recipes.rediscover.isEmpty {
            completion(self.placeholder(in: context))
        } else {
            completion(self.entries(from: recipes, now: .now).first ?? self.placeholder(in: context))
        }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<RecipeEntry>) -> Void) {
        let entries = self.entries(from: Self.load(), now: .now)
        completion(Timeline(entries: entries, policy: entries.count > 1 ? .atEnd : .never))
    }

    private static func load() -> WidgetRecipes {
        WidgetShared.read(WidgetRecipes.self, from: WidgetRecipes.file) ?? .empty
    }

    private func entries(from recipes: WidgetRecipes, now: Date) -> [RecipeEntry] {
        guard !recipes.rediscover.isEmpty else {
            return [RecipeEntry(date: now, cookbookId: recipes.cookbookId, card: nil)]
        }
        return recipes.rediscover.enumerated().map { step, recipe in
            let image = recipe.imageFileName
                .flatMap(WidgetShared.imageURL(fileName:))
                .flatMap { UIImage(contentsOfFile: $0.path) }
            return RecipeEntry(
                date: now.addingTimeInterval(Double(step) * 3 * 60 * 60),
                cookbookId: recipes.cookbookId,
                card: RecipeCard(recipe: recipe, image: image)
            )
        }
    }
}

struct RediscoverWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.rediscover, provider: RecipeProvider()) { entry in
            WidgetFamilyReader { family in
                RediscoverView(entry: entry, family: family)
            }
            .widgetURL(entry.card.map { WidgetLink.recipe(id: $0.recipe.id, cookbookId: entry.cookbookId) })
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Cook It Again")
        .description("Rediscover a recipe from your cookbook.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Control Center

struct ShoppingListControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.hauptgang.control.shopping-list") {
            ControlWidgetButton(action: OpenShoppingListIntent()) {
                Label("Shopping List", systemImage: "cart")
            }
        }
        .displayName("Shopping List")
        .description("Open your shopping list.")
    }
}

// MARK: - Gallery data

extension WidgetShoppingList {
    static let sample = WidgetShoppingList(
        cookbookId: nil,
        cookbookName: String(localized: "Shopping List"),
        items: [
            .init(clientId: "1", name: "Cherry tomatoes", details: "500 g", category: "produce"),
            .init(clientId: "2", name: "Basil", details: "1 bunch", category: "produce"),
            .init(clientId: "3", name: "Burrata", details: "2", category: "dairy_eggs"),
            .init(clientId: "4", name: "Orzo", details: "300 g", category: "pantry"),
            .init(clientId: "5", name: "Sourdough", details: nil, category: "bakery"),
            .init(clientId: "6", name: "Olive oil", details: nil, category: "oils_spices_condiments")
        ]
    )
}

extension WidgetRecipes {
    static let sample = Recipe(
        id: 1,
        name: "Tomato orzo with burrata",
        totalMinutes: 30,
        savedAt: nil,
        imageFileName: nil
    )
}
