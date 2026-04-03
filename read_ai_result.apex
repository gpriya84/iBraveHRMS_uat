Service__c log = [SELECT Email_Body__c FROM Service__c WHERE Name = 'AI Timesheet Test' ORDER BY CreatedDate DESC LIMIT 1];
System.debug('AI_DATA_START');
System.debug(log.Email_Body__c);
System.debug('AI_DATA_END');
