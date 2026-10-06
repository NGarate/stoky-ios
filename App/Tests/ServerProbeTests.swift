import XCTest
@testable import Stoky

final class ServerProbeTests: XCTestCase {
    func testPublicHostnameGetsHTTPS() {
        XCTAssertEqual(ServerProbe.normalize("stoky.example.org")?.absoluteString, "https://stoky.example.org")
        XCTAssertEqual(ServerProbe.normalize(" stoky.example.org/ ")?.absoluteString, "https://stoky.example.org")
    }

    func testLocalAddressesKeepHTTP() {
        XCTAssertEqual(ServerProbe.normalize("192.168.1.20:3000")?.absoluteString, "http://192.168.1.20:3000")
        XCTAssertEqual(ServerProbe.normalize("stoky.local")?.absoluteString, "http://stoky.local")
        XCTAssertEqual(ServerProbe.normalize("localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(ServerProbe.normalize("172.20.0.5")?.absoluteString, "http://172.20.0.5")
        XCTAssertEqual(ServerProbe.normalize("172.32.0.5")?.absoluteString, "https://172.32.0.5", "outside the private range")
    }

    func testExplicitSchemeIsKept() {
        XCTAssertEqual(ServerProbe.normalize("http://stoky.example.org")?.absoluteString, "http://stoky.example.org")
    }

    func testGarbageIsRefused() {
        XCTAssertNil(ServerProbe.normalize(""))
        XCTAssertNil(ServerProbe.normalize("   "))
        XCTAssertNil(ServerProbe.normalize("https://"))
    }
}
