import Foundation
import XCTest
@testable import StokyAPI

final class CredentialsSignInTests: XCTestCase {
    func testCSRFTokenIsRead() throws {
        XCTAssertEqual(try CredentialsSignIn.csrfToken(from: Data("{\"csrfToken\":\"abc\"}".utf8)), "abc")
        XCTAssertThrowsError(try CredentialsSignIn.csrfToken(from: Data("{}".utf8)))
    }

    func testSignInRequestIsAFormPostWithTheRedirectHeader() throws {
        let request = CredentialsSignIn.signInRequest(testServer, email: " Ana@Example.org ", password: "p&ss+word", csrfToken: "tok")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://stoky.example.org/api/auth/callback/credentials")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Auth-Return-Redirect"), "1")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("email=ana%40example.org"), body)
        XCTAssertTrue(body.contains("password=p%26ss%2Bword"), body)
        XCTAssertTrue(body.contains("csrfToken=tok"))
    }

    func testOutcomes() throws {
        XCTAssertEqual(try CredentialsSignIn.outcome(from: Data("{\"url\":\"https://stoky.example.org/\"}".utf8)), .signedIn)
        XCTAssertEqual(try CredentialsSignIn.outcome(from: Data("{\"url\":\"https://stoky.example.org/login?error=CredentialsSignin&code=credentials\"}".utf8)), .invalidCredentials)
        XCTAssertEqual(try CredentialsSignIn.outcome(from: Data("{\"url\":\"https://stoky.example.org/login?error=CredentialsSignin&code=rate_limited\"}".utf8)), .rateLimited)
        XCTAssertEqual(try CredentialsSignIn.outcome(from: Data("{\"url\":\"https://stoky.example.org/login?error=CredentialsSignin&code=auth_unavailable\"}".utf8)), .unavailable)
        XCTAssertThrowsError(try CredentialsSignIn.outcome(from: Data("{}".utf8)))
    }

    func testSessionParsing() throws {
        let body = Data("{\"user\":{\"id\":\"cmg1usr\",\"email\":\"ana@example.org\"},\"expires\":\"2026-10-06T10:15:00.000Z\"}".utf8)
        let session = try XCTUnwrap(try CredentialsSignIn.session(from: body))
        XCTAssertEqual(session.userId, "cmg1usr")
        XCTAssertEqual(session.expires, ISO8601.date("2026-10-06T10:15:00.000Z"))
        XCTAssertNil(try CredentialsSignIn.session(from: Data("null".utf8)))
        XCTAssertNil(try CredentialsSignIn.session(from: Data("{}".utf8)))
    }
}
