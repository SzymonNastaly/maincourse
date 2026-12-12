import Foundation
@testable import Hauptgang
import Testing

@MainActor
struct ShoppingListViewModelTests {
    private func makeResponse(
        id: Int = 1,
        clientId: String = UUID().uuidString,
        name: String = "Milk",
        details: String? = nil,
        checkedAt: Date? = nil,
        sourceRecipeId: Int? = nil,
        createdAt: Date = Date()
    ) -> ShoppingListItemResponse {
        ShoppingListItemResponse(
            id: id,
            clientId: clientId,
            name: name,
            details: details,
            checkedAt: checkedAt,
            sourceRecipeId: sourceRecipeId,
            createdAt: createdAt,
            updatedAt: Date()
        )
    }

    private func makePersisted(
        clientId: String = UUID().uuidString,
        name: String = "Eggs",
        checkedAt: Date? = nil,
        serverId: Int? = 1,
        syncState: ShoppingListSyncState = .synced,
        createdAt: Date = Date()
    ) -> PersistedShoppingListItem {
        PersistedShoppingListItem(
            clientId: clientId,
            name: name,
            checkedAt: checkedAt,
            createdAt: createdAt,
            serverId: serverId,
            syncState: syncState
        )
    }

    @Test func syncPendingUpdates_updatesFromServer() async {
        let repo = MockShoppingListRepository()
        let service = MockShoppingListService()

        let pending = self.makePersisted(clientId: "upd-1", name: "Eggs", serverId: 42, syncState: .pendingUpdate)
        pending.checkedAt = Date()
        repo.items = [pending]

        let updatedResponse = self.makeResponse(id: 42, clientId: "upd-1", name: "Eggs", checkedAt: Date())
        service.updateResult = updatedResponse
        service.fetchResult = [updatedResponse]

        let vm = ShoppingListViewModel(repository: repo, service: service)
        await vm.refresh()

        #expect(service.updateCallCount == 1)
        let item = repo.items.first { $0.clientId == "upd-1" }
        #expect(item?.syncState == .synced)
        #expect(item?.serverId == 42)
    }

    @Test func syncPendingUpdates_deletesLocalOnNotFound() async {
        let repo = MockShoppingListRepository()
        let service = MockShoppingListService()

        let pending = self.makePersisted(
            clientId: "gone-1",
            name: "Stale item",
            serverId: 99,
            syncState: .pendingUpdate
        )
        pending.checkedAt = Date()
        repo.items = [pending]

        service.shouldThrow = true
        service.errorToThrow = APIError.notFound
        service.fetchResult = []

        let vm = ShoppingListViewModel(repository: repo, service: service)
        await vm.refresh()

        #expect(repo.items.first { $0.clientId == "gone-1" } == nil)
    }

    @Test func recipeAdditionNeedsReviewOnlyForItemsOlderThan36Hours() async {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let repo = MockShoppingListRepository()
        let service = MockShoppingListService()
        let vm = ShoppingListViewModel(repository: repo, service: service)

        service.fetchResult = [
            self.makeResponse(clientId: "boundary", createdAt: now.addingTimeInterval(-36 * 60 * 60))
        ]
        await vm.refresh()
        #expect(!vm.needsReviewBeforeAddingRecipeIngredients(now: now))

        service.fetchResult = [
            self.makeResponse(clientId: "bought", checkedAt: now, createdAt: now.addingTimeInterval(-3 * 24 * 60 * 60))
        ]
        await vm.refresh()
        #expect(!vm.needsReviewBeforeAddingRecipeIngredients(now: now))

        service.fetchResult = [
            self.makeResponse(clientId: "old", createdAt: now.addingTimeInterval(-(36 * 60 * 60) - 1))
        ]
        await vm.refresh()
        #expect(vm.needsReviewBeforeAddingRecipeIngredients(now: now))
    }

