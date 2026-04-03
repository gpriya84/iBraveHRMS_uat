Service__c log = [SELECT Email_Body__c FROM Service__c WHERE Name = 'AI Timesheet Test' ORDER BY CreatedDate DESC LIMIT 1];
// We can use a trick to see it in terminal by splitting it
String full = log.Email_Body__c;
Integer chunkSize = 300;
for (Integer i = 0; i < full.length(); i += chunkSize) {
    Integer endIdx = Math.min(i + chunkSize, full.length());
    System.debug('PART_' + (i/chunkSize) + ': ' + full.substring(i, endIdx));
}
