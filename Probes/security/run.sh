sw_vers
if build; then
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests BrisaUITests/SecurityFlowTests BrisaUITests/NavigationTests
  grep -E "^(Library|Audit|Live|Corpus|Memory|Rules|Read|Checked|Signature)" out/tests.log | cut -c1-500 | head -120
  ls -la /private/var/db/com.apple.backgroundtaskmanagement
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
