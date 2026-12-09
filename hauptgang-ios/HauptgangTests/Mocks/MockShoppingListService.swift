import Foundation
@testable import Hauptgang

final class MockShoppingListService: ShoppingListServiceProtocol, @unchecked Sendable {
    var fetchResult: [ShoppingListItemResponse] = []
    var createResult: [ShoppingListItemResponse] = []
    var createHandler: (([ShoppingListItemCreate], Bool) async throws -> [ShoppingListItemResponse])?
    var updateResult: ShoppingListItemResponse?

    var updateCallCount = 0
    var lastCreateClearedExisting = false

    var shouldThrow = false
    var errorToThrow: Error = APIError.networkError(URLError(.notConnectedToInternet))

    func fetchItems() async throws -> [ShoppingListItemResponse] {
        if self.shouldThrow {
            throw self.errorToThrow
        }
        return self.fetchResult
    }

    func createItems(
        _ items: [ShoppingListItemCreate],
        clearExisting: Bool
    ) async throws -> [ShoppingListItemResponse] {
        self.lastCreateClearedExisting = clearExisting
        if let createHandler {
            return try await createHandler(items, clearExisting)
        }
        if self.shouldThrow {
            throw self.errorToThrow
        }
        return self.createResult
    }

    func updateItem(
        id _: Int,
        checked _: Bool,
        checkedAt _: Date?,
        createdAt _: Date?
    ) async throws -> ShoppingListItemResponse {
        self.updateCallCount += 1
        if self.shouldThrow {
            throw self.errorToThrow
        }
        guard let result = self.updateResult else { throw MockShoppingListServiceError.notConfigured }
        return result
    }

    func deleteItem(id _: Int) async throws {
        if self.shouldThrow {
            throw self.errorToThrow
        }
    }

    func deleteAllItems() async throws {
        if self.shouldThrow {
            throw self.errorToThrow
        }
    }
}

enum MockShoppingListServiceError: Error {
    case notConfigured
}
