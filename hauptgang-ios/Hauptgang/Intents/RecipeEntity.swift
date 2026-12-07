import AppIntents
import CoreSpotlight
import Foundation
import os
import SwiftData

/// A saved recipe as Spotlight, Siri and Shortcuts see it.
struct RecipeEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recipe"
    static let defaultQuery = RecipeEntityQuery()

    let id: Int
    let cookbookId: Int
    let name: String
    let totalMinutes: Int?
    let ingredients: [String]

    init(_ recipe: PersistedRecipe) {
        self.id = recipe.id
        self.cookbookId = recipe.cookbookId
        self.name = recipe.name
        let minutes = (recipe.prepTime ?? 0) + (recipe.cookTime ?? 0)
        self.totalMinutes = minutes > 0 ? minutes : nil
        self.ingredients = recipe.structuredIngredients.compactMap(\.name)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(self.name)",
            subtitle: self.totalMinutes.map { "\($0) min" } ?? "",
            image: .init(systemName: "fork.knife")
        )
    }

    /// Ingredients go into the searchable text, so "chickpeas" finds the curry.
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet()
        attributes.displayName = self.name
        attributes.contentDescription = self.ingredients.prefix(12).joined(separator: ", ")
        attributes.keywords = self.ingredients
        if let url = WidgetShared.imageURL(fileName: "recipe-\(self.id).jpg"),
           FileManager.default.fileExists(atPath: url.path) {
            attributes.thumbnailURL = url
        }
        return attributes
    }
}

struct RecipeEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [Int]) throws -> [RecipeEntity] {
        try Self.fetch(FetchDescriptor<PersistedRecipe>(predicate: #Predicate { identifiers.contains($0.id) }))
    }

    @MainActor
    func entities(matching string: String) throws -> [RecipeEntity] {
        try Self.fetch(FetchDescriptor<PersistedRecipe>(
            predicate: #Predicate { $0.name.localizedStandardContains(string) }
        ))
    }

    @MainActor
    func suggestedEntities() throws -> [RecipeEntity] {
        var descriptor = FetchDescriptor<PersistedRecipe>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 20
        return try Self.fetch(descriptor)
    }

    @MainActor
    private static func fetch(_ descriptor: FetchDescriptor<PersistedRecipe>) throws -> [RecipeEntity] {
        try HauptgangApp.sharedModelContainer.mainContext.fetch(descriptor).map(RecipeEntity.init)
    }
}

/// Keeps the Spotlight index in step with the cached recipes of the active cookbook.
@MainActor
enum RecipeSpotlight {
    private static var task: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.hauptgang.ios", category: "RecipeSpotlight")

    static func index(_ recipes: [PersistedRecipe]) {
        let entities = recipes
            .filter { $0.importStatus == nil || $0.importStatus == "completed" }
            .map(RecipeEntity.init)
        self.task?.cancel()
        self.task = Task {
            do {
                try await CSSearchableIndex.default().deleteAppEntities(ofType: RecipeEntity.self)
                guard !Task.isCancelled else { return }
                try await CSSearchableIndex.default().indexAppEntities(entities)
                self.logger.info("Indexed \(entities.count) recipes in Spotlight")
                MainCourseShortcuts.updateAppShortcutParameters()
            } catch {
                self.logger.error("Spotlight indexing failed: \(error.localizedDescription)")
            }
        }
    }
}
