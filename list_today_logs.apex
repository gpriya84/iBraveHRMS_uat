for (Service__c s : [SELECT Name, CreatedDate FROM Service__c WHERE CreatedDate = TODAY ORDER BY CreatedDate DESC]) {
    System.debug('LOG: ' + s.Name + ' | ' + s.CreatedDate);
}
