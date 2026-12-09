@testable import Hauptgang
import SwiftData
import XCTest

@MainActor
final class HauptgangMigrationPlanTests: XCTestCase {
    /// V9 is the shipped schema, so this is the upgrade most users take.
    func testV9ToV10KeepsRecipeDetailsAndCachesInstructionTimers() throws {
        try self.withTempStoreURL { url in
            let v9Schema = Schema(versionedSchema: HauptgangSchemaV9.self)
            let v9Config = ModelConfiguration("MigrationTest", schema: v9Schema, url: url, cloudKitDatabase: .none)
            do {
                let v9Context = try ModelContext(ModelContainer(for: v9Schema, configurations: [v9Config]))
                let recipe = HauptgangSchemaV9.PersistedRecipe()
                recipe.id = 9
                recipe.name = "Cached orzo"
                recipe.instructionsJson = "[\"Simmer for 10 minutes.\"]"
                recipe.detailLastFetchedAt = Date(timeIntervalSince1970: 1_700_000_000)
                v9Context.insert(recipe)
                try v9Context.save()
            }

            let container = try self.openV10Container(at: url)
            let context = ModelContext(container)
            let recipe = try XCTUnwrap(context.fetch(FetchDescriptor<PersistedRecipe>()).first)
            XCTAssertEqual(recipe.instructions, ["Simmer for 10 minutes."])
            XCTAssertTrue(recipe.hasDetailsCached)
            XCTAssertNil(recipe.instructionTimersJson)
            XCTAssertEqual(recipe.toRecipeDetail().timers(forStep: 0), [])

            let simmer = InstructionTimer(text: "10 minutes", minSeconds: 600, maxSeconds: 600, label: "Simmer")
            recipe.instructionTimers = [[simmer]]
            try context.save()
            let cached = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<PersistedRecipe>()).first)
            XCTAssertEqual(cached.toRecipeDetail().timers(forStep: 0), [simmer])
        }
    }

    func testV6ToV10RetainsRecipeDetailsAndPendingShoppingEdit() throws {
        try self.withTempStoreURL { storeURL in
            try self.seedV6Store(at: storeURL)

            let container = try self.openV10Container(at: storeURL)
            let context = ModelContext(container)

            let recipe = try XCTUnwrap(context.fetch(FetchDescriptor<PersistedRecipe>()).first)
            XCTAssertEqual(recipe.name, "Cached orzo")
            XCTAssertEqual(recipe.servings, 2)
            XCTAssertEqual(recipe.notes, "Keep these cached details")
            XCTAssertEqual(recipe.ingredientsJson, "[\"160 g orzo\"]")
            XCTAssertEqual(recipe.instructionsJson, "[\"Simmer\"]")
            XCTAssertEqual(recipe.structuredIngredientsJson, "[{\"name\":\"orzo\"}]")
            XCTAssertNotNil(recipe.detailLastFetchedAt)
            XCTAssertNil(recipe.starterRecipeKey)
            XCTAssertNil(recipe.importErrorCode)

            let shoppingItem = try XCTUnwrap(
                context.fetch(FetchDescriptor<PersistedShoppingListItem>()).first
            )
            XCTAssertEqual(shoppingItem.name, "Olive oil")
            XCTAssertEqual(shoppingItem.details, "2 tbsp")
            XCTAssertEqual(shoppingItem.syncState, .pendingUpdate)
            XCTAssertNil(shoppingItem.category)
        }
    }

    private func withTempStoreURL(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hauptgang-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("migration.store"))
    }

    private func openV10Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: HauptgangSchemaV10.self)
        let config = ModelConfiguration("MigrationTest", schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(
            for: schema,
            migrationPlan: HauptgangMigrationPlan.self,
            configurations: [config]
        )
    }

    private func seedV6Store(at storeURL: URL) throws {
        let schema = Schema(versionedSchema: HauptgangSchemaV6.self)
        let configuration = ModelConfiguration(
            "MigrationTest",
            schema: schema,
            url: storeURL,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)

        let recipe = HauptgangSchemaV6.PersistedRecipe()
        recipe.id = 7
        recipe.cookbookId = 3
        recipe.name = "Cached orzo"
        recipe.servings = 2
        recipe.notes = "Keep these cached details"
        recipe.ingredientsJson = "[\"160 g orzo\"]"
        recipe.instructionsJson = "[\"Simmer\"]"
        recipe.structuredIngredientsJson = "[{\"name\":\"orzo\"}]"
        recipe.detailLastFetchedAt = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(recipe)

        let shoppingItem = HauptgangSchemaV6.PersistedShoppingListItem()
        shoppingItem.scopedClientId = "3|olive-oil"
        shoppingItem.clientId = "olive-oil"
        shoppingItem.cookbookId = 3
        shoppingItem.name = "Olive oil"
        shoppingItem.details = "2 tbsp"
        shoppingItem.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        shoppingItem.updatedAt = Date(timeIntervalSince1970: 1_700_000_100)
        shoppingItem.syncStateRaw = ShoppingListSyncState.pendingUpdate.rawValue
        context.insert(shoppingItem)

        try context.save()
    }
}
