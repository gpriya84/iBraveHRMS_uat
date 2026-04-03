Service__c log = [SELECT Email_Body__c FROM Service__c ORDER BY CreatedDate DESC LIMIT 1];
System.debug('PAYLOAD: ' + log.Email_Body__c);
