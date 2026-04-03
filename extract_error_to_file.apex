Service__c log = [SELECT Email_Body__c FROM Service__c WHERE Name LIKE 'Async Error%' ORDER BY CreatedDate DESC LIMIT 1];
System.debug('ERR_BODY_DUMP: ' + log.Email_Body__c);
