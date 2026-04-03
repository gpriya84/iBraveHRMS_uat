Map<String, Integer> counts = AttendanceSummaryController.getMyRequestCountsForCurrentWeek();
System.debug('--- MONTHLY APPROVAL COUNTS ---');
System.debug(JSON.serializePretty(counts));
