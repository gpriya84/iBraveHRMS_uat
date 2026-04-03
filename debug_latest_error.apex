Service__c log = [SELECT Name, Email_Body__c FROM Service__c WHERE Name LIKE 'Async Error%' ORDER BY CreatedDate DESC LIMIT 1];
System.debug('ERROR_LOG_START');
System.debug(log.Name);
String full = log.Email_Body__c;
Integer chunkSize = 300;
for (Integer i = 0; i < full.length(); i += chunkSize) {
    Integer endIdx = Math.min(i + chunkSize, full.length());
    System.debug('PART_' + (i/chunkSize) + ': ' + full.substring(i, endIdx));
}
System.debug('ERROR_LOG_END');
