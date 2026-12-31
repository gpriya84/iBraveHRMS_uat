/**
 * @description Trigger on Salary_Details__c to handle automated calculations.
 */
trigger SalaryDetailsTrigger on Salary_Details__c (after insert, after update, after delete, after undelete) {
    if (Trigger.isAfter) {
        if (Trigger.isInsert || Trigger.isUpdate) {
            SalaryDetailsTriggerHandler.handleAfterInsertUpdate(Trigger.new, Trigger.oldMap);
        }
        GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
    }
}
