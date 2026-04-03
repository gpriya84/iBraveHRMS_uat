Service__c log = [SELECT Email_Body__c FROM Service__c WHERE Name LIKE 'Webhook Hit%' ORDER BY CreatedDate DESC LIMIT 1];
String body = log.Email_Body__c.substringAfter('BODY:\n').substringBefore('\n\nSIG:');
// No simple way to write to local filesystem from Apex except debug logs or ContentVersion
// I will use ContentVersion and then download it if needed, or just try a shorter debug
System.debug('BODY_CONTENT_START');
System.debug(body);
System.debug('BODY_CONTENT_END');
