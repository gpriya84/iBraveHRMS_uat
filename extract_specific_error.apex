Service__c log = [SELECT Name, Email_Body__c FROM Service__c WHERE Name LIKE 'Async Error%' AND CreatedDate >= 2026-02-27T05:50:00Z AND CreatedDate <= 2026-02-27T06:00:00Z ORDER BY CreatedDate DESC LIMIT 1];
System.debug('ERROR_LOG_FOUND: ' + log.Name);
String full = 'ERROR: ' + log.Email_Body__c;
Integer chunkSize = 300;
for (Integer i = 0; i < full.length(); i += chunkSize) {
    Integer endIdx = Math.min(i + chunkSize, full.length());
    System.debug('ERR_PART_' + (i/chunkSize) + ': ' + full.substring(i, endIdx));
}
