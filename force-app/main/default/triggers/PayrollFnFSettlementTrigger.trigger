trigger PayrollFnFSettlementTrigger on Payroll_FnF_Settlement__c (after insert, after update, after delete, after undelete) {
    GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
}
