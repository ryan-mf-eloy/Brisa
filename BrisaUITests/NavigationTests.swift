import XCTest

@MainActor
final class NavigationTests: XCTestCase {
    func testNavigationWithoutReadingPersonalFolders() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 10))
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["Ir para Armazenamento"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mover para a Lixeira"].exists)
        app.buttons["nav-network"].click()
        XCTAssertTrue(app.staticTexts["Diagnóstico de rede"].waitForExistence(timeout: 5))
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.staticTexts["Temperatura"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Dados de teste"].exists)
        app.buttons["nav-cpu"].click()
        XCTAssertTrue(app.staticTexts["Memória e processos"].waitForExistence(timeout: 5))
        app.terminate()
    }
}
