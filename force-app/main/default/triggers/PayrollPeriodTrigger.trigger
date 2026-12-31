trigger PayrollPeriodTrigger on Payroll_Period__c (after insert, after update, after delete, after undelete) {
    GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
}
