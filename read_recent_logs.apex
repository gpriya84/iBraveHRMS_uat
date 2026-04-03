List<Service__c> logs = [SELECT Name, Email_Body__c, CreatedDate FROM Service__c WHERE CreatedDate = TODAY ORDER BY CreatedDate DESC LIMIT 5];
for (Service__c log : logs) {
    System.debug('LOG_RECORD: ' + log.Name + ' | ' + log.CreatedDate);
    System.debug('BODY: ' + log.Email_Body__c);
    System.debug('---');
}
