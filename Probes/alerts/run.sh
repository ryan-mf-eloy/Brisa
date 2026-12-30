build && tests BrisaTests/AlertTests BrisaUITests/AlertsFlowTests; grep -E "Alerts:|Links:|Alerts said" out/tests.log | sort -u
