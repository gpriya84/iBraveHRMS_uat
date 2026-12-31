/**
 * @description Handler for SalaryDetailsTrigger.
 * Enforces single active salary integrity per employee by automatically
 * deactivating prior active salary records when a new active record is inserted.
 */
public with sharing class SalaryDetailsTriggerHandler {
    
    private static Boolean isRunning = false;

    public static void handleAfterInsertUpdate(List<Salary_Details__c> newList, Map<Id, Salary_Details__c> oldMap) {
        if (isRunning) return; // Prevent recursion
        
        Set<Id> newActiveContactIds = new Set<Id>();
        Set<Id> currentActiveIds = new Set<Id>();
        Map<Id, Date> contactToStartDate = new Map<Id, Date>();

        for (Salary_Details__c s : newList) {
            // Track active records
            if (s.Is_Active__c == true && s.Contact__c != null) {
                Boolean wasActive = (oldMap != null && oldMap.containsKey(s.Id)) ? oldMap.get(s.Id).Is_Active__c : false;
                if (!wasActive || oldMap == null) {
                    newActiveContactIds.add(s.Contact__c);
                    currentActiveIds.add(s.Id);
                    contactToStartDate.put(s.Contact__c, s.Effective_From_Date__c);
                }
            }
        }

        // Auto-Deactivate prior active records for the same employee
        if (!newActiveContactIds.isEmpty()) {
            List<Salary_Details__c> priorToDeactivate = [
                SELECT Id, Is_Active__c, Effective_To_Date__c, Effective_From_Date__c, Contact__c
                FROM Salary_Details__c
                WHERE Contact__c IN :newActiveContactIds
                  AND Is_Active__c = true
                  AND Id NOT IN :currentActiveIds
            ];
            
            if (!priorToDeactivate.isEmpty()) {
                for (Salary_Details__c p : priorToDeactivate) {
                    p.Is_Active__c = false;
                    Date newStart = contactToStartDate.get(p.Contact__c);
                    if (newStart != null && (p.Effective_To_Date__c == null || p.Effective_To_Date__c >= newStart)) {
                        p.Effective_To_Date__c = newStart.addDays(-1);
                    }
                }
                
                isRunning = true;
                update priorToDeactivate;
                isRunning = false;
            }
        }
    }
}
