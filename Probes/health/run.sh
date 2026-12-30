build && tests BrisaTests/HealthTests BrisaUITests/HealthFlowTests
grep "Health read" out/tests.log
