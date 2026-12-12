import Foundation
import os
import SwiftData

enum ShoppingListRepositoryError: Error, LocalizedError {
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            String(localized: "Repository not configured with model context")
        }
    }
}

enum ShoppingListMerge {
    case additions
    case snapshot(removing: Set<String>)
}

@MainActor
protocol ShoppingListRepositoryProtocol {
    func configure(modelContext: ModelContext)
    func getAllItems() throws -> [PersistedShoppingListItem]
    func saveItems(_ items: [ShoppingListItemResponse], as merge: ShoppingListMerge) throws
    func addLocalItems(_ items: [ShoppingListItemCreate]) throws
    func updateItem(clientId: String, checkedAt: Date?) throws
    func deleteItem(clientId: String) throws
    func updateItemFromServer(clientId: String, response: ShoppingListItemResponse) throws
    func deleteStaleItems() throws
    func getPendingCreates() throws -> [PersistedShoppingListItem]
    func getPendingUpdates() throws -> [PersistedShoppingListItem]
    func clearAll() throws
    func categoryHint(forName name: String) throws -> ShoppingCategoryHint?
}

@MainActor
final class ShoppingListRepository: ShoppingListRepositoryProtocol {
    private var modelContext: ModelContext?
    private let logger = Logger(subsystem: "app.hauptgang.ios", category: "ShoppingListRepository")

    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.logger.info("ShoppingListRepository configured with model context")
    }

    func getAllItems() throws -> [PersistedShoppingListItem] {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>()
        let items = try modelContext.fetch(descriptor)

        return items.sorted { lhs, rhs in
            switch (lhs.checkedAt, rhs.checkedAt) {
            case (nil, nil):
                lhs.createdAt < rhs.createdAt
            case (nil, _):
                true
            case (_, nil):
                false
            case let (left?, right?):
                left < right
            }
        }
    }

    func saveItems(_ items: [ShoppingListItemResponse], as merge: ShoppingListMerge) throws {
        guard let modelContext else { throw ShoppingListRepositoryError.notConfigured }

        try modelContext.transaction {
            if case let .snapshot(removing) = merge {
                let present = Set(items.map(\.clientId))
                let local = try modelContext.fetch(FetchDescriptor<PersistedShoppingListItem>())
                for item in local where !present.contains(item.clientId) {
                    if item.syncState == .synced || removing.contains(item.clientId) {
                        modelContext.delete(item)
                    }
                }
            }

            for response in items {
                guard let local = try fetchItem(clientId: response.clientId) else {
                    modelContext.insert(PersistedShoppingListItem(from: response))
                    continue
                }
                // A check made while the create request was in flight still needs to sync.
                if local.syncState == .pendingUpdate {
                    continue
                }
                let pendingCheck = local.syncState == .pendingCreate ? local.checkedAt : nil
                local.update(from: response)
                if let pendingCheck, response.checkedAt == nil {
                    local.checkedAt = pendingCheck
                    local.syncState = .pendingUpdate
                }
            }
        }
    }

    func updateItemFromServer(clientId: String, response: ShoppingListItemResponse) throws {
        guard let modelContext else { throw ShoppingListRepositoryError.notConfigured }
        guard let local = try fetchItem(clientId: clientId) else { return }
        local.update(from: response)
        try modelContext.save()
    }

    func addLocalItems(_ items: [ShoppingListItemCreate]) throws {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        for item in items {
            let local = PersistedShoppingListItem(
                clientId: item.clientId,
                name: item.name,
                details: item.details,
                checkedAt: item.checkedAt,
                sourceRecipeId: item.sourceRecipeId,
                category: item.category,
                canonicalName: item.canonicalName,
                syncState: .pendingCreate
            )
            modelContext.insert(local)
        }

        try modelContext.save()
    }

    func updateItem(clientId: String, checkedAt: Date?) throws {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        guard let item = try fetchItem(clientId: clientId) else { return }

        item.checkedAt = checkedAt
        if checkedAt == nil {
            item.createdAt = Date()
        }
        item.updatedAt = Date()
        if item.syncState != .pendingCreate {
            item.syncState = .pendingUpdate
        }

        try modelContext.save()
    }

    func deleteItem(clientId: String) throws {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        guard let item = try fetchItem(clientId: clientId) else { return }
        modelContext.delete(item)
        try modelContext.save()
    }

    func deleteStaleItems() throws {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>()
        let items = try modelContext.fetch(descriptor)

        for item in items where item.syncState == .synced && item.isStale {
            modelContext.delete(item)
        }

        try modelContext.save()
    }

    func getPendingCreates() throws -> [PersistedShoppingListItem] {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>(
            predicate: #Predicate { $0.syncStateRaw == "pending_create" }
        )
        return try modelContext.fetch(descriptor)
    }

    func getPendingUpdates() throws -> [PersistedShoppingListItem] {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>(
            predicate: #Predicate { $0.syncStateRaw == "pending_update" }
        )
        return try modelContext.fetch(descriptor)
    }

    func clearAll() throws {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>()
        let items = try modelContext.fetch(descriptor)
        for item in items {
            modelContext.delete(item)
        }
        try modelContext.save()
    }

    /// Guesses a manual item's aisle from the ingredients of cached recipes, so it
    /// lands in the right section offline, before the server has seen it.
    func categoryHint(forName name: String) throws -> ShoppingCategoryHint? {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedRecipe>(
            predicate: #Predicate { $0.structuredIngredientsJson != nil }
        )
        let ingredients = try modelContext.fetch(descriptor).flatMap(\.structuredIngredients)
        return ShoppingCategoryHint.lookup(name: name, in: ingredients)
    }

    private func fetchItem(clientId: String) throws -> PersistedShoppingListItem? {
        guard let modelContext else {
            throw ShoppingListRepositoryError.notConfigured
        }

        let descriptor = FetchDescriptor<PersistedShoppingListItem>(
            predicate: #Predicate { $0.clientId == clientId }
        )

        return try modelContext.fetch(descriptor).first
    }
}
