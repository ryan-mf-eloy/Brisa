# Helpers for a probe, sourced by run.sh on the Mac. Everything left in out/ comes back.
PROJECT="xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination platform=macOS -derivedDataPath DerivedData"
APP="$PWD/DerivedData/Build/Products/Debug/Brisa.app"
build() { $PROJECT build-for-testing 2>&1 | tee out/build.log | grep -E 'error:|warning: .*(Sendable|isolat|concurren)|\*\* ' | sort -u | head -60; grep -q 'TEST BUILD SUCCEEDED' out/build.log; }
# tests NAME [NAME...]: as BrisaTests/ServiceTests/testX or BrisaUITests/BlockFlowTests. Pictures go to out/pictures.
tests() {
  local only=""; for t in "$@"; do only="$only -only-testing:$t"; done
  rm -rf out/run.xcresult; $PROJECT -resultBundlePath out/run.xcresult $only test-without-building > out/tests.log 2>&1; local r=$?
  grep -E "error: -|Test Case.*(passed|failed|skipped)|Executed|exceeded" out/tests.log | sort -u | cut -c1-400 | head -80
  xcrun xcresulttool export attachments --path out/run.xcresult --output-path out/raw > /dev/null 2>&1
  python3 - <<'P'
import json,os,shutil
m='out/raw/manifest.json'; os.makedirs('out/pictures',exist_ok=True)
if os.path.exists(m):
    for t in json.load(open(m)):
        for a in t['attachments']:
            n=a['suggestedHumanReadableName'].split('_')[0]; f='out/raw/'+a['exportedFileName']
            if f.endswith('.png') and os.path.exists(f): shutil.move(f,'out/pictures/'+os.path.basename(n)+'.png')
shutil.rmtree('out/raw',ignore_errors=True); shutil.rmtree('out/run.xcresult',ignore_errors=True)
P
  return $r
}
