import Foundation
import XCTest

final class LocalizationTests: XCTestCase {
    func testSpanishTranslationsCoverMenuOverlayAlertsAndLiveStatus() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("resources", isDirectory: true)
        let spanish = try XCTUnwrap(Bundle(url: resources.appendingPathComponent("es.lproj", isDirectory: true)))

        let display = "Studio Display"
        let window = 2
        let total = 4
        XCTAssertEqual(String(localized: "Save Layout for \(display)…", bundle: spanish), "Guardar distribución para Studio Display…")
        XCTAssertEqual(String(localized: "\(display) · External only", bundle: spanish), "Studio Display · Solo pantallas externas")
        XCTAssertEqual(String(localized: "\(total) displays", bundle: spanish), "4 pantallas")
        XCTAssertEqual(String(localized: "Returning desktop \(window) to \(display)…", bundle: spanish), "Devolviendo el escritorio 2 a Studio Display…")
        XCTAssertEqual(String(localized: "Recovering desktops", bundle: spanish), "Recuperando escritorios")
        XCTAssertEqual(String(localized: "Placing windows", bundle: spanish), "Colocando ventanas")
        XCTAssertEqual(String(localized: "Verifying layout", bundle: spanish), "Comprobando la distribución")
        XCTAssertEqual(
            String(localized: "Mission Control is not ready: display groups are missing. Check that every display appears, then retry.", bundle: spanish),
            "Faltan pantallas en Mission Control. Comprueba que aparecen todas y vuelve a intentarlo."
        )
        XCTAssertEqual(String(localized: "Cancel", bundle: spanish), "Cancelar")
        XCTAssertEqual(String(localized: "\(display) · Position \(window)", bundle: spanish), "Studio Display · Posición 2")
        XCTAssertEqual(String(localized: "Open at Login", bundle: spanish), "Abrir al iniciar sesión")
        XCTAssertEqual(String(localized: "Retry", bundle: spanish), "Reintentar")
        XCTAssertEqual(String(localized: "Automatically Check for Updates", bundle: spanish), "Buscar actualizaciones automáticamente")
        XCTAssertEqual(String(localized: "Restoring window \(window) of \(total)…", bundle: spanish), "Restaurando la ventana 2 de 4…")
        XCTAssertEqual(
            spanish.localizedString(forKey: "NSAccessibilityUsageDescription", value: nil, table: "InfoPlist"),
            "MacTop usa Accesibilidad para devolver las ventanas abiertas a sus escritorios guardados."
        )
    }
}
