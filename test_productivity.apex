Map<String, Object> result = TimesheetController.getMonthlyBillingBreakdown();
System.debug('--- PRODUCTIVITY BREAKDOWN ---');
System.debug(JSON.serializePretty(result));
