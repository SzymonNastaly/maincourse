@testable import Hauptgang
import XCTest

final class APIClientTests: XCTestCase {
    private var sut: APIClient!
    private var mockTokenProvider: MockTokenProvider!
    private var urlSession: URLSession!

    override func setUp() async throws {
        try await super.setUp()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        self.urlSession = URLSession(configuration: config)

        self.mockTokenProvider = MockTokenProvider()
        self.sut = APIClient(session: self.urlSession, tokenProvider: self.mockTokenProvider)
    }

    override func tearDown() async throws {
        MockURLProtocol.reset()
        self.sut = nil
        self.mockTokenProvider = nil
        self.urlSession = nil
        try await super.tearDown()
    }

    func testRecipeSaveUsesExplicitCookbookAndPersistentRequestId() async throws {
        let requestId = UUID()
        await self.mockTokenProvider.setToken("test-token")
        MockURLProtocol.requestHandler = { request in
            XCTAssertTrue(request.url!.path.hasSuffix("/cookbooks/42/recipe_saves"))
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let data = try XCTUnwrap(request.httpBody ?? request.httpBodyStream?.readAllData())
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["request_id"] as? String, requestId.uuidString)
            XCTAssertEqual(json["source"] as? [String: String], ["type": "sample", "key": "tomato-orzo-v1"])
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(#"{"recipe_id":123,"cookbook_id":42}"#.utf8)
            )
        }
        let result = try await RecipeSaveService(api: self.sut).save(
            source: RecipeSaveSource(type: "sample", key: "tomato-orzo-v1"),
            toCookbookId: 42, requestId: requestId
        )
        XCTAssertEqual(result, RecipeSaveResult(recipeId: 123, cookbookId: 42))
    }

    func testGoneAndConflictingSaveResponsesAreTerminal() async throws {
        for status in [409, 410] {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                    Data(#"{"error_code":"recipe_save_conflict"}"#.utf8)
                )
            }
            do {
                _ = try await RecipeSaveService(api: self.sut).save(
                    source: RecipeSaveSource(type: "sample", key: "tomato-orzo-v1"),
                    toCookbookId: 42, requestId: UUID()
                )
                XCTFail("Expected a terminal save error")
            } catch APIError.requestConflict where status == 409 {
                // A new explicit intent is required.
            } catch APIError.resourceGone where status == 410 {
                // The deleted copy must never be silently resurrected.
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    // MARK: - Auth Headers & OAuth Payload

    func testRequest_authHeaderHandling() async throws {
        let cases: [(token: String?, authenticated: Bool, expectedHeader: String?)] = [
            ("test-token-123", true, "Bearer test-token-123"),
            (nil, true, nil),
            ("should-not-be-used", false, nil)
        ]

        for testCase in cases {
            await self.mockTokenProvider.setToken(testCase.token)
            MockURLProtocol.requestHandler = { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), testCase.expectedHeader)
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{}".utf8)
                )
            }
            let _: EmptyDecodable = try await self.sut.request(
                endpoint: "test",
                method: .get,
                body: nil,
                authenticated: testCase.authenticated
            )
        }
    }

    func testOAuthRequest_encodesAllowAccountCreationForAppleOnly() async throws {
        let cases: [(OAuthProvider, Bool, Bool?)] = [
            (.apple, false, false),
            (.apple, true, true),
            (.google, false, nil)
        ]

        for (provider, allowAccountCreation, expected) in cases {
            MockURLProtocol.requestHandler = { request in
                let data = try XCTUnwrap(request.httpBody ?? request.httpBodyStream?.readAllData())
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(json["allow_account_creation"] as? Bool, expected)
                XCTAssertEqual(json.keys.contains("allow_account_creation"), expected != nil)
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{}".utf8)
                )
            }

            let credential = OAuthCredential(
                provider: provider,
                idToken: "identity-token",
                authorizationCode: provider == .apple ? "authorization-code" : nil,
                nonce: "nonce",
                name: nil
            )
            let body = OAuthLoginRequest(
                credential: credential,
                allowAccountCreation: allowAccountCreation,
                deviceName: "Test iPhone"
            )
            let _: EmptyDecodable = try await self.sut.request(
                endpoint: "oauth_session",
                method: .post,
                body: body,
                authenticated: false
            )
        }
    }

    // MARK: - Error Mapping Tests

    func testLocalizationPreservesRecoveryAndTerminalErrorCategories() async throws {
        for (status, code) in [(413, "content_too_large"), (422, "meal_plan_finalized"), (
            403,
            "import_limit_reached"
        )] {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                    Data("{\"error_code\":\"\(code)\",\"error_params\":{\"count\":23}}".utf8)
                )
            }
            do {
                try await self.sut.requestVoid(endpoint: "test")
                XCTFail("Expected an error")
            } catch APIError.payloadTooLarge where status == 413 {
                // The share extension must still retry oversized content as URL-only.
            } catch APIError.unprocessableEntity where status == 422 {
                // Offline meal-plan sync must still drop terminally rejected operations.
            } catch let APIError.importLimitReached(problem) where status == 403 {
                XCTAssertTrue(problem.message().contains("23"))
            } catch {
                XCTFail("Unexpected recovery category: \(error)")
            }
        }
    }

    func testAllRequestPathsUseCodedErrorsRatherThanServerProse() async throws {
        MockURLProtocol.requestHandler = { request in
            (
                HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!,
                Data(#"{"error_code":"image_required","error":"DO NOT DISPLAY"}"#.utf8)
            )
        }
        for path in 0 ... 2 {
            do {
                switch path {
                case 0:
                    let _: EmptyDecodable = try await self.sut.request(endpoint: "test")
                case 1:
                    try await self.sut.requestVoid(endpoint: "test")
                default:
                    let _: EmptyDecodable = try await self.sut.uploadMultipart(
                        endpoint: "test", file: MultipartFile(
                            data: Data([0]), fileName: "photo.png", mimeType: "image/png", paramName: "image"
                        )
                    )
                }
                XCTFail("Expected an error")
            } catch let error as APIError {
                XCTAssertEqual(error.errorDescription, "Choose a recipe photo first.")
            }
        }
    }

    func testMalformedUnknownAndUncodedErrorsNeverDisplayServerText() async throws {
        for body in [
            #"{"error":"DO NOT DISPLAY"}"#,
            #"{"error_code":"future_code"}"#,
            #"{"error_code":"text_too_long","error_params":{"count":"bad"}}"#,
            "<html>bad gateway</html>"
        ] {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!,
                    Data(body.utf8)
                )
            }
            do {
                try await self.sut.requestVoid(endpoint: "test")
                XCTFail("Expected an error")
            } catch let error as APIError {
                XCTAssertEqual(
                    error.errorDescription,
                    "Could not complete this request. Check your information and try again."
                )
            }
        }
    }

    func testLegacyLoginUsesEndpointAndUnknownAuthCodeDoesNotGuessFromProse() async throws {
        for (endpoint, body, expected) in [
            ("session", "{}", "Invalid email or password"),
            (
                "test",
                #"{"error":"Invalid email or password","error_code":"future_code"}"#,
                "Your session has expired. Please sign in again."
            )
        ] {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!,
                    Data(body.utf8)
                )
            }
            do {
                try await self.sut.requestVoid(endpoint: endpoint)
                XCTFail("Expected an error")
            } catch let error as APIError {
                XCTAssertEqual(error.errorDescription, expected)
            }
        }
    }

    func testRequest_mapsHTTPStatusesAndOAuthErrorCodes() async throws {
        typealias Case = (endpoint: String, status: Int, body: String, matches: (APIError) -> Bool)
        let cases: [Case] = [
            ("test", 401, #"{"error":"Dowolna treść","error_code":"invalid_credentials"}"#, {
                if case .invalidCredentials = $0 {
                    return true
                }
                return false
            }),
            ("test", 401, #"{"error":"Token expired"}"#, {
                if case .unauthorized = $0 {
                    return true
                }
                return false
            }),
            ("oauth_session", 401, #"{"error_code":"oauth_failed"}"#, {
                if case .oauthAuthenticationFailed = $0 {
                    return true
                }
                return false
            }),
            ("oauth_session", 409, #"{"error_code":"account_link_required"}"#, {
                if case .accountLinkRequired = $0 {
                    return true
                }
                return false
            }),
            ("oauth_session", 409, #"{"error_code":"apple_account_creation_confirmation_required"}"#, {
                if case .appleAccountCreationConfirmationRequired = $0 {
                    return true
                }
                return false
            }),
            ("oauth_session", 503, #"{"error_code":"oauth_unavailable"}"#, {
                if case .oauthUnavailable = $0 {
                    return true
                }
                return false
            }),
            ("test", 422, #"{"error":"Recipe URL is invalid"}"#, {
                if case let .unprocessableEntity(problem) = $0 {
                    return problem.message() == "Could not complete this request. Check your information and try again."
                }
                return false
            }),
            ("test", 404, "", {
                if case .notFound = $0 {
                    return true
                }
                return false
            }),
            ("test", 503, "", {
                if case .serverError(503) = $0 {
                    return true
                }
                return false
            })
        ]

        for testCase in cases {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: testCase.status,
                        httpVersion: nil,
                        headerFields: nil
                    )!,
                    Data(testCase.body.utf8)
                )
            }
            do {
                let _: EmptyDecodable = try await self.sut.request(
                    endpoint: testCase.endpoint,
                    method: testCase.endpoint == "oauth_session" ? .post : .get,
                    body: nil,
                    authenticated: false
                )
                XCTFail("Expected error for status \(testCase.status) (\(testCase.body))")
            } catch let error as APIError {
                XCTAssertTrue(testCase.matches(error), "Unexpected error \(error) for status \(testCase.status)")
            }
        }
    }

    // MARK: - Date Decoding & Query Items

    func testRequest_decodesISO8601DatesWithAndWithoutFractionalSeconds() async throws {
        for timestamp in ["2024-01-15T10:30:00.123Z", "2024-01-15T10:30:00Z"] {
            MockURLProtocol.requestHandler = { request in
                (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{\"created_at\":\"\(timestamp)\"}".utf8)
                )
            }
            let result: DateTestModel = try await self.sut.request(
                endpoint: "test",
                method: .get,
                body: nil,
                authenticated: false
            )
            XCTAssertNotNil(result.createdAt)
        }
    }

    func testRequest_withQueryItems_buildsURLWithQueryParameters() async throws {
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/cookbooks/12/meal_plans")

            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            let items = components?.queryItems ?? []
            XCTAssertTrue(items.contains(URLQueryItem(name: "from", value: "2026-03-18")))
            XCTAssertTrue(items.contains(URLQueryItem(name: "to", value: "2026-03-19")))

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data("{}".utf8))
        }

        let _: EmptyDecodable = try await sut.request(
            endpoint: "cookbooks/12/meal_plans",
            method: .get,
            body: nil,
            queryItems: [
                URLQueryItem(name: "from", value: "2026-03-18"),
                URLQueryItem(name: "to", value: "2026-03-19")
            ],
            authenticated: false
        )
    }
}

// MARK: - Test Helpers

private struct EmptyDecodable: Decodable {}

private struct DateTestModel: Decodable {
    let createdAt: Date
}

// MARK: - MockURLProtocol

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    nonisolated(unsafe) static var uploadHandler: ((URLRequest, Data) throws -> (HTTPURLResponse, Data))?

    static func reset() {
        self.requestHandler = nil
        self.uploadHandler = nil
    }

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        do {
            let (response, data): (HTTPURLResponse, Data)

            if let uploadHandler = MockURLProtocol.uploadHandler,
               let bodyData = request.httpBody ?? request.httpBodyStream?.readAllData() {
                (response, data) = try uploadHandler(request, bodyData)
            } else if let handler = MockURLProtocol.requestHandler {
                (response, data) = try handler(request)
            } else {
                fatalError("No handler set for MockURLProtocol")
            }

            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension InputStream {
    func readAllData() -> Data {
        open()
        defer { close() }

        var data = Data()
        let bufferSize = 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while hasBytesAvailable {
            let read = self.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            }
        }
        return data
    }
}
