import Foundation
@testable import Hauptgang

final class MockAuthService: AuthServiceProtocol, @unchecked Sendable {
    var loginResult: Result<User, Error> = .success(User(id: 1, email: "test@example.com"))
    var oauthLoginResults: [Result<User, Error>] = []
    private(set) var oauthCredentials: [OAuthCredential] = []
    private(set) var creationIntents: [Bool] = []

    func login(email _: String, password _: String) async throws -> User {
        try self.loginResult.get()
    }

    func signup(
        name _: String,
        email _: String,
        password _: String,
        passwordConfirmation _: String
    ) async throws -> User {
        try self.loginResult.get()
    }

    func login(with credential: OAuthCredential, allowAccountCreation: Bool) async throws -> User {
        self.oauthCredentials.append(credential)
        self.creationIntents.append(allowAccountCreation)
        if !self.oauthLoginResults.isEmpty {
            return try self.oauthLoginResults.removeFirst().get()
        }
        return try self.loginResult.get()
    }

    func updateName(_ name: String) async throws -> User {
        var user = try self.loginResult.get()
        user.name = name
        return user
    }

    func updateLifecycleNotifications(_: Bool) async throws -> User {
        throw APIError.invalidResponse
    }

    func logout() async {}
    func deleteAccount() async throws {}
    func getCurrentUser() async -> User? {
        nil
    }

    func isAuthenticated() async -> Bool {
        false
    }
}
