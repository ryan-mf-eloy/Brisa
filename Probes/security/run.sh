python3 -m venv /tmp/venv && /tmp/venv/bin/pip -q install yara-python 2>&1 | grep -v notice | tail -2
/tmp/venv/bin/python Tools/compare_yara.py /tmp/yara
BRISA_YARA=/tmp/yara swift test --package-path BrisaCore --filter testSameAnswersAsYara 2>&1 | grep -E "error|Yara:|Executed" | cut -c1-400 | head -30
if build; then
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests/testArchivesInstallersAndImagesAreOpened BrisaTests/ServiceTests/testGuardianFindsReportsAndRemovesOnlyWhatWasConfirmed BrisaTests/ServiceTests/testWhatChangesWhileBrisaIsOpenIsSeen BrisaUITests/SecurityFlowTests
  grep -E "^(Library|Audit|Live|Corpus|Memory)" out/tests.log | grep -v "fine$" | cut -c1-500 | head -120
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
