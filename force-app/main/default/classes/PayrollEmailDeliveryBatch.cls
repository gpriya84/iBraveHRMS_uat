public without sharing class PayrollEmailDeliveryBatch implements Database.Batchable<sObject>, Database.Stateful, Database.AllowsCallouts {

    private Id periodId;
    public Integer totalProcessed = 0;
    public Integer totalSent = 0;
    public Integer totalFailed = 0;

    public PayrollEmailDeliveryBatch(Id periodId) {
        this.periodId = periodId;
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Email,
                   Payroll_Period__c, Payroll_Period__r.Name, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c,
                   Net_Payable__c, Actual_Gross_Salary__c, Total_Deductions__c,
                   Email_Sent__c, Email_Sent_Date__c, Email_Delivery_Status__c, Email_Error_Message__c,
                   Is_Salary_Held__c, Release_Status__c, Released_Date__c, Released_By__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId AND Is_Salary_Held__c != true
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Monthly_Payslip__c> scope) {
        List<Messaging.SingleEmailMessage> emailsToSend = new List<Messaging.SingleEmailMessage>();
        List<Monthly_Payslip__c> payslipsToUpdate = new List<Monthly_Payslip__c>();
        Map<Integer, Monthly_Payslip__c> emailIndexToPayslip = new Map<Integer, Monthly_Payslip__c>();

        for (Monthly_Payslip__c ps : scope) {
            totalProcessed++;
            if (ps.Is_Salary_Held__c == true) {
                totalFailed++;
                continue;
            }

            String recipientEmail = ps.Employee__r != null ? ps.Employee__r.Email : null;
            if (String.isBlank(recipientEmail)) {
                ps.Email_Delivery_Status__c = 'Failed';
                ps.Email_Error_Message__c = 'Missing Employee Email address on Contact record.';
                payslipsToUpdate.add(ps);
                totalFailed++;
                continue;
            }

            // Option A Security: Send summary email without unencrypted PDF attachment
            Messaging.SingleEmailMessage mail = PayrollEmailDeliveryService.buildSingleEmail(ps, recipientEmail, null);
            emailIndexToPayslip.put(emailsToSend.size(), ps);
            emailsToSend.add(mail);
        }

        if (!emailsToSend.isEmpty()) {
            List<Messaging.SendEmailResult> results = Messaging.sendEmail(emailsToSend, false);
            for (Integer i = 0; i < results.size(); i++) {
                Messaging.SendEmailResult res = results[i];
                Monthly_Payslip__c ps = emailIndexToPayslip.get(i);
                if (res.isSuccess()) {
                    ps.Email_Sent__c = true;
                    ps.Email_Sent_Date__c = DateTime.now();
                    ps.Email_Delivery_Status__c = 'Delivered';
                    ps.Email_Error_Message__c = null;
                    ps.Release_Status__c = 'Released';
                    if (ps.Released_Date__c == null) ps.Released_Date__c = DateTime.now();
                    if (String.isBlank(ps.Released_By__c)) ps.Released_By__c = 'Batch Delivery';
                    totalSent++;
                } else {
                    String errorMsg = '';
                    for (Messaging.SendEmailError err : res.getErrors()) {
                        errorMsg += err.getMessage() + '; ';
                    }
                    ps.Email_Delivery_Status__c = 'Failed';
                    ps.Email_Error_Message__c = errorMsg.left(255);
                    totalFailed++;
                }
                payslipsToUpdate.add(ps);
            }
        }

        if (!payslipsToUpdate.isEmpty()) {
            update payslipsToUpdate;
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug('PayrollEmailDeliveryBatch finished. Total: ' + totalProcessed + ', Sent: ' + totalSent + ', Failed: ' + totalFailed);
    }
}