    @Test func reviewedRemovalAndAdditionUseOneRequestAndCanBeRetried() async {
        let repo = MockShoppingListRepository()
        let old = (1 ... 5).map { "old-\($0)" }
        repo.items = old.map { self.makePersisted(clientId: $0) }
        let service = MockShoppingListService()
        let vm = ShoppingListViewModel(repository: repo, service: service)
        let flour = ShoppingListDraftItem(name: "Flour")
        let added = self.makeResponse(id: 9, clientId: flour.id.uuidString, name: "Flour")
        let milk = self.makeResponse(id: 10, clientId: "late", name: "Milk")
        var requests = 0
        service.createHandler = { items, removals in
            requests += 1
            #expect(removals == old)
            #expect(items.map(\.clientId) == [flour.id.uuidString])
            if requests == 1 {
                throw APIError.networkError(URLError(.timedOut))
            }
            return [added, milk]
        }

        #expect(await !vm.addIngredientsFromRecipe([flour], sourceRecipeId: 42, removing: old))
        #expect(repo.items.map(\.clientId) == old)
        #expect(await vm.addIngredientsFromRecipe([flour], sourceRecipeId: 42, removing: old))
        #expect(requests == 2)
        #expect(vm.items.map(\.name).sorted() == ["Flour", "Milk"])
    }

    @Test func additionReportsLocalFailureButNeverRetriesAnAcknowledgedReview() async {
        let repo = MockShoppingListRepository()
        repo.items = [self.makePersisted(clientId: "old", name: "Old milk")]
        repo.shouldThrowOnSave = true
        let vm = ShoppingListViewModel(repository: repo, service: MockShoppingListService())
        let draft = [ShoppingListDraftItem(name: "Flour")]

        #expect(await !vm.addIngredientsFromRecipe(draft, sourceRecipeId: 42))
        #expect(await vm.addIngredientsFromRecipe(draft, sourceRecipeId: 42, removing: ["old"]))
        #expect(repo.items.map(\.name) == ["Old milk"])
    }

    @Test func replacementWaitsForAnInFlightPendingCreateSync() async {
        let repo = MockShoppingListRepository()
        repo.items = [
            self.makePersisted(clientId: "pending", name: "Old milk", serverId: nil, syncState: .pendingCreate)
        ]
        let service = MockShoppingListService()
        let gate = ShoppingListCreateCallGate()
        let synced = self.makeResponse(id: 1, clientId: "pending", name: "Old milk")
        let replacement = self.makeResponse(id: 2, clientId: "new", name: "Flour")
        service.createHandler = { _, removals in
            await gate.handle(removals: removals, response: removals.isEmpty ? [synced] : [replacement])
        }
        let vm = ShoppingListViewModel(repository: repo, service: service)

        let refresh = Task { await vm.refresh() }
        await gate.waitForFirstCall()
        #expect(!vm.hasCompletedShoppingListRefresh)
        let replace = Task {
            await vm.addIngredientsFromRecipe(
                [ShoppingListDraftItem(name: "Flour")],
                sourceRecipeId: 42, removing: ["pending"]
            )
        }
        await Task.yield()

        #expect(await gate.recordedRemovals() == [[]])
        await gate.releaseFirstCall()
        await refresh.value
        #expect(vm.hasCompletedShoppingListRefresh)
        #expect(await replace.value)
        #expect(await gate.recordedRemovals() == [[], ["pending"]])
    }
}

private actor ShoppingListCreateCallGate {
    private var calls: [[String]] = []
    private var firstCallContinuation: CheckedContinuation<Void, Never>?
    private var firstCallWaiters: [CheckedContinuation<Void, Never>] = []

    func handle(
        removals: [String],
        response: [ShoppingListItemResponse]
    ) async -> [ShoppingListItemResponse] {
        self.calls.append(removals)
        self.firstCallWaiters.forEach { $0.resume() }
        self.firstCallWaiters = []

        if self.calls.count == 1 {
            await withCheckedContinuation { continuation in
                self.firstCallContinuation = continuation
            }
        }
        return response
    }

    func waitForFirstCall() async {
        guard self.calls.isEmpty else { return }
        await withCheckedContinuation { continuation in
            self.firstCallWaiters.append(continuation)
        }
    }

    func releaseFirstCall() {
        self.firstCallContinuation?.resume()
        self.firstCallContinuation = nil
    }

    func recordedRemovals() -> [[String]] {
        self.calls
    }
}
