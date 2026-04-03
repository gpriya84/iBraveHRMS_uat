Service__c log = [SELECT Name, Email_Body__c FROM Service__c WHERE Name LIKE 'Async Error%' ORDER BY CreatedDate DESC LIMIT 1];
System.debug('ERROR_LOG_START');
System.debug(log.Name);
System.debug(log.Email_Body__c);
System.debug('ERROR_LOG_END');
