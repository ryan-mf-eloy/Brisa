if build; then
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests/testArchivesInstallersAndImagesAreOpened BrisaTests/ServiceTests/testGuardianFindsReportsAndRemovesOnlyWhatWasConfirmed BrisaTests/ServiceTests/testWhatChangesWhileBrisaIsOpenIsSeen BrisaUITests/SecurityFlowTests
  grep -E "^(Library|Audit|Live|Corpus|Memory)" out/tests.log | grep -v "fine$" | cut -c1-500 | head -120
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
