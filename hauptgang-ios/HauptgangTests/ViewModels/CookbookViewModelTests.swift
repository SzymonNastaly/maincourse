@testable import Hauptgang
import Testing

@MainActor
struct CookbookViewModelTests {
    private func makePersonalCookbook(id: Int = 1) -> Cookbook {
        Cookbook(id: id, name: "My Recipes", personal: true, recipeCount: 5, members: [
            CookbookMember(id: 100, email: "me@example.com", role: "owner")
        ])
    }

    private func makeSharedCookbook(id: Int = 2) -> Cookbook {
        Cookbook(id: id, name: "Family Recipes", personal: false, recipeCount: 3, members: [
            CookbookMember(id: 100, email: "me@example.com", role: "owner"),
            CookbookMember(id: 200, email: "friend@example.com", role: "collaborator")
        ])
    }

    @Test func delayedCancelledRefreshCannotApplyToAnotherAccount() async {
        let gate = HeldCookbookResponse()
        let service = StubCookbookService()
        service.fetchHandler = { await gate.fetch() }
        let viewModel = CookbookViewModel(service: service)
        viewModel.configure(userId: 1)
        let task = Task { await viewModel.refresh() }
        await gate.waitForRequest()
        task.cancel()
        await viewModel.reset()
        viewModel.configure(userId: 2)
        await gate.release([self.makePersonalCookbook(id: 10)])
        await task.value
        #expect(viewModel.cookbooks.isEmpty)
        #expect(viewModel.activeCookbook == nil)
    }

    @Test func handleForbidden_resetsToPersonalCookbook() async {
        // Reset CookbookContext so no saved selection interferes
        await CookbookContext.shared.reset()

        let service = StubCookbookService()
        let personal = self.makePersonalCookbook()
        let shared = self.makeSharedCookbook()
        service.cookbooksToReturn = [personal, shared]

        let vm = CookbookViewModel(service: service)
        vm.configure(userId: 100)
        await vm.loadCookbooks()

        #expect(vm.activeCookbook?.id == shared.id)

        // Simulate being kicked — now only personal is returned
        service.cookbooksToReturn = [personal]
        await vm.handleForbidden()

        #expect(vm.activeCookbook?.id == personal.id)
        #expect(vm.cookbooks.count == 1)
    }
}

private final class StubCookbookService: CookbookServiceProtocol, @unchecked Sendable {
    var cookbooksToReturn: [Cookbook] = []
    var fetchHandler: (@Sendable () async throws -> [Cookbook])?

    func fetchCookbooks() async throws -> [Cookbook] {
        if let fetchHandler {
            return try await fetchHandler()
        }
        return self.cookbooksToReturn
    }

    func createCookbook(name _: String, movePersonalRecipes _: Bool) async throws -> Cookbook {
        throw APIError.invalidResponse
    }

    func deleteCookbook(id _: Int) async throws {}
    func leaveCookbook(id _: Int) async throws {}

    func createInvitation(cookbookId _: Int) async throws -> CookbookInvitationResponse {
        throw APIError.invalidResponse
    }

    func fetchInvitationPreview(token _: String) async throws -> CookbookInvitationPreview {
        throw APIError.invalidResponse
    }

    func acceptInvitation(token _: String) async throws -> CookbookInvitationAcceptResponse {
        throw APIError.invalidResponse
    }

    func rejectInvitation(token _: String) async throws {}
}

private actor HeldCookbookResponse {
    private var response: CheckedContinuation<[Cookbook], Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func fetch() async -> [Cookbook] {
        await withCheckedContinuation { continuation in
            self.response = continuation
            self.waiter?.resume()
            self.waiter = nil
        }
    }

    func waitForRequest() async {
        if self.response != nil {
            return
        }
        await withCheckedContinuation { self.waiter = $0 }
    }

    func release(_ cookbooks: [Cookbook]) {
        self.response?.resume(returning: cookbooks)
        self.response = nil
    }
}
