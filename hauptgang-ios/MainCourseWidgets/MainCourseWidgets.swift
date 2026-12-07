import AppIntents
import SwiftUI
import UIKit
import WidgetKit

@main
struct MainCourseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ShoppingListWidget()
        ShoppingGlanceWidget()
        RediscoverWidget()
        RecentlySavedWidget()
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
        let list = WidgetShared.read(WidgetShoppingList.self, from: WidgetShoppingList.file) ?? .empty
        let marks = WidgetShared.read([WidgetCheckMark].self, from: WidgetCheckMark.file) ?? []
        return ShoppingEntry(list: list, marks: marks)
    }
}

struct ShoppingListWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.shoppingList, provider: ShoppingProvider()) { entry in
            ShoppingFamilyReader { family in
                ShoppingChecklistView(entry: entry, family: family)
            }
            .widgetURL(WidgetLink.shoppingList(cookbookId: entry.list.cookbookId))
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Shopping List")
        .description("Tick items off without opening the app.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryCircular, .accessoryInline
        ])
    }
}

struct ShoppingGlanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.shoppingGlance, provider: ShoppingProvider()) { entry in
            ShoppingFamilyReader { family in
                ShoppingGlanceView(entry: entry, family: family)
            }
            .widgetURL(WidgetLink.shoppingList(cookbookId: entry.list.cookbookId))
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Shopping by Aisle")
        .description("How much is left, aisle by aisle.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ShoppingFamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View {
        self.content(self.family)
    }
}

// MARK: - Recipes

struct RecipeProvider: TimelineProvider {
    enum Mode {
        case rediscover
        case recentlySaved
    }

    let mode: Mode

    func placeholder(in _: Context) -> RecipeEntry {
        RecipeEntry(date: .now, cookbookId: nil, cards: WidgetRecipes.sample.map { RecipeCard(recipe: $0, image: nil) })
    }

    func getSnapshot(in context: Context, completion: @escaping (RecipeEntry) -> Void) {
        let recipes = Self.load()
        if context.isPreview, recipes.recentlySaved.isEmpty {
            completion(self.placeholder(in: context))
        } else {
            completion(self.entries(from: recipes, now: .now).first ?? self.placeholder(in: context))
        }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<RecipeEntry>) -> Void) {
        let entries = self.entries(from: Self.load(), now: .now)
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private static func load() -> WidgetRecipes {
        WidgetShared.read(WidgetRecipes.self, from: WidgetRecipes.file) ?? .empty
    }

    /// Rediscover shows a different recipe every three hours; the shelf is one entry.
    private func entries(from recipes: WidgetRecipes, now: Date) -> [RecipeEntry] {
        switch self.mode {
        case .recentlySaved:
            return [RecipeEntry(
                date: now,
                cookbookId: recipes.cookbookId,
                cards: Self.cards(recipes.recentlySaved.prefix(6))
            )]
        case .rediscover:
            let pool = recipes.rediscover
            guard !pool.isEmpty else { return [RecipeEntry(date: now, cookbookId: recipes.cookbookId, cards: [])] }
            return (0 ..< min(pool.count, 8)).map { step in
                let rotated = pool[step...] + pool[..<step]
                return RecipeEntry(
                    date: now.addingTimeInterval(Double(step) * 3 * 60 * 60),
                    cookbookId: recipes.cookbookId,
                    cards: Self.cards(rotated.prefix(3))
                )
            }
        }
    }

    private static func cards(_ recipes: some Sequence<WidgetRecipes.Recipe>) -> [RecipeCard] {
        recipes.map { recipe in
            let image = recipe.imageFileName
                .flatMap(WidgetShared.imageURL(fileName:))
                .flatMap { UIImage(contentsOfFile: $0.path) }
            return RecipeCard(recipe: recipe, image: image)
        }
    }
}

struct RediscoverWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.rediscover, provider: RecipeProvider(mode: .rediscover)) { entry in
            ShoppingFamilyReader { family in
                RediscoverView(entry: entry, family: family)
            }
            .widgetURL(entry.cards.first.map { WidgetLink.recipe(id: $0.id, cookbookId: entry.cookbookId) })
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Cook It Again")
        .description("A recipe you saved and haven't opened in a while.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct RecentlySavedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: WidgetShared.Kind.recentlySaved,
            provider: RecipeProvider(mode: .recentlySaved)
        ) { entry in
            ShoppingFamilyReader { family in
                RecentlySavedView(entry: entry, family: family)
            }
            .containerBackground(for: .widget) { Color.mcSurface }
        }
        .configurationDisplayName("Recently Saved")
        .description("Your newest recipes, one tap away.")
        .supportedFamilies([.systemMedium, .systemLarge])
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
        publishedAt: .distantPast,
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
    static let sample: [WidgetRecipes.Recipe] = [
        .init(id: 1, name: "Tomato orzo with burrata", totalMinutes: 30, savedAt: nil, imageFileName: nil),
        .init(id: 2, name: "Coconut chickpea curry", totalMinutes: 40, savedAt: nil, imageFileName: nil),
        .init(id: 3, name: "Blueberry pancakes", totalMinutes: 20, savedAt: nil, imageFileName: nil)
    ]
}
