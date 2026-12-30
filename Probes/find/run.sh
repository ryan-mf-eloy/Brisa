python3 - <<'P'
p='BrisaUITests/FindFlowTests.swift'
s=open(p).read()
a=s.index('        XCTAssertTrue(app.menuButtons["Size"].firstMatch.wait(for')
b=s.index('        XCTAssertTrue(found(app, "org.example.editor").waitForNonExistence')
s=s[:a]+'''        for i in 0..<6 { print("PROBE size", app.menuButtons["Size"].firstMatch.value as Any, "open", app.menuItems["Over 10 MB"].exists, "there", found(app, "org.example.editor").exists); screen("p-size-\\(i)"); usleep(700_000) }
        if (app.menuButtons["Size"].firstMatch.value as? String) != "Over 10 MB" {
            app.menuButtons["Size"].firstMatch.click(); sleep(1); app.menuItems["Over 10 MB"].firstMatch.hover(); sleep(1); screen("p-hover"); app.typeKey(.return, modifierFlags: [])
            sleep(1); print("PROBE after keys", app.menuButtons["Size"].firstMatch.value as Any); screen("p-keys")
        }
'''+s[b:]
open(p,'w').write(s)
P
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaUITests/FindFlowTests/testFindWithoutAScan
grep PROBE out/tests.log
