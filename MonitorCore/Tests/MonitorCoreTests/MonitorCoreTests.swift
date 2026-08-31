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

/// Cubre el rearmado de los observers del Dock. El caso que importa es el reinicio del
/// Dock (`killall Dock` al cambiar de tema): los observers viejos siguen vivos como
/// objetos pero apuntan a un PID muerto, así que la condición "¿son nil?" nunca los
/// rearmaba y Doll quedaba ciega hasta que alguien la reiniciaba a mano.
final class DockObserverRearmTests: XCTestCase {

    func testArranqueSinObservers() {
        XCTAssertTrue(MonitorService.shouldRearmDockObservers(
            currentDockPid: 100, observedDockPid: nil, hasObservers: false))
    }

    func testDockReiniciadoConObserversVivos() {
        // El caso real: los observers existen, pero el Dock ya no es el mismo proceso.
        XCTAssertTrue(MonitorService.shouldRearmDockObservers(
            currentDockPid: 200, observedDockPid: 100, hasObservers: true))
    }

    func testMismoDockNoRearma() {
        XCTAssertFalse(MonitorService.shouldRearmDockObservers(
            currentDockPid: 100, observedDockPid: 100, hasObservers: true))
    }

    func testSinDockCorriendoNoRearma() {
        // No hay a qué engancharse; se reintenta en el próximo tick.
        XCTAssertFalse(MonitorService.shouldRearmDockObservers(
            currentDockPid: nil, observedDockPid: 100, hasObservers: true))
    }

    func testObserversPerdidosRearmaAunqueElPidCoincida() {
        XCTAssertTrue(MonitorService.shouldRearmDockObservers(
            currentDockPid: 100, observedDockPid: 100, hasObservers: false))
    }
}
