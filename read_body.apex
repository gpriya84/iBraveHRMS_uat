Service__c log = [SELECT Email_Body__c FROM Service__c WHERE Name LIKE 'Webhook Hit%' ORDER BY CreatedDate DESC LIMIT 1];
String body = log.Email_Body__c.substringAfter('BODY:\n').substringBefore('\n\nSIG:');
System.debug('ACTUAL_BODY: ' + body);
