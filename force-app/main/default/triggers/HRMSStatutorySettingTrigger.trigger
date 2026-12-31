trigger HRMSStatutorySettingTrigger on HRMS_Statutory_Setting__c (after insert, after update, after delete, after undelete) {
    GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
}
