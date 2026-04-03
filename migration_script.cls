// Run this in Anonymous Apex to migrate data from the old Task__c field to the new Tasks__c field
List<TimesheetEntry__c> entriesToUpdate = new List<TimesheetEntry__c>();

for (TimesheetEntry__c te : [
    SELECT Id, Task__c, Tasks__c 
    FROM TimesheetEntry__c 
    WHERE Task__c != null AND (Tasks__c == null OR Tasks__c == '') 
    LIMIT 10000
]) {
    te.Tasks__c = te.Task__c;
    entriesToUpdate.add(te);
}

if (!entriesToUpdate.isEmpty()) {
    update entriesToUpdate;
    System.debug('Migrated ' + entriesToUpdate.size() + ' timesheet entries.');
} else {
    System.debug('No entries needed migration.');
}
