@testable import Hauptgang
import SwiftData
import XCTest

@MainActor
final class RecipeRepositoryTests: XCTestCase {
    private var sut: RecipeRepository!
    private var modelContext: ModelContext!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: PersistedRecipe.self, configurations: config)
        self.modelContext = ModelContext(container)
        self.sut = RecipeRepository()
        self.sut.configure(modelContext: self.modelContext)
    }

    override func tearDown() {
        self.sut = nil
        self.modelContext = nil
        super.tearDown()
    }

    func testSaveRecipes_emptyResponse_preservesExistingRecipes() throws {
        let existing = [
            self.makeItem(id: 1, name: "Recipe 1"),
            self.makeItem(id: 2, name: "Recipe 2")
        ]
        _ = try self.sut.saveRecipes(existing, cookbookId: 0)

        let deletedIds = try self.sut.saveRecipes([], cookbookId: 0)

        let cached = try self.sut.getAllRecipes(cookbookId: 0)
        XCTAssertEqual(cached.count, 2, "Empty API response should not delete cached recipes")
        XCTAssertTrue(deletedIds.isEmpty, "Empty API response should report no deletions")
    }

    func testSaveRecipes_removesStaleRecipes() throws {
        let initial = [
            self.makeItem(id: 1, name: "Keep"),
            self.makeItem(id: 2, name: "Stale")
        ]
        _ = try self.sut.saveRecipes(initial, cookbookId: 0)

        let deletedIds = try self.sut.saveRecipes([self.makeItem(id: 1, name: "Keep")], cookbookId: 0)

        let cached = try self.sut.getAllRecipes(cookbookId: 0)
        XCTAssertEqual(cached.count, 1)
        XCTAssertEqual(cached.first?.id, 1)
        XCTAssertEqual(deletedIds, [2])
    }

    func testSaveRecipes_staleRemoval_isScopedToCookbook() throws {
        _ = try self.sut.saveRecipes([self.makeItem(id: 1, name: "Cookbook 1 Recipe")], cookbookId: 1)
        _ = try self.sut.saveRecipes([self.makeItem(id: 2, name: "Cookbook 2 Recipe")], cookbookId: 2)

        _ = try self.sut.saveRecipes([self.makeItem(id: 3, name: "New Cookbook 1 Recipe")], cookbookId: 1)

        let cookbook2 = try self.sut.getAllRecipes(cookbookId: 2)
        XCTAssertEqual(cookbook2.count, 1, "Pruning cookbook 1 should not affect cookbook 2")
        XCTAssertEqual(cookbook2.first?.id, 2)
    }

    private func makeItem(id: Int, name: String) -> RecipeListItem {
        RecipeListItem(id: id, name: name, prepTime: 15, cookTime: 30, favorite: false, updatedAt: Date())
    }
}
