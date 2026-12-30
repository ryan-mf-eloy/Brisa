python3 - <<'P'
p='BrisaUITests/FindFlowTests.swift'
s=open(p).read()
s=s.replace('''        XCTAssertTrue(found(app, "org.example.editor").waitForNonExistence(timeout: 10))
''','''        let gone = found(app, "org.example.editor").waitForNonExistence(timeout: 10)
        print("PROBE gone", gone, size.value as Any)
        if !gone { screen("p-stale"); print("PROBE count", app.staticTexts["found-count"].value as Any); print(app.windows.firstMatch.debugDescription) }
        XCTAssertTrue(gone)
''')
open(p,'w').write(s)
P
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
$PROJECT -only-testing:BrisaUITests/FindFlowTests/testFindWithoutAScan -test-iterations 8 -resultBundlePath out/run.xcresult test-without-building > out/tests.log 2>&1
grep -E "PROBE|error: -|Test Case.*(passed|failed)" out/tests.log | cut -c1-250
xcrun xcresulttool export attachments --path out/run.xcresult --output-path out/raw >/dev/null 2>&1; mkdir -p out/pictures; python3 - <<'P'
import json,os,shutil
m='out/raw/manifest.json'; n=0
for t in json.load(open(m)):
    for a in t['attachments']:
        name=a['suggestedHumanReadableName']
        if name.startswith('p-'): n+=1; shutil.move('out/raw/'+a['exportedFileName'],'out/pictures/stale-%d.png'%n)
P
rm -rf out/raw out/run.xcresult
