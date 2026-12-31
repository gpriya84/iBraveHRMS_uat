trigger MonthlyPayslipTrigger on Monthly_Payslip__c (after insert, after update, before delete, after delete, after undelete) {
    if (Trigger.isAfter && (Trigger.isInsert || Trigger.isUpdate)) {
        List<Monthly_Payslip__c> newlyPaidSlips = new List<Monthly_Payslip__c>();
        Set<Id> employeeIds = new Set<Id>();
        Set<Id> paidSlipIds = new Set<Id>();

        for (Monthly_Payslip__c ps : Trigger.new) {
            Boolean isPaidNow = (ps.Release_Status__c == 'Paid');
            Boolean wasPaidBefore = Trigger.isUpdate && (Trigger.oldMap.get(ps.Id).Release_Status__c == 'Paid');
            if (isPaidNow && !wasPaidBefore && ps.Is_Salary_Held__c != true
                && ps.Loan_Advance__c != null && ps.Loan_Advance__c > 0 && ps.Employee__c != null) {
                newlyPaidSlips.add(ps);
                employeeIds.add(ps.Employee__c);
                paidSlipIds.add(ps.Id);
            }
        }

        if (!newlyPaidSlips.isEmpty()) {
            // Prevent duplicate repayment rows if a payslip transitions or updates repeatedly
            Set<Id> alreadyLoggedSlips = new Set<Id>();
            for (Loan_Repayment__c existing : [
                SELECT Monthly_Payslip__c
                FROM Loan_Repayment__c
                WHERE Monthly_Payslip__c IN :paidSlipIds
            ]) {
                if (existing.Monthly_Payslip__c != null) {
                    alreadyLoggedSlips.add(existing.Monthly_Payslip__c);
                }
            }

            // Find Active loans for those employees
            Map<Id, Employee_Loan__c> activeLoansMap = new Map<Id, Employee_Loan__c>();
            for (Employee_Loan__c loan : [
                SELECT Id, Employee__c, Installment_Amount__c, Outstanding_Balance__c
                FROM Employee_Loan__c
                WHERE Employee__c IN :employeeIds AND Status__c = 'Active' AND Outstanding_Balance__c > 0
            ]) {
                activeLoansMap.put(loan.Employee__c, loan);
            }

            List<Loan_Repayment__c> repaymentsToInsert = new List<Loan_Repayment__c>();
            for (Monthly_Payslip__c ps : newlyPaidSlips) {
                if (alreadyLoggedSlips.contains(ps.Id)) continue;
                Employee_Loan__c loan = activeLoansMap.get(ps.Employee__c);
                if (loan != null) {
                    Decimal amt = ps.Loan_Advance__c > loan.Outstanding_Balance__c
                        ? loan.Outstanding_Balance__c
                        : ps.Loan_Advance__c;
                    if (amt > 0) {
                        repaymentsToInsert.add(new Loan_Repayment__c(
                            Employee_Loan__c = loan.Id,
                            Monthly_Payslip__c = ps.Id,
                            Amount_Deducted__c = amt.setScale(2),
                            Deduction_Date__c = Date.today()
                        ));
                    }
                }
            }

            if (!repaymentsToInsert.isEmpty()) {
                insert repaymentsToInsert;
            }
        }
    }

    if (Trigger.isBefore && Trigger.isDelete) {
        // Delete related Loan Repayments when Payslips are deleted
        Set<Id> payslipIds = Trigger.oldMap.keySet();
        List<Loan_Repayment__c> repaymentsToDelete = [SELECT Id FROM Loan_Repayment__c WHERE Monthly_Payslip__c IN :payslipIds];
        if (!repaymentsToDelete.isEmpty()) {
            delete repaymentsToDelete;
        }
    }

    if (Trigger.isAfter) {
        GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
    }
}
