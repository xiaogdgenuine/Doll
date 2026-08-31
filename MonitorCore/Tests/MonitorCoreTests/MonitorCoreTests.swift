import XCTest
@testable import Monitor

/// Cubre la interpretación del badge del Dock, que es de lo que depende la campanita
/// para decidir si aparece y qué muestra en el menú.
final class BadgeCountTests: XCTestCase {

    func testSinBadge() {
        XCTAssertEqual(BadgeCount.parse(nil), .none)
        XCTAssertEqual(BadgeCount.parse(""), .none)
        XCTAssertEqual(BadgeCount.parse("   "), .none)
    }

    func testNumeros() {
        XCTAssertEqual(BadgeCount.parse("1"), .count(1))
        XCTAssertEqual(BadgeCount.parse("12"), .count(12))
        XCTAssertEqual(BadgeCount.parse(" 7 "), .count(7))
    }

    func testNumeroTruncadoPorLaApp() {
        // Mail y Slack recortan a "99+" cuando se pasan del tope.
        XCTAssertEqual(BadgeCount.parse("99+"), .count(99))
    }

    func testCeroNoEsPendiente() {
        XCTAssertEqual(BadgeCount.parse("0"), .none)
    }

    func testMarcaSinNumero() {
        // Decisión del spec: el punto cuenta como pendiente en modo campanita.
        XCTAssertEqual(BadgeCount.parse("•"), .dot)
        XCTAssertEqual(BadgeCount.parse("●"), .dot)
    }

    func testIsPending() {
        XCTAssertFalse(BadgeCount.parse(nil).isPending)
        XCTAssertFalse(BadgeCount.parse("0").isPending)
        XCTAssertTrue(BadgeCount.parse("•").isPending)
        XCTAssertTrue(BadgeCount.parse("3").isPending)
    }

    func testDisplayText() {
        XCTAssertEqual(BadgeCount.parse(nil).displayText, "")
        XCTAssertEqual(BadgeCount.parse("•").displayText, "•")
        XCTAssertEqual(BadgeCount.parse("12").displayText, "12")
        XCTAssertEqual(BadgeCount.parse("99+").displayText, "99")
    }
}
