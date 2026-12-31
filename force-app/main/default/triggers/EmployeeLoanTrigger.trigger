trigger EmployeeLoanTrigger on Employee_Loan__c (before insert, before update, after insert, after update, after delete, after undelete) {
    if (Trigger.isAfter) {
        GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);
        return;
    }
    
    Set<Id> employeeIds = new Set<Id>();
    Set<Id> activeLoanEmployeeIds = new Set<Id>();
    
    for (Employee_Loan__c loan : Trigger.new) {
        // Auto-complete status when balance is zero
        if (Trigger.isUpdate) {
            if (loan.Status__c == 'Active' && loan.Outstanding_Balance__c != null && loan.Outstanding_Balance__c <= 0) {
                loan.Status__c = 'Completed';
            }
        }

        // Collect employee IDs for loan amount validation
        if (loan.Employee__c != null && loan.Loan_Amount__c != null) {
            if (Trigger.isInsert || (Trigger.isUpdate && (loan.Loan_Amount__c != Trigger.oldMap.get(loan.Id).Loan_Amount__c || loan.Employee__c != Trigger.oldMap.get(loan.Id).Employee__c))) {
                employeeIds.add(loan.Employee__c);
            }
        }

        // Collect employee IDs for one-active-loan enforcement
        if (loan.Employee__c != null && loan.Status__c == 'Active') {
            if (Trigger.isInsert || Trigger.oldMap.get(loan.Id).Status__c != 'Active' || Trigger.oldMap.get(loan.Id).Employee__c != loan.Employee__c) {
                activeLoanEmployeeIds.add(loan.Employee__c);
            }
        }
    }

    // 1. Enforce One Active Loan Per Employee
    if (!activeLoanEmployeeIds.isEmpty()) {
        Set<Id> triggerIds = Trigger.isUpdate ? Trigger.oldMap.keySet() : new Set<Id>();
        Map<Id, Employee_Loan__c> existingActiveByEmp = new Map<Id, Employee_Loan__c>();
        for (Employee_Loan__c existing : [
            SELECT Id, Name, Employee__c
            FROM Employee_Loan__c
            WHERE Employee__c IN :activeLoanEmployeeIds
              AND Status__c = 'Active'
              AND Id NOT IN :triggerIds
        ]) {
            existingActiveByEmp.put(existing.Employee__c, existing);
        }

        Set<Id> seenInBatch = new Set<Id>();
        for (Employee_Loan__c loan : Trigger.new) {
            if (loan.Employee__c != null && loan.Status__c == 'Active' && activeLoanEmployeeIds.contains(loan.Employee__c)) {
                if (existingActiveByEmp.containsKey(loan.Employee__c)) {
                    Employee_Loan__c dup = existingActiveByEmp.get(loan.Employee__c);
                    loan.addError('Only one Active loan is allowed per employee. Existing Active loan: ' + dup.Name + '.');
                } else if (seenInBatch.contains(loan.Employee__c)) {
                    loan.addError('Only one Active loan can be assigned per employee at a time.');
                } else {
                    seenInBatch.add(loan.Employee__c);
                }
            }
        }
    }
    
    // 2. Perform Loan Amount Validation (Max 2 Months of Monthly Gross)
    if (!employeeIds.isEmpty()) {
        Map<Id, Decimal> maxLoanMap = new Map<Id, Decimal>();
        
        // Fetch active salary details for these employees
        for (Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c 
            FROM Salary_Details__c 
            WHERE Contact__c IN :employeeIds AND Is_Active__c = true
        ]) {
            // Gross_Salary__c is Annual. Monthly = Gross / 12. 
            // 2 months max = (Gross / 12) * 2 = Gross / 6.
            Decimal twoMonthsGross = sd.Gross_Salary__c != null ? (sd.Gross_Salary__c / 6) : 0;
            maxLoanMap.put(sd.Contact__c, twoMonthsGross);
        }
        
        for (Employee_Loan__c loan : Trigger.new) {
            if (employeeIds.contains(loan.Employee__c)) {
                Decimal maxAllowed = maxLoanMap.get(loan.Employee__c);
                if (maxAllowed == null) {
                    loan.addError('Cannot create loan: No active Salary Details found for this employee.');
                } else if (loan.Loan_Amount__c > maxAllowed) {
                    loan.addError('Loan amount cannot exceed 2 months of the employee\'s Gross Salary (Max limit: INR ' + maxAllowed.setScale(2) + ').');
                }
            }
        }
    }
}
