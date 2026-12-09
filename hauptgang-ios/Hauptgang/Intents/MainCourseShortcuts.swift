import AppIntents
import Foundation

/// Opens a recipe from Spotlight, Siri or a shortcut.
struct OpenRecipeIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Recipe"

    @Parameter(title: "Recipe") var target: RecipeEntity

    @MainActor
    func perform() throws -> some IntentResult {
        NotificationRouter.shared.open(.recipe(id: self.target.id, cookbookId: self.target.cookbookId))
        return .result()
    }
}

/// "Add oat milk to my MainCourse shopping list", without opening the app.
struct AddToShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Item to Shopping List"
    static let description = IntentDescription("Adds an item to the active cookbook's shopping list.")

    @Parameter(title: "Item", requestValueDialog: "What do you want to add?")
    var item: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$item) to the shopping list")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = self.item.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await ShoppingListService.shared.createItems([
            ShoppingListItemCreate(
                clientId: UUID().uuidString,
                name: name,
                details: nil,
                checkedAt: nil,
                sourceRecipeId: nil
            )
        ])
        return .result(dialog: "Added \(name) to your shopping list.")
    }
}

struct MainCourseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddToShoppingListIntent(),
            phrases: [
                "Add to my \(.applicationName) shopping list",
                "Add something to \(.applicationName)"
            ],
            shortTitle: "Add Item to Shopping List",
            systemImageName: "cart.badge.plus"
        )
        AppShortcut(
            intent: OpenShoppingListIntent(),
            phrases: [
                "Show my \(.applicationName) shopping list",
                "What's on my \(.applicationName) list"
            ],
            shortTitle: "Shopping List",
            systemImageName: "cart"
        )
        AppShortcut(
            intent: OpenRecipeIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Cook \(\.$target) with \(.applicationName)"
            ],
            shortTitle: "Open Recipe",
            systemImageName: "book"
        )
    }
}
