import XCTest

/// Walks through the screens and keeps a picture of each state. The app runs on a disposable home folder created
/// here, passed through `BRISA_TEST_HOME`, which only Debug builds accept. Personal folders are never analyzed.
@MainActor
final class CleanupFlowTests: XCTestCase {
    private let fm = FileManager.default

    func testScreensWithRealMetrics() throws {
        let home = try temporaryHome()
        let app = launch(home)
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)["Histórico de CPU da sessão"].firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        capture(app, "01-visao-geral")
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -900)
        sleep(1)
        capture(app, "01-visao-geral-rolagem")
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        capture(app, "02-armazenamento-inicio")
        // Only the description of the deep analysis. It is never started here.
        app.buttons["Análise profunda"].click()
        sleep(1)
        capture(app, "02-armazenamento-profunda")
        app.buttons["Análise rápida"].click()
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["Ir para Armazenamento"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-selection"].exists)
        capture(app, "03-limpeza-vazia")
        app.buttons["nav-network"].click()
        sleep(2)
        capture(app, "04-rede")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.staticTexts["Temperatura"].waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(app.staticTexts["Dados de teste"].exists)
        capture(app, "08-temperatura-desta-maquina")
        // Only machines that report sensors have the list.
        if app.buttons["Sensores"].exists {
            app.buttons["Sensores"].click()
            sleep(1)
            capture(app, "09-sensores-desta-maquina")
            app.buttons["Resumo"].click()
        }
        app.buttons["nav-cpu"].click()
        sleep(4)
        capture(app, "05-processos")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'xcodebuild'")).firstMatch
        if row.exists && row.isHittable {
            row.click()
            sleep(1)
            capture(app, "05-processos-detalhe")
        }
        shrink(app)
        capture(app, "06-processos-minimo")
        app.buttons["nav-square.grid.2x2"].click()
        sleep(1)
        capture(app, "07-visao-geral-minimo")
        app.terminate()
    }

    /// Not every virtual machine has sensors, and none overheats on request. These pictures use values made for the
    /// test, and the screen has to say so.
    func testTemperatureWithTestData() throws {
        let home = try temporaryHome()
        var app = launch(home, sensors: "normal")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.staticTexts["Dados de teste"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["Histórico de temperatura"].firstMatch.waitForExistence(timeout: 10))
        sleep(12)
        capture(app, "30-temperatura-resumo")
        app.buttons["Sensores"].click()
        XCTAssertTrue(app.buttons["Copiar leituras"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "31-temperatura-sensores")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("bateria")
        // By identifier: a search by value reads every element of the app, menus included, and may time out.
        let window = app.windows.firstMatch
        XCTAssertTrue(window.descendants(matching: .any)["sensor-TB0T"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(window.descendants(matching: .any)["sensor-Tp01"].firstMatch.exists)
        capture(app, "32-temperatura-busca")
        app.buttons["Limpar busca"].click()
        app.buttons["°F"].click()
        app.buttons["Resumo"].click()
        shrink(app)
        capture(app, "33-temperatura-minimo-fahrenheit")
        app.buttons["°C"].click()
        app.terminate()

        app = launch(home, sensors: "quente")
        sleep(5)
        capture(app, "34-visao-geral-quente")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.buttons["Ver uso da CPU"].waitForExistence(timeout: 5))
        sleep(4)
        capture(app, "35-temperatura-quente")
        app.buttons["Ver uso da CPU"].click()
        XCTAssertTrue(app.staticTexts["Memória e processos"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testReviewCleanAndUndo() throws {
        let home = try temporaryHome()
        try seed(home)
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.path + "/" + path) }
        let app = launch(home)
        app.buttons["next-step"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        XCTAssertTrue(app.buttons["Revisar arquivos"].waitForExistence(timeout: 30))
        sleep(1)
        capture(app, "10-explorador")
        app.buttons["nav-square.grid.2x2"].click()
        sleep(1)
        capture(app, "11-visao-geral-com-analise")
        app.buttons["next-step"].click()
        XCTAssertTrue(app.buttons["review-selection"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-selection"].isEnabled)
        sleep(1)
        capture(app, "12-limpeza-todos")
        XCTAssertTrue(app.buttons["category-all"].label.contains("17 itens"))
        app.buttons["filters"].click()
        XCTAssertTrue(app.checkBoxes["Ocultar protegidos"].waitForExistence(timeout: 5))
        app.checkBoxes["Ocultar protegidos"].click()
        sleep(1)
        capture(app, "12-limpeza-filtros")
        XCTAssertTrue(app.buttons["category-all"].label.contains("13 itens"))
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["Limpar filtros"].click()
        sleep(1)
        XCTAssertTrue(app.buttons["category-all"].label.contains("17 itens"))

        app.buttons["category-cache"].click()
        let mark = app.checkBoxes["Selecionar cache de org.exemplo.navegador"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertFalse(app.checkBoxes["Selecionar cache de com.apple.exemplo"].isEnabled)
        mark.click()
        sleep(1)
        capture(app, "13-limpeza-cache-por-app")

        // Keyboard: down to the next app, space marks and unmarks it, return opens its files.
        let summary = app.staticTexts["selection-summary"]
        func selected(_ count: Int) -> Bool { ((summary.value as? String) ?? summary.label).hasPrefix("\(count) ") }
        XCTAssertTrue(selected(4))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'org.exemplo.navegador'")).firstMatch.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(selected(6))
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(selected(4))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Voltar para todos os apps"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "13-limpeza-arquivos-do-app")

        app.buttons["category-installer"].click()
        sleep(1)
        app.buttons["Marcar todos os elegíveis"].click()
        sleep(1)
        capture(app, "14-limpeza-instaladores")
        shrink(app)
        capture(app, "15-limpeza-minimo")

        XCTAssertTrue(app.buttons["review-selection"].isEnabled)
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        app.checkBoxes["Incluir Editor 2.pkg"].click()
        capture(app, "16-confirmacao")
        app.buttons["confirm-trash"].click()
        XCTAssertTrue(app.buttons["undo-trash"].waitForExistence(timeout: 30))
        capture(app, "17-relatorio")
        XCTAssertFalse(exists("Downloads/Editor 1.dmg"))
        XCTAssertTrue(exists("Downloads/Editor 2.pkg"))
        XCTAssertFalse(exists("Library/Caches/org.exemplo.navegador/dado-0"))
        XCTAssertTrue(exists("Library/Caches/com.apple.exemplo/dado-0"))
        app.buttons["undo-trash"].click()
        XCTAssertTrue(app.buttons["undo-trash"].waitForNonExistence(timeout: 30))
        capture(app, "18-desfeito")
        XCTAssertTrue(exists("Downloads/Editor 1.dmg"))
        XCTAssertTrue(exists("Library/Caches/org.exemplo.navegador/dado-0"))
        app.terminate()
    }

    /// Uses many empty files of our own so that the analysis lasts long enough to be seen and cancelled.
    func testAnalysisCanBeFollowedAndCancelled() throws {
        let home = try temporaryHome()
        for group in 0..<60 {
            let folder = home.path + "/Downloads/Lote \(group)"
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for i in 0..<1000 { fm.createFile(atPath: "\(folder)/\(i)", contents: nil) }
        }
        let app = launch(home)
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        let cancel = app.buttons["Cancelar análise"]
        guard cancel.waitForExistence(timeout: 2) else { throw XCTSkip("A análise terminou antes da captura") }
        capture(app, "22-analise-em-andamento")
        guard cancel.exists else { throw XCTSkip("A análise terminou antes do cancelamento") }
        cancel.click()
        XCTAssertTrue(app.buttons["Nova análise"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Revisar arquivos"].isEnabled)
        capture(app, "23-analise-cancelada")
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.staticTexts["Análise cancelada"].waitForExistence(timeout: 5))
        capture(app, "24-limpeza-cancelada")
        app.terminate()
    }

    func testMissingFoldersShowAnError() throws {
        let app = launch(try temporaryHome())
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        sleep(2)
        capture(app, "20-analise-sem-acesso")
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["Analisar novamente"].waitForExistence(timeout: 5))
        capture(app, "21-limpeza-erro")
        app.terminate()
    }

    // MARK: Helpers

    /// An empty folder of our own, removed when the test ends.
    private func temporaryHome() throws -> URL {
        continueAfterFailure = false
        guard let real = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        let home = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Brisa-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private func launch(_ home: URL, sensors: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BRISA_TEST_HOME"] = home.path
        app.launchEnvironment["BRISA_TEST_SENSORS"] = sensors
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        return app
    }

    private func shrink(_ app: XCUIApplication) {
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -1, dy: -1))
        corner.press(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -500)))
        sleep(1)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func seed(_ home: URL) throws {
        func write(_ path: String, _ megabytes: Int, days: Double = 5) throws {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: megabytes * 1_000_000).write(to: url)
            try fm.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -days * 86400)], ofItemAtPath: url.path)
        }
        let caches = [
            "org.exemplo.navegador": [48, 21, 9, 4], "br.exemplo.musica": [30, 12], "com.exemplo.editor.app": [6, 3],
            "com.apple.exemplo": [15],
        ]
        for (origin, sizes) in caches {
            for (i, size) in sizes.enumerated() { try write("Library/Caches/\(origin)/dado-\(i)", size) }
        }
        try write("Downloads/Editor 1.dmg", 64, days: 40)
        try write("Downloads/Editor 2.pkg", 25, days: 320)
        try write("Downloads/Gravação da reunião.mov", 90, days: 400)
        try write("Downloads/Relatório anual.pdf", 3, days: 700)
        try write("Downloads/Certificado.p12", 1, days: 900)
        try write("Downloads/Projeto/Fontes/dados.csv", 8, days: 500)
        for folder in ["Downloads/Projeto/.git", "Downloads/Pasta vazia"] {
            try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }
}
