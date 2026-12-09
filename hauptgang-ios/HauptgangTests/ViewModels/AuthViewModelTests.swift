@testable import Hauptgang
import XCTest

@MainActor
final class AuthViewModelTests: XCTestCase {
    private var sut: AuthViewModel!
    private var mockAuthService: MockAuthService!

    override func setUp() {
        super.setUp()
        self.mockAuthService = MockAuthService()
        self.sut = AuthViewModel(authService: self.mockAuthService)
    }

    override func tearDown() {
        self.sut = nil
        self.mockAuthService = nil
        super.tearDown()
    }

    func testAppleSignIn_unknownIdentityPresentsConfirmationWithoutAuthenticating() async {
        let provider = MockAppleSignInProvider(results: [.success(self.appleCredential(suffix: "first"))])
        self.sut = AuthViewModel(authService: self.mockAuthService, appleSignInProvider: provider)
        self.mockAuthService.oauthLoginResults = [.failure(APIError.appleAccountCreationConfirmationRequired)]
        let authManager = AuthManager(authService: self.mockAuthService)

        let authenticated = await self.sut.signInWithApple(authManager: authManager)

        XCTAssertFalse(authenticated)
        XCTAssertTrue(self.sut.showsAppleAccountCreationConfirmation)
        XCTAssertFalse(authManager.authState.isAuthenticated)
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(self.mockAuthService.oauthCredentials.map(\.authorizationCode), ["first-code"])
        XCTAssertEqual(self.mockAuthService.creationIntents, [false])
        XCTAssertNil(self.sut.errorMessage)
    }

    func testPreparingAppleAccountCreationDismissesConfirmationBeforeFreshProviderAttempt() async throws {
        let provider = BlockingSecondAppleSignInProvider(firstCredential: self.appleCredential(suffix: "first"))
        self.sut = AuthViewModel(authService: self.mockAuthService, appleSignInProvider: provider)
        self.mockAuthService.oauthLoginResults = [
            .failure(APIError.appleAccountCreationConfirmationRequired),
            .success(User(id: 42, email: "apple@example.com"))
        ]
        let authManager = AuthManager(authService: self.mockAuthService)
        _ = await self.sut.signInWithApple(authManager: authManager)

        let consent = try XCTUnwrap(self.sut.prepareAppleAccountCreation())

        XCTAssertFalse(self.sut.showsAppleAccountCreationConfirmation)
        XCTAssertEqual(provider.callCount, 1)

        let confirmation = Task {
            await self.sut.confirmAppleAccountCreation(with: consent, authManager: authManager)
        }
        await provider.waitUntilSecondAttemptStarted()
        XCTAssertEqual(provider.callCount, 2)
        XCTAssertFalse(self.sut.showsAppleAccountCreationConfirmation)
        provider.releaseSecondAttempt(with: self.appleCredential(suffix: "second"))
        let authenticated = await confirmation.value

        XCTAssertTrue(authenticated)
        XCTAssertTrue(authManager.authState.isAuthenticated)
        XCTAssertFalse(self.sut.showsAppleAccountCreationConfirmation)
        XCTAssertEqual(provider.callCount, 2)
        XCTAssertEqual(
            self.mockAuthService.oauthCredentials.map(\.authorizationCode),
            ["first-code", "second-code"]
        )
        XCTAssertEqual(self.mockAuthService.oauthCredentials.map(\.nonce), ["first-nonce", "second-nonce"])
        XCTAssertEqual(self.mockAuthService.creationIntents, [false, true])
    }

    func testConfirmedAppleAttemptCannotBeDuplicatedOrReused() async throws {
        let provider = BlockingSecondAppleSignInProvider(firstCredential: self.appleCredential(suffix: "first"))
        self.sut = AuthViewModel(authService: self.mockAuthService, appleSignInProvider: provider)
        self.mockAuthService.oauthLoginResults = [
            .failure(APIError.appleAccountCreationConfirmationRequired),
            .success(User(id: 42, email: "apple@example.com"))
        ]
        let authManager = AuthManager(authService: self.mockAuthService)
        _ = await self.sut.signInWithApple(authManager: authManager)
        let consent = try XCTUnwrap(self.sut.prepareAppleAccountCreation())

        XCTAssertNil(self.sut.prepareAppleAccountCreation())

        let firstConfirmation = Task {
            await self.sut.confirmAppleAccountCreation(with: consent, authManager: authManager)
        }
        await provider.waitUntilSecondAttemptStarted()
        let duplicateAuthenticated = await self.sut.confirmAppleAccountCreation(
            with: consent,
            authManager: authManager
        )
        provider.releaseSecondAttempt(with: self.appleCredential(suffix: "second"))
        let firstAuthenticated = await firstConfirmation.value
        let reusedAuthenticated = await self.sut.confirmAppleAccountCreation(
            with: consent,
            authManager: authManager
        )

        XCTAssertTrue(firstAuthenticated)
        XCTAssertFalse(duplicateAuthenticated)
        XCTAssertFalse(reusedAuthenticated)
        XCTAssertEqual(provider.callCount, 2)
        XCTAssertEqual(self.mockAuthService.creationIntents, [false, true])
    }

    func testCancelInvalidatesReservedAppleAccountCreationWithoutAnotherRequest() async throws {
        let provider = MockAppleSignInProvider(results: [.success(self.appleCredential(suffix: "first"))])
        self.sut = AuthViewModel(authService: self.mockAuthService, appleSignInProvider: provider)
        self.mockAuthService.oauthLoginResults = [.failure(APIError.appleAccountCreationConfirmationRequired)]
        let authManager = AuthManager(authService: self.mockAuthService)
        _ = await self.sut.signInWithApple(authManager: authManager)
        let consent = try XCTUnwrap(self.sut.prepareAppleAccountCreation())

        self.sut.cancelAppleAccountCreation()
        let authenticated = await self.sut.confirmAppleAccountCreation(with: consent, authManager: authManager)

        XCTAssertFalse(authenticated)
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(self.mockAuthService.creationIntents, [false])
    }

    func testAppleSignIn_whileBusyDoesNotLaunchCompetingProviderAttempt() async {
        let provider = BlockingAppleSignInProvider()
        self.sut = AuthViewModel(authService: self.mockAuthService, appleSignInProvider: provider)
        let authManager = AuthManager(authService: self.mockAuthService)

        let firstAttempt = Task { await self.sut.signInWithApple(authManager: authManager) }
        await provider.waitUntilSignInStarted()

        let secondAuthenticated = await self.sut.signInWithApple(authManager: authManager)

        XCTAssertFalse(secondAuthenticated)
        XCTAssertEqual(provider.callCount, 1)
        provider.release()
        _ = await firstAttempt.value
        XCTAssertFalse(self.sut.isLoading)
    }

    private func appleCredential(suffix: String) -> OAuthCredential {
        OAuthCredential(
            provider: .apple,
            idToken: "\(suffix)-token",
            authorizationCode: "\(suffix)-code",
            nonce: "\(suffix)-nonce",
            name: "Test User"
        )
    }
}
