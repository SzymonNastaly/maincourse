import Foundation
@testable import Hauptgang
import SwiftData

@MainActor
final class MockShoppingListRepository: ShoppingListRepositoryProtocol {
    var items: [PersistedShoppingListItem] = []
    var replaceAllCalled = false
    var shouldThrowOnSave = false

    func configure(modelContext _: ModelContext) {}

    func getAllItems() throws -> [PersistedShoppingListItem] {
        self.items
    }

    func saveItems(_ serverItems: [ShoppingListItemResponse], pruneOrphans: Bool) throws {
        if self.shouldThrowOnSave {
            throw MockShoppingListRepoError.testError
        }

        if pruneOrphans {
            let serverClientIds = Set(serverItems.map(\.clientId))
            self.items.removeAll { $0.syncState == .synced && !serverClientIds.contains($0.clientId) }
        }

        for response in serverItems {
            if let local = self.items.first(where: { $0.clientId == response.clientId }) {
                local.serverId = response.id
                local.name = response.name
                local.details = response.details
                local.createdAt = response.createdAt
                local.updatedAt = response.updatedAt
                if local.syncState != .pendingUpdate {
                    local.checkedAt = response.checkedAt
                }
                local.applyCategory(from: response)
                local.syncState = .synced
            } else {
                let newItem = PersistedShoppingListItem(
                    clientId: response.clientId,
                    name: response.name,
                    details: response.details,
                    checkedAt: response.checkedAt,
                    sourceRecipeId: response.sourceRecipeId,
                    category: response.category,
                    canonicalName: response.canonicalName,
                    createdAt: response.createdAt,
                    updatedAt: response.updatedAt,
                    serverId: response.id,
                    syncState: .synced
                )
                self.items.append(newItem)
            }
        }
    }

    func addLocalItems(_ items: [ShoppingListItemCreate]) throws {
        if self.shouldThrowOnSave {
            throw MockShoppingListRepoError.testError
        }
        for item in items {
            self.items.append(PersistedShoppingListItem(
                clientId: item.clientId,
                name: item.name,
                details: item.details,
                checkedAt: item.checkedAt,
                sourceRecipeId: item.sourceRecipeId,
                category: item.category,
                canonicalName: item.canonicalName,
                syncState: .pendingCreate
            ))
        }
    }

    func updateItem(clientId _: String, checkedAt _: Date?) throws {}

    func deleteItem(clientId: String) throws {
        self.items.removeAll { $0.clientId == clientId }
    }

    func updateItemFromServer(clientId: String, response: ShoppingListItemResponse) throws {
        if self.shouldThrowOnSave {
            throw MockShoppingListRepoError.testError
        }
        guard let local = self.items.first(where: { $0.clientId == clientId }) else { return }
        local.serverId = response.id
        local.name = response.name
        local.details = response.details
        local.checkedAt = response.checkedAt
        local.createdAt = response.createdAt
        local.updatedAt = response.updatedAt
        local.syncState = .synced
    }

    func deleteStaleItems() throws {}

    func getPendingCreates() throws -> [PersistedShoppingListItem] {
        self.items.filter { $0.syncState == .pendingCreate }
    }

    func getPendingUpdates() throws -> [PersistedShoppingListItem] {
        self.items.filter { $0.syncState == .pendingUpdate }
    }

    func replaceAll(with serverItems: [ShoppingListItemResponse]) throws {
        self.replaceAllCalled = true
        if self.shouldThrowOnSave {
            throw MockShoppingListRepoError.testError
        }
        self.items = serverItems.map { PersistedShoppingListItem(from: $0) }
    }

    func clearAll() throws {
        self.items = []
    }

    func categoryHint(forName _: String) throws -> ShoppingCategoryHint? {
        nil
    }
}

enum MockShoppingListRepoError: Error {
    case testError
}
