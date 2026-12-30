if build; then
  export TEST_RUNNER_X=1
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests BrisaUITests/SecurityFlowTests
  grep -E "^(Library|Audit|Live|Corpus|Rules|Read|Checked|Signature)" out/tests.log | cut -c1-400 | head -120
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
