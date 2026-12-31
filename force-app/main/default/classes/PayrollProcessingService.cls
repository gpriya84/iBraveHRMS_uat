public WITHOUT SHARING class PayrollProcessingService {
    
    public class PayrollResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
        @AuraEnabled public Integer processedCount;
    }

    public class ActionResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
    }

    public class BankDisbursementPayload {
        @AuraEnabled public String fileName;
        @AuraEnabled public String fileContentBase64;
        @AuraEnabled public String fileType;
        @AuraEnabled public Integer recordCount;
        @AuraEnabled public Decimal totalAmount;
        @AuraEnabled public Id contentVersionId;
        @AuraEnabled public Id contentDocumentId;
        @AuraEnabled public String downloadUrl;
    }

    private class EmployeeRef {
        Id userId;
        Id contactId;
        EmployeeRef(Id uid, Id cid) {
            this.userId = uid;
            this.contactId = cid;
        }
    }

    /**
     * @description Processes payroll for a given period.
     */
    @AuraEnabled
    public static PayrollResult runPayroll(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        PayrollResult result = new PayrollResult();
        result.success = true;
        result.processedCount = 0;

        PayrollCalculationService.startBatchCache();
        try {
            // 1. Fetch Period Details
            Payroll_Period__c period = [SELECT Id, Name, Month__c, Year__c, Status__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
            
            Integer monthNum = getMonthNumber(period.Month__c);
            Integer yearNum = (Integer)period.Year__c;
            Integer totalDaysInMonth = Date.daysInMonth(yearNum, monthNum);
            Date startDate = Date.newInstance(yearNum, monthNum, 1);
            Date endDate = Date.newInstance(yearNum, monthNum, totalDaysInMonth);
            String financialYear = PayrollCalculationService.getFinancialYear(monthNum, yearNum);

            // 2. Fetch Active Employees: Community Users (User.ContactId) + Internal Standard Users (Contact.Internal_User__c)
            Map<Id, User> usersMap = new Map<Id, User>([
                SELECT Id, ContactId 
                FROM User 
                WHERE IsActive = true AND ContactId != null
            ]);

            Set<Id> contactIds = new Set<Id>();
            Set<Id> employeeUserIds = new Set<Id>();
            List<EmployeeRef> employeeRefs = new List<EmployeeRef>();
            for (User u : usersMap.values()) {
                contactIds.add(u.ContactId);
                employeeUserIds.add(u.Id);
                employeeRefs.add(new EmployeeRef(u.Id, u.ContactId));
            }
            for (Contact ic : [
                SELECT Id, Internal_User__c
                FROM Contact
                WHERE Internal_User__c != null
                  AND Internal_User__r.IsActive = true
                  AND Id NOT IN :contactIds
                  AND Id IN (SELECT Contact__c FROM Salary_Details__c WHERE Is_Active__c = true)
            ]) {
                contactIds.add(ic.Id);
                employeeUserIds.add(ic.Internal_User__c);
                employeeRefs.add(new EmployeeRef(ic.Internal_User__c, ic.Id));
            }

            Map<Id, Contact> contactMap = new Map<Id, Contact>();
            for(Contact c : [SELECT Id, FirstName, LastName, Employee_Id__c, GenderIdentity, 
                                     User_Department__c, User_Designation__c, Date_of_Joining__c,
                                     Salary_Type__c, Father_Name__c, Direct_Indirect_Emp__c,
                                     PAN_Number__c, ESIC_Number__c, UAN_Number__c, Birthdate,
                                     Work_Location__c, Gender__c, Professional_Tax_State__c, Tax_Regime__c,
                                     EPS_Opt_Out__c, Prior_EPS_Member__c, Exit_Date__c, Employee_Category__c
                             FROM Contact WHERE Id IN :contactIds]) {
                contactMap.put(c.Id, c);
            }

            // 3b. Fetch Bank Details (prioritize Primary_Account__c = true and latest updated Active account)
            Map<Id, Bank_Details__c> bankMap = new Map<Id, Bank_Details__c>();
            for(Bank_Details__c bd : [
                SELECT Contact__c, Account_Number__c, IFSC_Code__c 
                FROM Bank_Details__c 
                WHERE Contact__c IN :contactIds AND Status__c = 'Active'
                ORDER BY Primary_Account__c ASC, LastModifiedDate ASC
            ]) {
                bankMap.put(bd.Contact__c, bd);
            }

            Map<Id, Salary_Details__c> salaryMap = new Map<Id, Salary_Details__c>();
            for(Salary_Details__c sd : [
                SELECT Id, Contact__c, Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c,
                       House_Rent_Allowance_HRA__c, Bucket_Allowances__c, Other_Allowances_Total__c,
                       Variable_Pay__c, Variable_Pay_Frequency__c, Effective_From_Date__c, Effective_To_Date__c,
                       Arrears_Settled_Through_Period__c,
                       Arrears_Settled_Through_Period__r.Month__c,
                       Arrears_Settled_Through_Period__r.Year__c
                FROM Salary_Details__c 
                WHERE Contact__c IN :contactIds AND Is_Active__c = true
            ]) {
                salaryMap.put(sd.Contact__c, sd);
            }

            // 3c. Fetch Active Loans
            Map<Id, Decimal> loanDeductionMap = new Map<Id, Decimal>();
            List<Employee_Loan__c> loansToUpdate = new List<Employee_Loan__c>();
            for(Employee_Loan__c el : [
                SELECT Id, Employee__c, Installment_Amount__c, Outstanding_Balance__c, One_Time_Override_Amount__c
                FROM Employee_Loan__c
                WHERE Status__c = 'Active' 
                  AND Deduction_Start_Date__c <= :endDate
                  AND Employee__c IN :contactIds
            ]) {
                if (el.Outstanding_Balance__c > 0) {
                    Decimal deduction = el.Installment_Amount__c;
                    if (el.One_Time_Override_Amount__c != null && el.One_Time_Override_Amount__c > 0) {
                        deduction = el.One_Time_Override_Amount__c;
                        el.One_Time_Override_Amount__c = null;
                        loansToUpdate.add(el);
                    }
                    if (el.Outstanding_Balance__c < deduction) {
                        deduction = el.Outstanding_Balance__c; // Adjust final installment
                    }
                    loanDeductionMap.put(el.Employee__c, deduction);
                }
            }

            // 4. Fetch LOP (Loss of Pay) from Leave Requests and Attendance
            Map<Id, Double> lopDaysMap = new Map<Id, Double>(); // UserId / ContactId -> LOP Days count

            // 4a. Approved Loss of Pay Leave Requests (mapped via User Employee__c / Employee_Id__c to Contact)
            Map<Id, Decimal> leaveLopByContact = PayrollVariablePayService.getLopLeaveDaysByContactId(contactIds, startDate, endDate);
            for (Id cid : leaveLopByContact.keySet()) {
                lopDaysMap.put(cid, Double.valueOf(leaveLopByContact.get(cid)));
            }

            // 4b. Manual LOP Status in Attendance
            for(Employee_Attendance__c att : [
                SELECT Employee_Name__c, Date__c, Status__c 
                FROM Employee_Attendance__c 
                WHERE Date__c >= :startDate AND Date__c <= :endDate 
                  AND Employee_Name__c IN :employeeUserIds
                  AND Status__c = 'LOP'
            ]) {
                Double current = lopDaysMap.containsKey(att.Employee_Name__c) ? lopDaysMap.get(att.Employee_Name__c) : 0;
                lopDaysMap.put(att.Employee_Name__c, current + 1);
            }

            // 4c. Fetch Approved Tax Declarations
            Map<Id, Tax_Declaration__c> taxMap = new Map<Id, Tax_Declaration__c>();
            for(Tax_Declaration__c td : [
                SELECT Employee__c, Tax_Regime__c, Section_80C_Total__c, Section_80D_Total__c,
                       Home_Loan_Interest__c, Rent_Paid_Annual__c
                FROM Tax_Declaration__c
                WHERE Employee__c IN :employeeUserIds AND Status__c = 'Approved' AND Financial_Year__c = :financialYear
            ]) {
                taxMap.put(td.Employee__c, td);
            }

            // 4d. Fetch Approved Holiday Pay / Comp-Off Requests
            Map<Id, Decimal> compOffDaysMap = new Map<Id, Decimal>(); // UserId or ContactId -> Days
            Map<Id, List<CompOff_Request__c>> employeeCompOffsMap = new Map<Id, List<CompOff_Request__c>>();
            for(CompOff_Request__c co : [
                SELECT Id, Employee__c, Worked_Date__c, Day_Type__c, Comp_Type__c, Status__c, Holiday_Pay_Flag__c
                FROM CompOff_Request__c
                WHERE (Employee__c IN :employeeUserIds OR Employee__c IN :contactIds)
                  AND (Status__c = 'Approved' OR Status__c = 'Approved by HR')
                  AND Holiday_Pay_Flag__c = true
                  AND Is_Encashed_Paid__c = false
                  AND Worked_Date__c <= :endDate
            ]) {
                Decimal days = (co.Comp_Type__c == 'Half Day') ? 0.5 : 1.0;
                Decimal current = compOffDaysMap.containsKey(co.Employee__c) ? compOffDaysMap.get(co.Employee__c) : 0;
                compOffDaysMap.put(co.Employee__c, current + days);

                if (!employeeCompOffsMap.containsKey(co.Employee__c)) {
                    employeeCompOffsMap.put(co.Employee__c, new List<CompOff_Request__c>());
                }
                employeeCompOffsMap.get(co.Employee__c).add(co);
            }

            // 4e. Fetch Approved Maternity Leaves & Approved Variable Payouts for Eligibility/Schedule (PAY-21..24)
            Set<Id> matEmpIds = PayrollVariablePayService.getMaternityLeaveContactIds(contactIds, startDate, endDate);
            Map<Id, Payroll_Variable_Payout__c> varPayoutByEmp = new Map<Id, Payroll_Variable_Payout__c>();
            for (Payroll_Variable_Payout__c vp : [
                SELECT Id, Employee__c, Approval_Status__c, Approved_Amount__c
                FROM Payroll_Variable_Payout__c
                WHERE Payroll_Period__c = :periodId AND Employee__c IN :contactIds
            ]) {
                varPayoutByEmp.put(vp.Employee__c, vp);
            }

            // 4f. Fetch Historical Payslips for Retrospective Salary Revision Arrears and TDS Tracking
            Map<Id, List<Monthly_Payslip__c>> pastPayslipsMap = new Map<Id, List<Monthly_Payslip__c>>();
            Map<Id, Decimal> cumulativeTdsMap = new Map<Id, Decimal>();

            for(Monthly_Payslip__c pastPs : [
                SELECT Id, Employee__c, Standard_Gross_Salary__c, Actual_Gross_Salary__c,
                       Worked_Days__c, Total_Days_in_Month__c, TDS__c,
                       Payroll_Period__r.Month__c, Payroll_Period__r.Year__c
                FROM Monthly_Payslip__c
                WHERE Employee__c IN :contactIds
                  AND Payroll_Period__c != :periodId
                ORDER BY Payroll_Period__r.Year__c ASC, Payroll_Period__r.Month__c ASC
            ]) {
                if (!pastPayslipsMap.containsKey(pastPs.Employee__c)) {
                    pastPayslipsMap.put(pastPs.Employee__c, new List<Monthly_Payslip__c>());
                }
                pastPayslipsMap.get(pastPs.Employee__c).add(pastPs);

                // Track cumulative TDS already deducted in this Financial Year (Section 192)
                if (pastPs.TDS__c != null && pastPs.TDS__c > 0) {
                    Integer pastMonth = getMonthNumber(pastPs.Payroll_Period__r.Month__c);
                    Integer pastYear = (Integer)pastPs.Payroll_Period__r.Year__c;
                    String pastFy = PayrollCalculationService.getFinancialYear(pastMonth, pastYear);
                    if (pastFy == financialYear) {
                        Decimal curTds = cumulativeTdsMap.containsKey(pastPs.Employee__c) ? cumulativeTdsMap.get(pastPs.Employee__c) : 0;
                        cumulativeTdsMap.put(pastPs.Employee__c, curTds + pastPs.TDS__c);
                    }
                }
            }

            // 4c. Check if any existing payslips in this period were already held (preserve hold across re-runs)
            Map<Id, Monthly_Payslip__c> existingHoldsMap = new Map<Id, Monthly_Payslip__c>();
            for (Monthly_Payslip__c oldPs : [
                SELECT Employee__c, Is_Salary_Held__c, Hold_Reason__c, Hold_Date__c,
                       Hold_Salary__c, Is_Partial_Hold__c, Settlement_Status__c, Released_Amount__c, Retained_Amount__c,
                       Settlement_Remarks__c, Settlement_Period__c, Settlement_Date__c
                FROM Monthly_Payslip__c 
                WHERE Payroll_Period__c = :periodId AND Employee__c IN :contactIds
            ]) {
                if (oldPs.Is_Salary_Held__c == true || oldPs.Is_Partial_Hold__c == true || (oldPs.Hold_Salary__c != null && oldPs.Hold_Salary__c > 0)) {
                    existingHoldsMap.put(oldPs.Employee__c, oldPs);
                }
            }

            // 4d. Fetch any settled releases from prior periods assigned to or pending settlement in this period
            Map<Id, Decimal> pendingHeldReleaseMap = new Map<Id, Decimal>();
            List<Monthly_Payslip__c> settledPriorSlipsToUpdate = new List<Monthly_Payslip__c>();

            for (Monthly_Payslip__c priorHold : [
                SELECT Id, Employee__c, Hold_Salary__c, Released_Amount__c, Retained_Amount__c, 
                       Settlement_Remarks__c, Settlement_Period__c, Settlement_Status__c
                FROM Monthly_Payslip__c
                WHERE Employee__c IN :contactIds
                  AND Payroll_Period__c != :periodId
                  AND Released_Amount__c > 0
                  AND (Settlement_Status__c = 'Settled' OR Settlement_Status__c = 'Fully Released')
                  AND (Settlement_Period__c = :periodId OR Settlement_Period__c = null)
            ]) {
                Decimal relAmt = priorHold.Released_Amount__c;
                Decimal curRel = pendingHeldReleaseMap.containsKey(priorHold.Employee__c) ? pendingHeldReleaseMap.get(priorHold.Employee__c) : 0;
                pendingHeldReleaseMap.put(priorHold.Employee__c, curRel + relAmt);

                if (priorHold.Settlement_Period__c == null) {
                    priorHold.Settlement_Period__c = periodId;
                    settledPriorSlipsToUpdate.add(priorHold);
                }
            }

            // 4e. Fetch period-specific Ad-Hoc Bonuses & Reimbursements (Module 5)
            Map<Id, Decimal> adhocBonusMap = new Map<Id, Decimal>();
            Map<Id, Decimal> adhocReimbMap = new Map<Id, Decimal>();
            Map<Id, List<String>> adhocRemarksListMap = new Map<Id, List<String>>();
            for (Payroll_Adhoc_Adjustment__c adj : [
                SELECT Employee__c, Adjustment_Type__c, Amount__c, Remarks__c
                FROM Payroll_Adhoc_Adjustment__c
                WHERE Payroll_Period__c = :periodId AND Employee__c IN :contactIds
                ORDER BY CreatedDate ASC
            ]) {
                Decimal amt = adj.Amount__c != null ? adj.Amount__c : 0;
                if (amt <= 0) continue;
                if (adj.Adjustment_Type__c == 'Expense Reimbursement') {
                    adhocReimbMap.put(adj.Employee__c, (adhocReimbMap.containsKey(adj.Employee__c) ? adhocReimbMap.get(adj.Employee__c) : 0) + amt);
                } else {
                    adhocBonusMap.put(adj.Employee__c, (adhocBonusMap.containsKey(adj.Employee__c) ? adhocBonusMap.get(adj.Employee__c) : 0) + amt);
                }
                if (!adhocRemarksListMap.containsKey(adj.Employee__c)) {
                    adhocRemarksListMap.put(adj.Employee__c, new List<String>());
                }
                String labelPart = adj.Adjustment_Type__c + ' ₹' + amt.setScale(2).toPlainString();
                if (String.isNotBlank(adj.Remarks__c)) labelPart += ' (' + adj.Remarks__c + ')';
                adhocRemarksListMap.get(adj.Employee__c).add(labelPart);
            }

            // 5. Generate Payslips
            List<Monthly_Payslip__c> payslips = new List<Monthly_Payslip__c>();
            List<Salary_Details__c> salariesToUpdate = new List<Salary_Details__c>();

            for(EmployeeRef empRef : employeeRefs) {
                if(!salaryMap.containsKey(empRef.contactId)) continue;
                
                Salary_Details__c salary = salaryMap.get(empRef.contactId);
                Contact conSnapshot = contactMap.get(empRef.contactId);

                // Exclude Interns (Intern-Stipend / Unpaid Intern) from regular CTC Payroll Run
                if (conSnapshot != null && (
                    conSnapshot.Employee_Category__c == 'Intern-Stipend' ||
                    conSnapshot.Employee_Category__c == 'Unpaid Intern'
                )) {
                    continue;
                }
                
                // Worked Days = Total Days - LOP Days
                Double lopForEmployee = 0;
                if(lopDaysMap.containsKey(empRef.contactId)) lopForEmployee += lopDaysMap.get(empRef.contactId); // From Leave Request
                if(lopDaysMap.containsKey(empRef.userId)) lopForEmployee += lopDaysMap.get(empRef.userId); // From Attendance
                
                Double workedDays = totalDaysInMonth - lopForEmployee;
                if(workedDays < 0) workedDays = 0;
                
                Decimal loanDeduction = loanDeductionMap.containsKey(empRef.contactId) ? loanDeductionMap.get(empRef.contactId) : 0;
                Tax_Declaration__c td = taxMap.containsKey(empRef.userId) ? taxMap.get(empRef.userId) : null;

                // Holiday Pay Calculation
                Decimal compOffDays = 0;
                if (compOffDaysMap.containsKey(empRef.userId)) compOffDays += compOffDaysMap.get(empRef.userId);
                if (empRef.contactId != null && compOffDaysMap.containsKey(empRef.contactId)) compOffDays += compOffDaysMap.get(empRef.contactId);
                Decimal monthlyGross = (salary.Gross_Salary__c != null ? salary.Gross_Salary__c : 0) / 12;
                Decimal dailyRate = (totalDaysInMonth > 0) ? (monthlyGross / totalDaysInMonth) : 0;
                Decimal holidayPay = (dailyRate * compOffDays).setScale(2);

                // Salary Arrears Engine Calculation (prevents double-counting across consecutive periods!)
                Decimal arrearsAmount = 0;
                List<String> arrearsRemarkParts = new List<String>();

                Date settledThroughStart = null;
                if (salary.Arrears_Settled_Through_Period__c != null &&
                    salary.Arrears_Settled_Through_Period__c != periodId &&
                    salary.Arrears_Settled_Through_Period__r != null &&
                    salary.Arrears_Settled_Through_Period__r.Year__c != null &&
                    String.isNotBlank(salary.Arrears_Settled_Through_Period__r.Month__c)) {
                    Integer sMonth = getMonthNumber(salary.Arrears_Settled_Through_Period__r.Month__c);
                    Integer sYear = (Integer)salary.Arrears_Settled_Through_Period__r.Year__c;
                    settledThroughStart = Date.newInstance(sYear, sMonth, 1);
                }

                if (salary.Effective_From_Date__c != null && salary.Effective_From_Date__c < startDate) {
                    Date effectiveMonthStart = Date.newInstance(salary.Effective_From_Date__c.year(), salary.Effective_From_Date__c.month(), 1);
                    if (settledThroughStart != null && settledThroughStart > effectiveMonthStart) {
                        effectiveMonthStart = settledThroughStart;
                    }
                    
                    if (effectiveMonthStart < startDate && pastPayslipsMap.containsKey(empRef.contactId)) {
                        for (Monthly_Payslip__c pastPs : pastPayslipsMap.get(empRef.contactId)) {
                            Integer pastMonth = getMonthNumber(pastPs.Payroll_Period__r.Month__c);
                            Integer pastYear = (Integer)pastPs.Payroll_Period__r.Year__c;
                            Date pastPeriodStart = Date.newInstance(pastYear, pastMonth, 1);

                            // If past period is between effectiveMonthStart (post-last-settlement) and current period start
                            if (pastPeriodStart >= effectiveMonthStart && pastPeriodStart < startDate) {
                                Decimal pastStdGross = pastPs.Standard_Gross_Salary__c != null ? pastPs.Standard_Gross_Salary__c : 0;
                                if (monthlyGross > pastStdGross) {
                                    Decimal diff = monthlyGross - pastStdGross;
                                    Decimal pastRatio = (pastPs.Total_Days_in_Month__c > 0 && pastPs.Worked_Days__c != null) 
                                        ? (pastPs.Worked_Days__c / pastPs.Total_Days_in_Month__c) 
                                        : 1.0;
                                    Decimal monthArrear = (diff * pastRatio).setScale(2);
                                    arrearsAmount += monthArrear;
                                    arrearsRemarkParts.add(pastPs.Payroll_Period__r.Month__c + ' ' + pastYear + ' (₹' + monthArrear + ')');
                                }
                            }
                        }
                    }

                    if (arrearsAmount > 0 && salary.Arrears_Settled_Through_Period__c != periodId) {
                        salary.Arrears_Settled_Through_Period__c = periodId;
                        salariesToUpdate.add(salary);
                    }
                }

                String arrearsRemarks = (!arrearsRemarkParts.isEmpty()) ? 'Arrears: ' + String.join(arrearsRemarkParts, ', ') : null;
                
                Decimal cumTds = cumulativeTdsMap.containsKey(empRef.contactId) ? cumulativeTdsMap.get(empRef.contactId) : 0;
                Decimal adhocBonus = adhocBonusMap.containsKey(empRef.contactId) ? adhocBonusMap.get(empRef.contactId) : 0;
                Decimal adhocReimb = adhocReimbMap.containsKey(empRef.contactId) ? adhocReimbMap.get(empRef.contactId) : 0;
                String adhocRemarks = adhocRemarksListMap.containsKey(empRef.contactId) ? String.join(adhocRemarksListMap.get(empRef.contactId), '; ') : null;
                if (adhocRemarks != null && adhocRemarks.length() > 255) adhocRemarks = adhocRemarks.substring(0, 252) + '...';

                // Variable Pay Schedule, Approval & Eligibility Check (PAY-21 to PAY-24)
                Decimal workedRatioForVar = (totalDaysInMonth > 0) ? (Decimal.valueOf(workedDays) / Decimal.valueOf(totalDaysInMonth)) : 0;
                Decimal resolvedVariablePay = 0;
                if (varPayoutByEmp.containsKey(empRef.contactId)) {
                    Payroll_Variable_Payout__c vp = varPayoutByEmp.get(empRef.contactId);
                    if (vp.Approval_Status__c == 'Approved' || vp.Approval_Status__c == 'Paid') {
                        resolvedVariablePay = vp.Approved_Amount__c != null ? vp.Approved_Amount__c.setScale(2) : 0;
                    }
                } else {
                    String varFreq = String.isNotBlank(salary.Variable_Pay_Frequency__c) ? salary.Variable_Pay_Frequency__c : 'Monthly';
                    PayrollVariablePayService.EligibilityEvaluation elig = PayrollVariablePayService.evaluateEligibility(
                        conSnapshot, matEmpIds.contains(empRef.contactId), Decimal.valueOf(lopForEmployee)
                    );
                    if (elig.isEligible && varFreq == 'Monthly' && salary.Variable_Pay__c != null && salary.Variable_Pay__c > 0) {
                        resolvedVariablePay = (salary.Variable_Pay__c / 12 * workedRatioForVar).setScale(2);
                    }
                }

                Monthly_Payslip__c ps = calculateSalary(empRef.contactId, salary, conSnapshot, periodId, workedDays, totalDaysInMonth, loanDeduction, td, financialYear, holidayPay, compOffDays, arrearsAmount, arrearsRemarks, monthNum, yearNum, cumTds, adhocBonus, adhocReimb, adhocRemarks, resolvedVariablePay);
                
                // Add any held salary release from prior period (e.g. September release credited in October)
                Decimal heldRelease = pendingHeldReleaseMap.containsKey(empRef.contactId) ? pendingHeldReleaseMap.get(empRef.contactId) : 0;
                ps.Held_Salary_Release__c = heldRelease;

                // Preserve hold if this employee was already marked held (full or partial) in this period
                if (existingHoldsMap.containsKey(empRef.contactId)) {
                    Monthly_Payslip__c oldHold = existingHoldsMap.get(empRef.contactId);
                    if (oldHold.Is_Salary_Held__c == true) {
                        ps.Is_Salary_Held__c = true;
                        ps.Hold_Reason__c = oldHold.Hold_Reason__c;
                        ps.Hold_Date__c = oldHold.Hold_Date__c;
                        ps.Release_Status__c = 'Held';
                    }
                    if (oldHold.Is_Partial_Hold__c == true || (oldHold.Hold_Salary__c != null && oldHold.Hold_Salary__c > 0)) {
                        ps.Is_Partial_Hold__c = true;
                        ps.Hold_Salary__c = oldHold.Hold_Salary__c;
                        ps.Hold_Reason__c = oldHold.Hold_Reason__c;
                        ps.Hold_Date__c = oldHold.Hold_Date__c;
                        ps.Settlement_Status__c = oldHold.Settlement_Status__c;
                        ps.Released_Amount__c = oldHold.Released_Amount__c;
                        ps.Retained_Amount__c = oldHold.Retained_Amount__c;
                        ps.Settlement_Remarks__c = oldHold.Settlement_Remarks__c;
                        ps.Settlement_Period__c = oldHold.Settlement_Period__c;
                        ps.Settlement_Date__c = oldHold.Settlement_Date__c;
                    }
                }

                // Recalculate Total Deductions and Net Payable with Hold Salary, Held Salary Release & Reimbursements
                Decimal thisHold = (ps.Hold_Salary__c != null) ? ps.Hold_Salary__c : 0;
                ps.Total_Deductions__c = ps.EPF_Employee__c + ps.ESI_Employee__c + ps.Professional_Tax__c + ps.TDS__c + ps.LWF__c + ps.Loan_Advance__c + thisHold;
                ps.Net_Payable__c = (ps.Actual_Gross_Salary__c - ps.Total_Deductions__c) + computeNetAdditions(ps);

                payslips.add(ps);
            }

            if(!payslips.isEmpty()) {
                // Delete existing payslips for these employees in this period to prevent duplicates
                delete [SELECT Id FROM Monthly_Payslip__c WHERE Payroll_Period__c = :periodId AND Employee__c IN :contactIds];
                
                insert payslips;

                if (!settledPriorSlipsToUpdate.isEmpty()) {
                    update settledPriorSlipsToUpdate;
                }
                result.processedCount = payslips.size();
                period.Status__c = 'Under Review';
                update period;
                
                if (!loansToUpdate.isEmpty()) {
                    update loansToUpdate;
                }

                // Update processed comp off requests as encashed
                List<CompOff_Request__c> compOffsToUpdate = new List<CompOff_Request__c>();
                Set<Id> encashedIds = new Set<Id>();
                for (EmployeeRef empRef : employeeRefs) {
                    if (employeeCompOffsMap.containsKey(empRef.userId)) {
                        for (CompOff_Request__c co : employeeCompOffsMap.get(empRef.userId)) {
                            if (encashedIds.add(co.Id)) {
                                co.Is_Encashed_Paid__c = true;
                                co.Payroll_Period__c = periodId;
                                compOffsToUpdate.add(co);
                            }
                        }
                    }
                    if (empRef.contactId != null && employeeCompOffsMap.containsKey(empRef.contactId)) {
                        for (CompOff_Request__c co : employeeCompOffsMap.get(empRef.contactId)) {
                            if (encashedIds.add(co.Id)) {
                                co.Is_Encashed_Paid__c = true;
                                co.Payroll_Period__c = periodId;
                                compOffsToUpdate.add(co);
                            }
                        }
                    }
                }
                if (!compOffsToUpdate.isEmpty()) {
                    update compOffsToUpdate;
                }

                // Update salary details arrears settled field
                if (!salariesToUpdate.isEmpty()) {
                    update salariesToUpdate;
                }
            }

        } catch (Exception e) {
            result.success = false;
            result.message = e.getMessage() + ' at line ' + e.getLineNumber();
        } finally {
            PayrollCalculationService.stopBatchCache();
        }

        return result;
    }

    private static Monthly_Payslip__c calculateSalary(
        Id employeeContactId, 
        Salary_Details__c sd, 
        Contact con, 
        Id periodId, 
        Double workedDays, 
        Integer totalDays, 
        Decimal loanDeduction, 
        Tax_Declaration__c td, 
        String financialYear,
        Decimal holidayPay,
        Decimal compOffDays,
        Decimal arrearsAmount,
        String arrearsRemarks,
        Integer monthNum,
        Integer yearNum,
        Decimal cumulativeTdsPaid,
        Decimal adhocBonus,
        Decimal adhocReimb,
        String adhocRemarks,
        Decimal resolvedVariablePay
    ) {
        Monthly_Payslip__c ps = new Monthly_Payslip__c();
        ps.Employee__c = employeeContactId;
        ps.Payroll_Period__c = periodId;
        ps.Worked_Days__c = workedDays;
        ps.Total_Days_in_Month__c = totalDays;
        ps.LOP_Days__c = Math.max(0, totalDays - workedDays);
        ps.Holiday_Pay__c = holidayPay != null ? holidayPay : 0;
        ps.Comp_Off_Days_Paid__c = compOffDays != null ? compOffDays : 0;
        ps.Arrears_Amount__c = arrearsAmount != null ? arrearsAmount : 0;
        ps.Arrears_Remarks__c = arrearsRemarks;
        ps.Adhoc_Bonus_Amount__c = adhocBonus != null ? adhocBonus : 0;
        ps.Reimbursement_Amount__c = adhocReimb != null ? adhocReimb : 0;
        ps.Adhoc_Adjustment_Remarks__c = adhocRemarks;

        if (con != null) {
            ps.Gender__c = con.Gender__c;
            ps.Department__c = con.User_Department__c;
            ps.Designation__c = con.User_Designation__c;
            ps.DOJ__c = con.Date_of_Joining__c;
        }
        
        // Fixed Annual Fields
        Decimal annualBasic = sd.Basic_Pay_PF_Retirement_Benefits__c != null ? sd.Basic_Pay_PF_Retirement_Benefits__c : 0;
        Decimal annualHRA = sd.House_Rent_Allowance_HRA__c != null ? sd.House_Rent_Allowance_HRA__c : 0;
        Decimal annualBucket = sd.Bucket_Allowances__c != null ? sd.Bucket_Allowances__c : 0;
        Decimal annualConveyance = sd.Other_Allowances_Total__c != null ? sd.Other_Allowances_Total__c : 0;
        Decimal annualGross = sd.Gross_Salary__c != null ? sd.Gross_Salary__c : (annualBasic + annualHRA + annualBucket + annualConveyance);

        // Convert to Monthly Standard
        Decimal monthlyBasic = annualBasic / 12;
        Decimal monthlyHRA = annualHRA / 12;
        Decimal monthlyBucket = annualBucket / 12;
        Decimal monthlyConveyance = annualConveyance / 12;
        Decimal monthlyGross = annualGross / 12;

        ps.Standard_Gross_Salary__c = monthlyGross;

        // Pro-rata based on worked days
        Decimal workedRatio = (totalDays > 0) ? (Decimal.valueOf(workedDays) / Decimal.valueOf(totalDays)) : 0;
        
        ps.Basic_Pay__c = (monthlyBasic * workedRatio).setScale(2);
        ps.HRA__c = (monthlyHRA * workedRatio).setScale(2);
        ps.Bucket_Allowance__c = (monthlyBucket * workedRatio).setScale(2);
        ps.Conveyance_Allowance__c = (monthlyConveyance * workedRatio).setScale(2);
        ps.Variable_Pay_Earned__c = resolvedVariablePay != null ? resolvedVariablePay.setScale(2) : 0;

        // Actual Gross Salary = Standard Monthly Allowances (pro-rated) + Variable + Holiday Pay + Arrears + Taxable Ad-Hoc Bonus
        ps.Actual_Gross_Salary__c = (
            ps.Basic_Pay__c + ps.HRA__c + ps.Bucket_Allowance__c + ps.Conveyance_Allowance__c + 
            ps.Variable_Pay_Earned__c + ps.Holiday_Pay__c + ps.Arrears_Amount__c + ps.Adhoc_Bonus_Amount__c
        ).setScale(2);
        
        // Employee Deductions (Refactored to use Metadata Engine)
        if (String.isBlank(financialYear)) {
            financialYear = PayrollCalculationService.getCurrentFinancialYear();
        }
        String employeePtState = (con != null && String.isNotBlank(con.Professional_Tax_State__c)) 
            ? con.Professional_Tax_State__c 
            : (con != null && String.isNotBlank(con.Work_Location__c) && (con.Work_Location__c.containsIgnoreCase('Chennai') || con.Work_Location__c.containsIgnoreCase('Salem')) ? 'Tamil Nadu' : 'Tamil Nadu');

        PayrollCalculationService.DeductionResult calc = PayrollCalculationService.calculateDeductionsForAmount(
            ps.Basic_Pay__c,            // Basic Pay for PF wage ceiling comparison
            ps.Actual_Gross_Salary__c,  // Actual pro-rated gross + holiday pay + arrears + taxable bonus + variable pay (for ESI)
            monthlyGross,               // Standard monthly gross (for PT slab lookup)
            annualGross + ps.Adhoc_Bonus_Amount__c + ps.Variable_Pay_Earned__c,
            employeePtState, 
            td != null ? td.Tax_Regime__c : (con != null ? con.Tax_Regime__c : 'New Regime'), 
            financialYear,
            td,
            monthNum,
            yearNum,
            cumulativeTdsPaid
        );

        ps.EPF_Employee__c = calc.pfEmployee;
        ps.ESI_Employee__c = calc.esiEmployee;
        ps.Professional_Tax__c = calc.pt;
        ps.TDS__c = calc.tds != null ? calc.tds : 0;
        ps.LWF__c = 0; 
        ps.Loan_Advance__c = loanDeduction;
        ps.Hold_Salary__c = 0;
        ps.Held_Salary_Release__c = 0;
        ps.Is_Partial_Hold__c = false;
        ps.Settlement_Status__c = null;

        ps.Total_Deductions__c = ps.EPF_Employee__c + ps.ESI_Employee__c + ps.Professional_Tax__c + ps.TDS__c + ps.LWF__c + ps.Loan_Advance__c + ps.Hold_Salary__c;
        ps.Net_Payable__c = (ps.Actual_Gross_Salary__c - ps.Total_Deductions__c) + computeNetAdditions(ps);

        // Employer Costs (CTC Components) - Dynamically calculated from statutory config
        Date periodEnd = (yearNum != null && monthNum != null)
            ? Date.newInstance(yearNum, monthNum, Date.daysInMonth(yearNum, monthNum))
            : Date.today();
        PayrollCalculationService.StatutoryEffectiveProfile effStat = PayrollCalculationService.getStatutoryProfileForPeriod(monthNum, yearNum, financialYear);
        Decimal epsRateVal = (effStat != null && effStat.pfEmployerEpsRate != null) ? effStat.pfEmployerEpsRate : 8.33;
        PayrollCalculationService.EpsEvaluationResult epsEval = PayrollCalculationService.evaluateEpsStatus(
            con, monthlyBasic, calc.pfWageCeiling, periodEnd
        );
        PayrollCalculationService.applyEmployerPfSplit(calc, calc.pfBaseForAdmin, epsRateVal, epsEval.isExcluded);

        ps.EPS_Excluded__c = (calc.isEpsExcluded == true);
        ps.Employer_EPF_Contribution__c = calc.pfEmployerEpf != null ? calc.pfEmployerEpf : 0;
        ps.Employer_EPS_Contribution__c = calc.pfEmployerEps != null ? calc.pfEmployerEps : 0;

        ps.ESI_Employer_Contribution__c = calc.esiEmployer;
        Decimal pfCeiling = (calc.pfWageCeiling != null && calc.pfWageCeiling > 0) ? calc.pfWageCeiling : 15000;
        Decimal pfBaseForAdmin = Math.min(ps.Basic_Pay__c != null ? ps.Basic_Pay__c : 0, pfCeiling);
        Decimal adminRate = (calc.pfAdminRate != null) ? calc.pfAdminRate : 0.005;
        Decimal edliRate = (calc.pfDliRate != null) ? calc.pfDliRate : 0.005;
        ps.PF_Admin_Charges__c = (pfBaseForAdmin * adminRate).setScale(2);
        ps.EDLI_Charges__c = (pfBaseForAdmin * edliRate).setScale(2);
        ps.CTC__c = ps.Actual_Gross_Salary__c + calc.pfEmployer + ps.ESI_Employer_Contribution__c;

        ps.Is_Salary_Held__c = false;
        ps.Release_Status__c = 'Under Review';

        return ps;
    }

    /**
     * @description Generates bank bulk disbursement batch file payload for HR/Finance.
     */
    @AuraEnabled(cacheable=false)
    public static BankDisbursementPayload generateBankDisbursementData(Id periodId, String bankFormat) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null) {
            throw new AuraHandledException('Payroll Period ID is required.');
        }
        if (String.isBlank(bankFormat)) {
            bankFormat = 'EXCEL_REGISTER';
        }

        Payroll_Period__c period = [SELECT Id, Name, Month__c, Year__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Name, Net_Payable__c, Actual_Gross_Salary__c, Employee__c,
                   Employee__r.FirstName, Employee__r.LastName, Employee__r.Name, 
                   Employee__r.Employee_Id__c, Employee__r.Email, Employee__r.MobilePhone, Employee__r.Phone
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId AND Net_Payable__c > 0 AND Is_Salary_Held__c != true
            ORDER BY Employee__r.Name ASC
        ];

        Set<Id> contactIds = new Set<Id>();
        for (Monthly_Payslip__c ps : payslips) contactIds.add(ps.Employee__c);

        Map<Id, Bank_Details__c> bankMap = new Map<Id, Bank_Details__c>();
        for (Bank_Details__c bd : [
            SELECT Contact__c, Account_Number__c, IFSC_Code__c, Bank_Name__c, Branch_Name__c 
            FROM Bank_Details__c 
            WHERE Contact__c IN :contactIds AND Status__c = 'Active'
            ORDER BY Primary_Account__c ASC, LastModifiedDate ASC
        ]) {
            bankMap.put(bd.Contact__c, bd);
        }

        String fileContent = '';
        String fileExt = 'csv';
        String mimeType = 'text/csv';
        Decimal totalAmount = 0;
        Integer count = 0;
        String narration = 'SALARY ' + (period.Month__c != null ? period.Month__c.toUpperCase() : '') + ' ' + (period.Year__c != null ? String.valueOf(period.Year__c) : '');

        if (bankFormat == 'EXCEL_REGISTER') {
            fileExt = 'xls';
            mimeType = 'application/vnd.ms-excel';

            fileContent = '<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel" xmlns="http://www.w3.org/TR/REC-html40">\n' +
                '<head>\n<meta http-equiv="Content-Type" content="text/html; charset=UTF-8">\n' +
                '<!--[if gte mso 9]><xml><x:ExcelWorkbook><x:ExcelWorksheets><x:ExcelWorksheet><x:Name>Bank Disbursement</x:Name><x:WorksheetOptions><x:DisplayGridlines/></x:WorksheetOptions></x:ExcelWorksheet></x:ExcelWorksheets></x:ExcelWorkbook></xml><![endif]-->\n' +
                '<style>\n' +
                '  body { font-family: "Calibri", "Segoe UI", Arial, sans-serif; }\n' +
                '  table { border-collapse: collapse; }\n' +
                '  th, td { border: 1px solid #cbd5e1; padding: 7px 12px; font-size: 10pt; }\n' +
                '  .title-bar { background-color: #0f172a; color: #ffffff; font-size: 14pt; font-weight: bold; text-align: left; padding: 12px; }\n' +
                '  .meta-bar { background-color: #f1f5f9; color: #1e293b; font-size: 10pt; font-weight: bold; padding: 8px 12px; }\n' +
                '  .th-header { background-color: #1e3a8a; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; padding: 9px; }\n' +
                '  .row-even { background-color: #ffffff; }\n' +
                '  .row-odd  { background-color: #f8fafc; }\n' +
                '  .text-left { text-align: left; }\n' +
                '  .text-center { text-align: center; }\n' +
                '  .text-str { mso-number-format: "\\@"; text-align: center; }\n' +
                '  .text-num { text-align: right; mso-number-format: "#,##0.00"; font-weight: 600; }\n' +
                '  .tot-row { background-color: #e2e8f0; font-weight: bold; font-size: 11pt; border-top: 2px solid #0f172a; border-bottom: 2px solid #0f172a; }\n' +
                '  .tot-net { text-align: right; background-color: #ede9fe; color: #4c1d95; font-size: 11.5pt; font-weight: bold; mso-number-format: "#,##0.00"; }\n' +
                '</style>\n</head>\n<body>\n' +
                '<table>\n' +
                '<tr><td colspan="9" class="title-bar">QUADROBAY TECHNOLOGIES - BANK SALARY DISBURSEMENT SCHEDULE</td></tr>\n' +
                '<tr><td colspan="9" class="meta-bar">Payroll Period: ' + period.Name + ' &nbsp;|&nbsp; Payment Type: NEFT / Direct Bank Transfer &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
                '<tr><td colspan="9" style="height: 10px; background-color: #ffffff; border: none;"></td></tr>\n' +
                '<tr>\n' +
                '<th class="th-header" style="width: 60px;">Sr No</th>\n' +
                '<th class="th-header" style="width: 100px;">Employee ID</th>\n' +
                '<th class="th-header" style="width: 200px;">Beneficiary Name</th>\n' +
                '<th class="th-header" style="width: 180px;">Bank Name</th>\n' +
                '<th class="th-header" style="width: 180px;">Beneficiary Account No</th>\n' +
                '<th class="th-header" style="width: 130px;">IFSC Code</th>\n' +
                '<th class="th-header" style="width: 150px;">Net Payable Amount (₹)</th>\n' +
                '<th class="th-header" style="width: 100px;">Payment Mode</th>\n' +
                '<th class="th-header" style="width: 200px;">Narration / Purpose</th>\n' +
                '</tr>\n';

            Integer sr = 1;
            for (Monthly_Payslip__c ps : payslips) {
                Bank_Details__c bd = bankMap.get(ps.Employee__c);
                String accNum = bd != null && bd.Account_Number__c != null ? bd.Account_Number__c : '';
                String ifsc = bd != null && bd.IFSC_Code__c != null ? bd.IFSC_Code__c : '';
                String bName = bd != null && bd.Bank_Name__c != null ? bd.Bank_Name__c : 'N/A';
                String empName = (ps.Employee__r != null && ps.Employee__r.Name != null) ? ps.Employee__r.Name : '';
                String empCode = (ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null) ? ps.Employee__r.Employee_Id__c : '';
                Decimal amt = ps.Net_Payable__c != null ? ps.Net_Payable__c : 0;
                totalAmount += amt;
                count++;

                String rowClass = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
                fileContent += '<tr class="' + rowClass + '">\n' +
                    '<td class="text-center">' + sr + '</td>\n' +
                    '<td class="text-str">' + empCode + '</td>\n' +
                    '<td class="text-left"><strong>' + empName + '</strong></td>\n' +
                    '<td class="text-left">' + bName + '</td>\n' +
                    '<td class="text-str">' + accNum + '</td>\n' +
                    '<td class="text-str">' + ifsc + '</td>\n' +
                    '<td class="text-num">' + amt.setScale(2).toPlainString() + '</td>\n' +
                    '<td class="text-center">NEFT</td>\n' +
                    '<td class="text-left">' + narration + '</td>\n' +
                    '</tr>\n';
                sr++;
            }

            fileContent += '<tr class="tot-row">\n' +
                '<td class="text-center"><strong>TOTALS</strong></td>\n' +
                '<td class="text-center"></td>\n' +
                '<td class="text-left"><strong>Total Employees: ' + count + '</strong></td>\n' +
                '<td colspan="3" class="text-center"></td>\n' +
                '<td class="tot-net">₹' + totalAmount.setScale(2).toPlainString() + '</td>\n' +
                '<td colspan="2" class="text-center"></td>\n' +
                '</tr>\n' +
                '</table>\n</body>\n</html>';

        } else if (bankFormat == 'HDFC_CMS') {
            fileContent += 'Transaction Type,Beneficiary Code,Beneficiary Account Number,Instrument Amount,Beneficiary Name,Beneficiary Bank,Drawee Location,Print Location,Beneficiary Email,Beneficiary Mobile,Payment Details 1,Payment Details 2\n';
            for (Monthly_Payslip__c ps : payslips) {
                Bank_Details__c bd = bankMap.get(ps.Employee__c);
                String accNum = bd != null && bd.Account_Number__c != null ? bd.Account_Number__c : '';
                String bName = bd != null && bd.Bank_Name__c != null ? bd.Bank_Name__c.escapeCsv() : '';
                String empName = (ps.Employee__r != null && ps.Employee__r.Name != null) ? ps.Employee__r.Name.escapeCsv() : '';
                String empCode = (ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null) ? ps.Employee__r.Employee_Id__c : '';
                String email = (ps.Employee__r != null && ps.Employee__r.Email != null) ? ps.Employee__r.Email : '';
                String phone = (ps.Employee__r != null && ps.Employee__r.MobilePhone != null) ? ps.Employee__r.MobilePhone : '';
                Decimal amt = ps.Net_Payable__c != null ? ps.Net_Payable__c : 0;
                totalAmount += amt;
                count++;

                fileContent += 'NEFT,' + empCode + ',"' + accNum + '",' + amt.setScale(2) + ',"' + empName + '","' + bName + '",,,"' + email + '","' + phone + '","' + narration + '",\n';
            }
        } else if (bankFormat == 'ICICI_EAZYPAY') {
            fileContent += 'Payment Indicator,Debit Account No,Beneficiary Account No,Beneficiary Name,Amount,Beneficiary Bank,Beneficiary IFSC,Customer Reference,Remarks\n';
            for (Monthly_Payslip__c ps : payslips) {
                Bank_Details__c bd = bankMap.get(ps.Employee__c);
                String accNum = bd != null && bd.Account_Number__c != null ? bd.Account_Number__c : '';
                String ifsc = bd != null && bd.IFSC_Code__c != null ? bd.IFSC_Code__c : '';
                String bName = bd != null && bd.Bank_Name__c != null ? bd.Bank_Name__c.escapeCsv() : '';
                String empName = (ps.Employee__r != null && ps.Employee__r.Name != null) ? ps.Employee__r.Name.escapeCsv() : '';
                String empCode = (ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null) ? ps.Employee__r.Employee_Id__c : '';
                Decimal amt = ps.Net_Payable__c != null ? ps.Net_Payable__c : 0;
                totalAmount += amt;
                count++;

                fileContent += 'NFT,,"' + accNum + '","' + empName + '",' + amt.setScale(2) + ',"' + bName + '","' + ifsc + '","' + empCode + '","' + narration + '"\n';
            }
        } else {
            // GENERIC_NEFT format with UTF-8 BOM
            fileContent = '\uFEFFSr No,Employee ID,Employee Name,Bank Name,Bank Account Number,IFSC Code,Net Payable Amount,Payment Type,Narration\n';
            Integer sr = 1;
            for (Monthly_Payslip__c ps : payslips) {
                Bank_Details__c bd = bankMap.get(ps.Employee__c);
                String accNum = bd != null && bd.Account_Number__c != null ? bd.Account_Number__c : '';
                String ifsc = bd != null && bd.IFSC_Code__c != null ? bd.IFSC_Code__c : '';
                String bName = bd != null && bd.Bank_Name__c != null ? bd.Bank_Name__c.escapeCsv() : '';
                String empName = (ps.Employee__r != null && ps.Employee__r.Name != null) ? ps.Employee__r.Name.escapeCsv() : '';
                String empCode = (ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null) ? ps.Employee__r.Employee_Id__c : '';
                Decimal amt = ps.Net_Payable__c != null ? ps.Net_Payable__c : 0;
                totalAmount += amt;
                count++;

                fileContent += sr + ',"' + empCode + '","' + empName + '","' + bName + '","' + accNum + '","' + ifsc + '",' + amt.setScale(2) + ',NEFT,"' + narration + '"\n';
                sr++;
            }
        }

        BankDisbursementPayload payload = new BankDisbursementPayload();
        String cleanPeriodName = period.Name.replaceAll('[^a-zA-Z0-9]', '_');
        payload.fileName = (bankFormat == 'EXCEL_REGISTER' ? 'Bank_Disbursement_Schedule_' : 'Bank_Disbursement_' + bankFormat + '_') + cleanPeriodName + '.' + fileExt;
        payload.fileContentBase64 = EncodingUtil.base64Encode(Blob.valueOf(fileContent));
        payload.fileType = mimeType;
        payload.recordCount = count;
        payload.totalAmount = totalAmount.setScale(2);

        // Save as ContentVersion attached to Payroll Period for audit trail and standard LWS download
        ContentVersion cv = new ContentVersion();
        cv.Title = payload.fileName.replace('.' + fileExt, '');
        cv.PathOnClient = payload.fileName;
        cv.VersionData = Blob.valueOf(fileContent);
        cv.FirstPublishLocationId = periodId;
        cv.IsMajorVersion = true;
        insert cv;

        ContentVersion insertedCv = [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1];
        payload.contentVersionId = insertedCv.Id;
        payload.contentDocumentId = insertedCv.ContentDocumentId;
        payload.downloadUrl = '/sfc/servlet.shepherd/version/download/' + insertedCv.Id;

        return payload;
    }

    /**
     * @description Generates a comprehensive, professional Payroll Register and Summary spreadsheet (Excel .xls)
     * with corporate banners, themed category header colors, standard CTC structure, actual pro-rated earnings,
     * statutory employer contributions, itemized deductions, hold salary, net pay, and an exact totals row.
     */
    @AuraEnabled(cacheable=false)
    public static BankDisbursementPayload generatePayrollRegisterData(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null) {
            throw new AuraHandledException('Payroll Period ID is required.');
        }

        Payroll_Period__c period = [
            SELECT Id, Name, Month__c, Year__c, Status__c 
            FROM Payroll_Period__c 
            WHERE Id = :periodId 
            LIMIT 1
        ];

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Name, Employee__c,
                   Employee__r.Name, Employee__r.FirstName, Employee__r.LastName,
                   Employee__r.Employee_Id__c, Employee__r.GenderIdentity,
                   Employee__r.User_Department__c, Employee__r.User_Designation__c,
                   Employee__r.PAN_Number__c, Employee__r.UAN_Number__c, Employee__r.ESIC_Number__c,
                   Employee__r.Date_of_joining__c, Employee__r.Work_Location__c,
                   Total_Days_in_Month__c, Worked_Days__c, LOP_Days__c,
                   Standard_Gross_Salary__c, Actual_Gross_Salary__c,
                   Basic_Pay__c, HRA__c, Conveyance_Allowance__c, Bucket_Allowance__c, Variable_Pay_Earned__c,
                   Holiday_Pay__c, Comp_Off_Days_Paid__c, Arrears_Amount__c, Arrears_Remarks__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                   EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Is_Salary_Held__c, Is_Partial_Hold__c, Hold_Reason__c, Release_Status__c,
                   Held_Salary_Release__c, Released_Amount__c, Retained_Amount__c, Settlement_Status__c, Settlement_Remarks__c,
                   PF_Admin_Charges__c, EDLI_Charges__c,
                   Total_Deductions__c, Net_Payable__c, CTC__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId
            ORDER BY Employee__r.Name ASC
        ];

        Set<Id> empIds = new Set<Id>();
        for (Monthly_Payslip__c ps : payslips) empIds.add(ps.Employee__c);

        Map<Id, Bank_Details__c> bankMap = new Map<Id, Bank_Details__c>();
        for (Bank_Details__c bd : [
            SELECT Contact__c, Account_Number__c, IFSC_Code__c, Bank_Name__c 
            FROM Bank_Details__c 
            WHERE Contact__c IN :empIds AND Status__c = 'Active'
            ORDER BY Primary_Account__c ASC, LastModifiedDate ASC
        ]) {
            bankMap.put(bd.Contact__c, bd);
        }

        Map<Id, Salary_Details__c> salaryMap = new Map<Id, Salary_Details__c>();
        for (Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c,
                   House_Rent_Allowance_HRA__c, Bucket_Allowances__c, Other_Allowances_Total__c,
                   Variable_Pay__c
            FROM Salary_Details__c 
            WHERE Contact__c IN :empIds AND Is_Active__c = true
        ]) {
            salaryMap.put(sd.Contact__c, sd);
        }

        // Totals accumulators
        Decimal totStdGross = 0, totStdBasic = 0, totStdHRA = 0, totStdConv = 0, totStdBucket = 0, totStdVar = 0;
        Decimal totActGross = 0, totActBasic = 0, totActHRA = 0, totActConv = 0, totActBucket = 0, totActVar = 0;
        Decimal totHolidayPay = 0, totArrears = 0, totAdhocBonus = 0;
        Decimal totPFCapped = 0, totPFEmployer = 0, totPFAdmin = 0, totEDLI = 0, totESIEmployer = 0;
        Decimal totPFEmployee = 0, totESIEmployee = 0, totPT = 0, totTDS = 0, totLoans = 0, totHold = 0;
        Decimal totHeldRelease = 0, totReimb = 0, totDeductions = 0, totNetPay = 0, totCTC = 0;

        String html = '<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel" xmlns="http://www.w3.org/TR/REC-html40">\n' +
            '<head>\n' +
            '<meta http-equiv="Content-Type" content="text/html; charset=UTF-8">\n' +
            '<!--[if gte mso 9]>\n' +
            '<xml>\n' +
            ' <x:ExcelWorkbook>\n' +
            '  <x:ExcelWorksheets>\n' +
            '   <x:ExcelWorksheet>\n' +
            '    <x:Name>Payroll Summary</x:Name>\n' +
            '    <x:WorksheetOptions>\n' +
            '     <x:DisplayGridlines/>\n' +
            '    </x:WorksheetOptions>\n' +
            '   </x:ExcelWorksheet>\n' +
            '  </x:ExcelWorksheets>\n' +
            ' </x:ExcelWorkbook>\n' +
            '</xml>\n' +
            '<![endif]-->\n' +
            '<style>\n' +
            '  body { font-family: "Calibri", "Segoe UI", Arial, sans-serif; }\n' +
            '  table { border-collapse: collapse; }\n' +
            '  th, td { border: 1px solid #cbd5e1; padding: 7px 10px; font-size: 10pt; }\n' +
            '  .title-bar { background-color: #0f172a; color: #ffffff; font-size: 14pt; font-weight: bold; text-align: left; padding: 12px; }\n' +
            '  .meta-bar { background-color: #f1f5f9; color: #1e293b; font-size: 10pt; font-weight: bold; padding: 8px 12px; }\n' +
            '  .grp-emp { background-color: #1e3a8a; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-att { background-color: #475569; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-std { background-color: #0284c7; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-act { background-color: #047857; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-pf  { background-color: #0f766e; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-ded { background-color: #b91c1c; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-net { background-color: #6d28d9; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .th-emp { background-color: #1e293b; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-att { background-color: #334155; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-std { background-color: #0369a1; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-act { background-color: #065f46; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-pf  { background-color: #115e59; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-ded { background-color: #991b1b; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-net { background-color: #5b21b6; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .row-even { background-color: #ffffff; }\n' +
            '  .row-odd  { background-color: #f8fafc; }\n' +
            '  .text-left { text-align: left; }\n' +
            '  .text-center { text-align: center; }\n' +
            '  .text-str { mso-number-format: "\\@"; text-align: center; }\n' +
            '  .text-num { text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .text-int { text-align: center; mso-number-format: "0"; }\n' +
            '  .highlight-gross { background-color: #ecfdf5; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-ded { background-color: #fef2f2; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-net { background-color: #ede9fe; color: #4c1d95; font-weight: bold; font-size: 10.5pt; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-ctc { background-color: #f5f3ff; color: #581c87; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .tot-row { background-color: #e2e8f0; font-weight: bold; border-top: 2px solid #0f172a; border-bottom: 2px solid #0f172a; }\n' +
            '  .tot-num { text-align: right; mso-number-format: "#,##0.00"; font-weight: bold; }\n' +
            '  .tot-net { text-align: right; background-color: #ddd6fe; color: #4c1d95; font-size: 11pt; font-weight: bold; mso-number-format: "#,##0.00"; }\n' +
            '</style>\n</head>\n<body>\n' +
            '<table>\n' +
            '<tr><td colspan="48" class="title-bar">QUADROBAY TECHNOLOGIES - MONTHLY PAYROLL REGISTER & SUMMARY</td></tr>\n' +
            '<tr><td colspan="48" class="meta-bar">Payroll Period: ' + period.Name + ' &nbsp;|&nbsp; Status: ' + (period.Status__c != null ? period.Status__c : 'Draft') + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + ' &nbsp;|&nbsp; Currency: INR (₹)</td></tr>\n' +
            '<tr><td colspan="48" style="height: 10px; background-color: #ffffff; border: none;"></td></tr>\n';

        // Group Headers (Tier 1) - Exactly 48 cols
        html += '<tr>\n' +
            '<th colspan="12" class="grp-emp">EMPLOYEE MASTER DETAILS</th>\n' +
            '<th colspan="3" class="grp-att">ATTENDANCE & DAYS</th>\n' +
            '<th colspan="6" class="grp-std">STANDARD CTC STRUCTURE</th>\n' +
            '<th colspan="10" class="grp-act">ACTUAL PRO-RATED EARNINGS [A]</th>\n' +
            '<th colspan="5" class="grp-pf">STATUTORY EMPLOYER CONTRIBUTIONS</th>\n' +
            '<th colspan="7" class="grp-ded">EMPLOYEE DEDUCTIONS [B]</th>\n' +
            '<th colspan="5" class="grp-net">RELEASES, REIMBURSEMENTS, NET PAY & CTC</th>\n' +
            '</tr>\n';

        // Column Headers (Tier 2) - Exactly 48 cols
        html += '<tr>\n' +
            // Emp Master (12 cols: 1-12)
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">Department</th><th class="th-emp">Designation</th><th class="th-emp">Gender</th><th class="th-emp">PAN</th><th class="th-emp">Bank Name</th><th class="th-emp">Bank Account No</th><th class="th-emp">IFSC Code</th><th class="th-emp">PF UAN</th><th class="th-emp">ESIC No</th>\n' +
            // Attendance (3 cols: 13-15)
            '<th class="th-att">Month Days</th><th class="th-att">Payable Days</th><th class="th-att">LOP Days</th>\n' +
            // Standard (6 cols: 16-21)
            '<th class="th-std">Std Monthly Gross</th><th class="th-std">Std Basic</th><th class="th-std">Std HRA</th><th class="th-std">Std Conveyance</th><th class="th-std">Std Bucket Allowance</th><th class="th-std">Std Variable Pay</th>\n' +
            // Actual (10 cols: 22-31)
            '<th class="th-act">Earned Basic</th><th class="th-act">Earned HRA</th><th class="th-act">Earned Conveyance</th><th class="th-act">Earned Bucket</th><th class="th-act">Earned Variable</th><th class="th-act">Holiday Pay</th><th class="th-act">Salary Arrears</th><th class="th-act">Ad-Hoc Bonus</th><th class="th-act">Arrears Remarks</th><th class="th-act">Actual Gross Salary (A)</th>\n' +
            // Statutory PF/ESI (5 cols: 32-36)
            '<th class="th-pf">PF Wage (Capped)</th><th class="th-pf">PF Employer (12%)</th><th class="th-pf">PF Admin Charges (0.5%)</th><th class="th-pf">EDLI (0.5%)</th><th class="th-pf">ESI Employer (3.25%)</th>\n' +
            // Deductions (7 cols: 37-43)
            '<th class="th-ded">PF Employee (12%)</th><th class="th-ded">ESI Employee (0.75%)</th><th class="th-ded">Professional Tax (PT)</th><th class="th-ded">TDS (Tax)</th><th class="th-ded">Loan EMI</th><th class="th-ded">Hold Salary</th><th class="th-ded">Total Deductions (B)</th>\n' +
            // Releases, Reimbursements, Net Pay & CTC (5 cols: 44-48)
            '<th class="th-net">Held Salary Release (+)</th><th class="th-net">Reimbursement (+)</th><th class="th-net">Hold / Settlement Info</th><th class="th-net">Net Payable Salary (A - B + Add)</th><th class="th-net">Total CTC</th>\n' +
            '</tr>\n';

        Integer regMonth = getMonthNumber(period.Month__c);
        Integer regYear = (Integer)period.Year__c;
        String regFy = PayrollCalculationService.getFinancialYear(regMonth, regYear);
        Decimal dynamicPfCeiling = PayrollCalculationService.getEffectivePfCeiling(regMonth, regYear, regFy);

        Integer sr = 1;
        for (Monthly_Payslip__c ps : payslips) {
            Bank_Details__c bd = bankMap.get(ps.Employee__c);
            Salary_Details__c sd = salaryMap.get(ps.Employee__c);

            String empId = ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null ? ps.Employee__r.Employee_Id__c : '';
            String empName = ps.Employee__r != null && ps.Employee__r.Name != null ? ps.Employee__r.Name : '';
            String dept = ps.Employee__r != null && ps.Employee__r.User_Department__c != null ? ps.Employee__r.User_Department__c : '';
            String desig = ps.Employee__r != null && ps.Employee__r.User_Designation__c != null ? ps.Employee__r.User_Designation__c : '';
            String gender = ps.Employee__r != null && ps.Employee__r.GenderIdentity != null ? ps.Employee__r.GenderIdentity : '';
            String pan = ps.Employee__r != null && ps.Employee__r.PAN_Number__c != null ? ps.Employee__r.PAN_Number__c : '';
            String bankName = bd != null && bd.Bank_Name__c != null ? bd.Bank_Name__c : 'N/A';
            String bankAcc = bd != null && bd.Account_Number__c != null ? bd.Account_Number__c : '';
            String ifsc = bd != null && bd.IFSC_Code__c != null ? bd.IFSC_Code__c : '';
            String uan = ps.Employee__r != null && ps.Employee__r.UAN_Number__c != null ? ps.Employee__r.UAN_Number__c : '';
            String esic = ps.Employee__r != null && ps.Employee__r.ESIC_Number__c != null ? ps.Employee__r.ESIC_Number__c : '';

            Decimal monthDays = ps.Total_Days_in_Month__c != null ? ps.Total_Days_in_Month__c : 0;
            Decimal workedDays = ps.Worked_Days__c != null ? ps.Worked_Days__c : 0;
            Decimal lopDays = ps.LOP_Days__c != null ? ps.LOP_Days__c : (monthDays - workedDays);

            // Standard Structure
            Decimal sBasic = sd != null && sd.Basic_Pay_PF_Retirement_Benefits__c != null ? (sd.Basic_Pay_PF_Retirement_Benefits__c / 12).setScale(2) : 0;
            Decimal sHRA = sd != null && sd.House_Rent_Allowance_HRA__c != null ? (sd.House_Rent_Allowance_HRA__c / 12).setScale(2) : 0;
            Decimal sConv = sd != null && sd.Other_Allowances_Total__c != null ? (sd.Other_Allowances_Total__c / 12).setScale(2) : 0;
            Decimal sBucket = sd != null && sd.Bucket_Allowances__c != null ? (sd.Bucket_Allowances__c / 12).setScale(2) : 0;
            Decimal sVar = sd != null && sd.Variable_Pay__c != null ? (sd.Variable_Pay__c / 12).setScale(2) : 0;
            Decimal sGross = ps.Standard_Gross_Salary__c != null ? ps.Standard_Gross_Salary__c : (sBasic + sHRA + sConv + sBucket + sVar);

            // Actual Earned
            Decimal aBasic = ps.Basic_Pay__c != null ? ps.Basic_Pay__c : 0;
            Decimal aHRA = ps.HRA__c != null ? ps.HRA__c : 0;
            Decimal aConv = ps.Conveyance_Allowance__c != null ? ps.Conveyance_Allowance__c : 0;
            Decimal aBucket = ps.Bucket_Allowance__c != null ? ps.Bucket_Allowance__c : 0;
            Decimal aVar = ps.Variable_Pay_Earned__c != null ? ps.Variable_Pay_Earned__c : 0;
            Decimal holPay = ps.Holiday_Pay__c != null ? ps.Holiday_Pay__c : 0;
            Decimal arrAmt = ps.Arrears_Amount__c != null ? ps.Arrears_Amount__c : 0;
            Decimal adhocBonus = ps.Adhoc_Bonus_Amount__c != null ? ps.Adhoc_Bonus_Amount__c : 0;
            String arrRemarks = ps.Arrears_Remarks__c != null ? ps.Arrears_Remarks__c : '';
            Decimal actGross = ps.Actual_Gross_Salary__c != null ? ps.Actual_Gross_Salary__c : 0;

            // Statutory PF / ESI / Taxes (Dynamic ceiling from statutory config)
            Decimal pfCapped = Math.min(aBasic, dynamicPfCeiling);
            Decimal pfEmp = ps.EPF_Employee__c != null ? ps.EPF_Employee__c : 0;
            Decimal pfEmployer = pfEmp;
            Decimal pfAdmin = ps.PF_Admin_Charges__c != null && ps.PF_Admin_Charges__c > 0 ? ps.PF_Admin_Charges__c : (pfCapped * 0.005).setScale(2);
            Decimal edli = ps.EDLI_Charges__c != null && ps.EDLI_Charges__c > 0 ? ps.EDLI_Charges__c : (pfCapped * 0.005).setScale(2);
            Decimal esiEmployer = ps.ESI_Employer_Contribution__c != null ? ps.ESI_Employer_Contribution__c : 0;
            Decimal esiEmployee = ps.ESI_Employee__c != null ? ps.ESI_Employee__c : 0;
            Decimal pt = ps.Professional_Tax__c != null ? ps.Professional_Tax__c : 0;
            Decimal tds = ps.TDS__c != null ? ps.TDS__c : 0;
            Decimal loan = ps.Loan_Advance__c != null ? ps.Loan_Advance__c : 0;
            Decimal hold = ps.Hold_Salary__c != null ? ps.Hold_Salary__c : 0;
            Decimal heldRel = ps.Held_Salary_Release__c != null ? ps.Held_Salary_Release__c : 0;
            Decimal reimbAmt = ps.Reimbursement_Amount__c != null ? ps.Reimbursement_Amount__c : 0;
            Decimal totDed = ps.Total_Deductions__c != null ? ps.Total_Deductions__c : (pfEmp + esiEmployee + pt + tds + loan + hold);
            Decimal netPay = ps.Net_Payable__c != null ? ps.Net_Payable__c : ((actGross - totDed) + heldRel + reimbAmt);
            Decimal ctc = ps.CTC__c != null ? ps.CTC__c : (actGross + pfEmployer + esiEmployer);

            String holdInfo = '';
            if (ps.Is_Salary_Held__c == true) {
                holdInfo = 'FULL HOLD' + (String.isNotBlank(ps.Hold_Reason__c) ? ': ' + ps.Hold_Reason__c : '');
            } else if (hold > 0) {
                holdInfo = (String.isNotBlank(ps.Settlement_Status__c) ? ps.Settlement_Status__c : 'Pending Assessment');
                if (ps.Settlement_Status__c == 'Settled' || ps.Settlement_Status__c == 'Fully Released' || ps.Settlement_Status__c == 'Fully Retained') {
                    Decimal relAmt = ps.Released_Amount__c != null ? ps.Released_Amount__c : 0;
                    Decimal retAmt = ps.Retained_Amount__c != null ? ps.Retained_Amount__c : 0;
                    holdInfo += ' (Rel: ₹' + relAmt.setScale(2).toPlainString() + ' | Ret: ₹' + retAmt.setScale(2).toPlainString() + ')';
                }
            } else if (heldRel > 0) {
                holdInfo = 'Prior Hold Release Credited';
            }

            // Accumulate
            totStdGross += sGross; totStdBasic += sBasic; totStdHRA += sHRA; totStdConv += sConv; totStdBucket += sBucket; totStdVar += sVar;
            totActGross += actGross; totActBasic += aBasic; totActHRA += aHRA; totActConv += aConv; totActBucket += aBucket; totActVar += aVar;
            totHolidayPay += holPay; totArrears += arrAmt; totAdhocBonus += adhocBonus;
            totPFCapped += pfCapped; totPFEmployer += pfEmployer; totPFAdmin += pfAdmin; totEDLI += edli; totESIEmployer += esiEmployer;
            totPFEmployee += pfEmp; totESIEmployee += esiEmployee; totPT += pt; totTDS += tds; totLoans += loan; totHold += hold;
            totHeldRelease += heldRel; totReimb += reimbAmt; totDeductions += totDed; totNetPay += netPay; totCTC += ctc;

            String rowClass = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
            html += '<tr class="' + rowClass + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + empId + '</td>\n' +
                '<td class="text-left"><strong>' + empName + '</strong></td>\n' +
                '<td class="text-left">' + dept + '</td>\n' +
                '<td class="text-left">' + desig + '</td>\n' +
                '<td class="text-center">' + gender + '</td>\n' +
                '<td class="text-str">' + pan + '</td>\n' +
                '<td class="text-left">' + bankName + '</td>\n' +
                '<td class="text-str">' + bankAcc + '</td>\n' +
                '<td class="text-str">' + ifsc + '</td>\n' +
                '<td class="text-str">' + uan + '</td>\n' +
                '<td class="text-str">' + esic + '</td>\n' +
                '<td class="text-int">' + monthDays.intValue() + '</td>\n' +
                '<td class="text-int">' + workedDays.intValue() + '</td>\n' +
                '<td class="text-int">' + lopDays.intValue() + '</td>\n' +
                '<td class="text-num"><strong>' + sGross.setScale(2).toPlainString() + '</strong></td>\n' +
                '<td class="text-num">' + sBasic.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + sHRA.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + sConv.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + sBucket.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + sVar.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + aBasic.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + aHRA.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + aConv.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + aBucket.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + aVar.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + holPay.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + arrAmt.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + adhocBonus.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-left">' + arrRemarks + '</td>\n' +
                '<td class="highlight-gross">' + actGross.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + pfCapped.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + pfEmployer.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + pfAdmin.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + edli.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + esiEmployer.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + pfEmp.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + esiEmployee.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + pt.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + tds.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + loan.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + hold.setScale(2).toPlainString() + '</td>\n' +
                '<td class="highlight-ded">' + totDed.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + heldRel.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-num">' + reimbAmt.setScale(2).toPlainString() + '</td>\n' +
                '<td class="text-left">' + holdInfo + '</td>\n' +
                '<td class="highlight-net">' + netPay.setScale(2).toPlainString() + '</td>\n' +
                '<td class="highlight-ctc">' + ctc.setScale(2).toPlainString() + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        // Summary / Total Row (Exact 48 cols matching headers)
        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td>\n' +
            '<td class="text-center"></td>\n' +
            '<td class="text-left"><strong>Count: ' + payslips.size() + '</strong></td>\n' +
            '<td colspan="12" class="text-center"></td>\n' +
            '<td class="tot-num">' + totStdGross.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totStdBasic.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totStdHRA.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totStdConv.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totStdBucket.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totStdVar.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totActBasic.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totActHRA.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totActConv.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totActBucket.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totActVar.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totHolidayPay.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totArrears.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totAdhocBonus.setScale(2).toPlainString() + '</td>\n' +
            '<td></td>\n' +
            '<td class="tot-num">' + totActGross.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totPFCapped.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totPFEmployer.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totPFAdmin.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totEDLI.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totESIEmployer.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totPFEmployee.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totESIEmployee.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totPT.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totTDS.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totLoans.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totHold.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totDeductions.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totHeldRelease.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totReimb.setScale(2).toPlainString() + '</td>\n' +
            '<td></td>\n' +
            '<td class="tot-net">' + totNetPay.setScale(2).toPlainString() + '</td>\n' +
            '<td class="tot-num">' + totCTC.setScale(2).toPlainString() + '</td>\n' +
            '</tr>\n' +
            '</table>\n</body>\n</html>';

        BankDisbursementPayload payload = new BankDisbursementPayload();
        String cleanPeriodName = period.Name.replaceAll('[^a-zA-Z0-9]', '_');
        payload.fileName = 'Payroll_Register_' + cleanPeriodName + '.xls';
        payload.fileContentBase64 = EncodingUtil.base64Encode(Blob.valueOf(html));
        payload.fileType = 'application/vnd.ms-excel';
        payload.recordCount = payslips.size();
        payload.totalAmount = totNetPay.setScale(2);

        ContentVersion cv = new ContentVersion();
        cv.Title = payload.fileName.replace('.xls', '');
        cv.PathOnClient = payload.fileName;
        cv.VersionData = Blob.valueOf(html);
        cv.FirstPublishLocationId = periodId;
        cv.IsMajorVersion = true;
        insert cv;

        ContentVersion insertedCv = [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1];
        payload.contentVersionId = insertedCv.Id;
        payload.contentDocumentId = insertedCv.ContentDocumentId;
        payload.downloadUrl = '/sfc/servlet.shepherd/version/download/' + insertedCv.Id;

        return payload;
    }

    @AuraEnabled(cacheable=true)
    public static List<Payroll_Period__c> getPeriods() {
        return [SELECT Id, Name, Status__c, Month__c, Year__c FROM Payroll_Period__c ORDER BY CreatedDate DESC LIMIT 50];
    }

    public class PayslipWrapper {
        @AuraEnabled public Monthly_Payslip__c ps;
        @AuraEnabled public String bankAccount;
        @AuraEnabled public String ifsc;
        @AuraEnabled public String gender;
        @AuraEnabled public String location;
        @AuraEnabled public String pan;
        @AuraEnabled public String esicNo;
        @AuraEnabled public String pfNo;
        @AuraEnabled public String fatherName;
        @AuraEnabled public String empId;
        @AuraEnabled public String department;
        @AuraEnabled public String status;
        @AuraEnabled public Integer age;
        @AuraEnabled public Date dob;
        
        // Standard Monthly Amounts (Annual / 12)
        @AuraEnabled public Decimal stdBasic;
        @AuraEnabled public Decimal stdHRA;
        @AuraEnabled public Decimal stdBucket;
        @AuraEnabled public Decimal stdConveyance;
        @AuraEnabled public Decimal stdVariable;
        @AuraEnabled public Decimal stdTotal;
        @AuraEnabled public Decimal stdGross; 
        
        // Additional Components
        @AuraEnabled public Decimal holidayPay;
        @AuraEnabled public Decimal compOffDays;
        @AuraEnabled public Decimal salaryArrears;
        @AuraEnabled public String arrearsRemarks;

        // Email Delivery Tracking
        @AuraEnabled public Boolean emailSent;
        @AuraEnabled public Datetime emailSentDate;
        @AuraEnabled public String emailStatus;
        @AuraEnabled public String emailError;
        @AuraEnabled public String employeeEmail;

        // Actual Total
        @AuraEnabled public Decimal actualTotal;
        @AuraEnabled public Decimal netPay;
        @AuraEnabled public String payrollStatus;

        // PF Ceiling & Capped Base
        @AuraEnabled public Decimal effectivePfCeiling;
        @AuraEnabled public Decimal pfCappedBase;
        @AuraEnabled public Boolean epsExcluded;
        @AuraEnabled public String epsStatusReason;
        @AuraEnabled public Decimal employerEpfContribution;
        @AuraEnabled public Decimal employerEpsContribution;

        // Hold & Release Controls (PAY-29, PAY-30, PAY-33)
        @AuraEnabled public Boolean isSalaryHeld;
        @AuraEnabled public String holdReason;
        @AuraEnabled public Datetime holdDate;
        @AuraEnabled public String releaseStatus;
        @AuraEnabled public Datetime releasedDate;
        @AuraEnabled public String releasedBy;

        // Separation & Notice Period Tracking (PAY-39, PAY-41)
        @AuraEnabled public Boolean isNoticePeriod;
        @AuraEnabled public Date exitDate;

        // Partial Hold & Settlement Tracking
        @AuraEnabled public Boolean isPartialHold;
        @AuraEnabled public Decimal holdSalaryAmount;
        @AuraEnabled public Decimal releasedAmount;
        @AuraEnabled public Decimal retainedAmount;
        @AuraEnabled public String settlementStatus;
        @AuraEnabled public String settlementRemarks;
        @AuraEnabled public Datetime settlementDate;
        @AuraEnabled public Id settlementPeriodId;
        @AuraEnabled public String settlementPeriodName;
        @AuraEnabled public Decimal heldSalaryRelease;

        // Module 5: Ad-Hoc Bonus & Reimbursements
        @AuraEnabled public Decimal adhocBonus;
        @AuraEnabled public Decimal reimbursementAmount;
        @AuraEnabled public String adhocRemarks;
    }

    @AuraEnabled(cacheable=true)
    public static List<PayslipWrapper> getDashboardData(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null) {
            return new List<PayslipWrapper>();
        }

        Payroll_Period__c period = [SELECT Id, Name, Month__c, Year__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
        Integer mNum = getMonthNumber(period.Month__c);
        Integer yNum = (Integer)period.Year__c;
        String fy = PayrollCalculationService.getFinancialYear(mNum, yNum);
        Decimal periodPfCeiling = PayrollCalculationService.getEffectivePfCeiling(mNum, yNum, fy);

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Employee__c, Employee__r.Name, Employee__r.GenderIdentity, 
                   Employee__r.Salary_Type__c, Employee__r.Employee_Id__c, 
                   Employee__r.Father_Name__c, Employee__r.User_Department__c, 
                   Employee__r.User_Designation__c, Employee__r.Direct_Indirect_Emp__c,
                   Employee__r.Work_Location__c, Employee__r.PAN_Number__c,
                   Employee__r.ESIC_Number__c, Employee__r.UAN_Number__c,
                   Employee__r.Birthdate, Employee__r.Date_of_joining__c,
                   Employee__r.Exit_Date__c, Employee__r.Band__c, Employee__r.Email,
                   Employee__r.EPS_Opt_Out__c, Employee__r.Prior_EPS_Member__c,
                   Total_Days_in_Month__c, Worked_Days__c, 
                   Standard_Gross_Salary__c, Actual_Gross_Salary__c, Basic_Pay__c, HRA__c, Bucket_Allowance__c,
                   Conveyance_Allowance__c, Variable_Pay_Earned__c,
                   Holiday_Pay__c, Comp_Off_Days_Paid__c, Arrears_Amount__c, Arrears_Remarks__c,
                   Email_Sent__c, Email_Sent_Date__c, Email_Delivery_Status__c, Email_Error_Message__c,
                   EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c, Professional_Tax__c, 
                   EPS_Excluded__c, Employer_EPF_Contribution__c, Employer_EPS_Contribution__c,
                   PF_Admin_Charges__c, EDLI_Charges__c, TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Is_Salary_Held__c, Hold_Reason__c, Hold_Date__c, Release_Status__c, Released_Date__c, Released_By__c,
                   Is_Partial_Hold__c, Released_Amount__c, Retained_Amount__c, Settlement_Status__c, Settlement_Remarks__c,
                   Settlement_Date__c, Settlement_Period__c, Settlement_Period__r.Name, Held_Salary_Release__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                   Total_Deductions__c, LOP_Days__c,
                   CTC__c, Net_Payable__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId
            ORDER BY Employee__r.Name ASC
        ];

        Set<Id> empIds = new Set<Id>();
        for(Monthly_Payslip__c ps : payslips) empIds.add(ps.Employee__c);

        Map<Id, Bank_Details__c> bankMap = new Map<Id, Bank_Details__c>();
        for(Bank_Details__c bd : [SELECT Contact__c, Account_Number__c, IFSC_Code__c FROM Bank_Details__c WHERE Contact__c IN :empIds AND Status__c = 'Active' ORDER BY Primary_Account__c ASC, LastModifiedDate ASC]) {
            bankMap.put(bd.Contact__c, bd);
        }

        Map<Id, Salary_Details__c> salaryMap = new Map<Id, Salary_Details__c>();
        for(Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c, 
                   House_Rent_Allowance_HRA__c, Bucket_Allowances__c, Other_Allowances_Total__c,
                   Variable_Pay__c, PT_Annual__c
            FROM Salary_Details__c 
            WHERE Contact__c IN :empIds AND Is_Active__c = true
        ]) {
            salaryMap.put(sd.Contact__c, sd);
        }

        List<PayslipWrapper> results = new List<PayslipWrapper>();
        for(Monthly_Payslip__c ps : payslips) {
            PayslipWrapper pw = new PayslipWrapper();
            pw.ps = ps;
            
            // Map Contact Details
            pw.gender = ps.Employee__r.GenderIdentity;
            pw.location = ps.Employee__r.Work_Location__c;
            pw.pan = ps.Employee__r.PAN_Number__c;
            pw.esicNo = ps.Employee__r.ESIC_Number__c;
            pw.pfNo = ps.Employee__r.UAN_Number__c;
            pw.fatherName = ps.Employee__r.Father_Name__c;
            pw.empId = ps.Employee__r.Employee_Id__c;
            pw.department = ps.Employee__r.User_Department__c;
            pw.dob = ps.Employee__r.Birthdate;
            
            if (ps.Employee__r.Birthdate != null) {
                pw.age = Date.today().year() - ps.Employee__r.Birthdate.year();
            }

            if(bankMap.containsKey(ps.Employee__c)) {
                pw.bankAccount = bankMap.get(ps.Employee__c).Account_Number__c;
                pw.ifsc = bankMap.get(ps.Employee__c).IFSC_Code__c;
            }
            
            if(salaryMap.containsKey(ps.Employee__c)) {
                Salary_Details__c sd = salaryMap.get(ps.Employee__c);
                pw.stdBasic = (sd.Basic_Pay_PF_Retirement_Benefits__c != null ? sd.Basic_Pay_PF_Retirement_Benefits__c / 12 : 0).setScale(2);
                pw.stdHRA = (sd.House_Rent_Allowance_HRA__c != null ? sd.House_Rent_Allowance_HRA__c / 12 : 0).setScale(2);
                pw.stdBucket = (sd.Bucket_Allowances__c != null ? sd.Bucket_Allowances__c / 12 : 0).setScale(2);
                pw.stdConveyance = (sd.Other_Allowances_Total__c != null ? sd.Other_Allowances_Total__c / 12 : 0).setScale(2);
                pw.stdVariable = (sd.Variable_Pay__c != null ? sd.Variable_Pay__c / 12 : 0).setScale(2);
                
                pw.stdTotal = pw.stdBasic + pw.stdHRA + pw.stdBucket + pw.stdConveyance + pw.stdVariable;
                pw.stdGross = (sd.Gross_Salary__c != null ? sd.Gross_Salary__c / 12 : pw.stdTotal).setScale(2);
            }

            pw.holidayPay = ps.Holiday_Pay__c != null ? ps.Holiday_Pay__c : 0;
            pw.compOffDays = ps.Comp_Off_Days_Paid__c != null ? ps.Comp_Off_Days_Paid__c : 0;
            pw.salaryArrears = ps.Arrears_Amount__c != null ? ps.Arrears_Amount__c : 0;
            pw.arrearsRemarks = ps.Arrears_Remarks__c;
            
            pw.emailSent = ps.Email_Sent__c == true;
            pw.emailSentDate = ps.Email_Sent_Date__c;
            pw.emailStatus = String.isNotBlank(ps.Email_Delivery_Status__c) ? ps.Email_Delivery_Status__c : (ps.Email_Sent__c == true ? 'Delivered' : 'Pending');
            pw.emailError = ps.Email_Error_Message__c;
            pw.employeeEmail = ps.Employee__r.Email;

            pw.actualTotal = ps.Actual_Gross_Salary__c;
            pw.netPay = ps.Net_Payable__c;
            pw.payrollStatus = ps.Employee__r.Exit_Date__c != null ? 'Exited' : 'Active'; 
            pw.effectivePfCeiling = periodPfCeiling;
            Decimal actualBasic = ps.Basic_Pay__c != null ? ps.Basic_Pay__c : 0;
            pw.pfCappedBase = Math.min(actualBasic, periodPfCeiling);

            Date pEnd = Date.newInstance(yNum, mNum, Date.daysInMonth(yNum, mNum));
            Decimal stdBasicVal = pw.stdBasic != null ? pw.stdBasic : actualBasic;
            PayrollCalculationService.EpsEvaluationResult epsEval = PayrollCalculationService.evaluateEpsStatus(
                ps.Employee__r, stdBasicVal, periodPfCeiling, pEnd
            );
            pw.epsExcluded = (ps.EPS_Excluded__c == true) || epsEval.isExcluded;
            pw.epsStatusReason = pw.epsExcluded ? (epsEval.isExcluded ? epsEval.reason : 'EPS Exempt (12% EPF)') : 'Active EPS Member';
            pw.employerEpfContribution = ps.Employer_EPF_Contribution__c;
            pw.employerEpsContribution = ps.Employer_EPS_Contribution__c;

            // Hold & Release Controls (PAY-29, PAY-30, PAY-33)
            pw.isSalaryHeld = ps.Is_Salary_Held__c == true;
            pw.holdReason = ps.Hold_Reason__c;
            pw.holdDate = ps.Hold_Date__c;
            pw.releaseStatus = String.isNotBlank(ps.Release_Status__c) ? ps.Release_Status__c : (ps.Is_Salary_Held__c == true ? 'Held' : 'Under Review');
            pw.releasedDate = ps.Released_Date__c;
            pw.releasedBy = ps.Released_By__c;

            // Partial Hold & Settlement Tracking
            pw.isPartialHold = ps.Is_Partial_Hold__c == true || (ps.Hold_Salary__c != null && ps.Hold_Salary__c > 0 && ps.Is_Salary_Held__c != true);
            pw.holdSalaryAmount = ps.Hold_Salary__c != null ? ps.Hold_Salary__c : 0;
            pw.releasedAmount = ps.Released_Amount__c != null ? ps.Released_Amount__c : 0;
            pw.retainedAmount = ps.Retained_Amount__c != null ? ps.Retained_Amount__c : 0;
            pw.settlementStatus = ps.Settlement_Status__c;
            pw.settlementRemarks = ps.Settlement_Remarks__c;
            pw.settlementDate = ps.Settlement_Date__c;
            pw.settlementPeriodId = ps.Settlement_Period__c;
            pw.settlementPeriodName = ps.Settlement_Period__r != null ? ps.Settlement_Period__r.Name : '';
            pw.heldSalaryRelease = ps.Held_Salary_Release__c != null ? ps.Held_Salary_Release__c : 0;

            pw.adhocBonus = ps.Adhoc_Bonus_Amount__c != null ? ps.Adhoc_Bonus_Amount__c : 0;
            pw.reimbursementAmount = ps.Reimbursement_Amount__c != null ? ps.Reimbursement_Amount__c : 0;
            pw.adhocRemarks = ps.Adhoc_Adjustment_Remarks__c;

            // Separation & Notice Period Tracking (PAY-39, PAY-41)
            Date exitD = ps.Employee__r != null ? ps.Employee__r.Exit_Date__c : null;
            pw.exitDate = exitD;
            pw.isNoticePeriod = (exitD != null && exitD >= Date.newInstance(yNum, mNum, 1));

            results.add(pw);
        }
        return results;
    }

    @AuraEnabled(cacheable=true)
    public static List<Monthly_Payslip__c> getPayslips(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        return [
            SELECT Id, Employee__c, Employee__r.Name, Employee__r.Gender__c, 
                   Employee__r.Salary_Type__c, Employee__r.Employee_Id__c, 
                   Employee__r.Father_Name__c, Employee__r.User_Department__c, 
                   Employee__r.User_Designation__c, Employee__r.Direct_Indirect_Emp__c,
                   Employee__r.Work_Location__c, Employee__r.PAN_Number__c,
                   Employee__r.ESIC_Number__c, Employee__r.UAN_Number__c,
                   Employee__r.Birthdate, Employee__r.Email,
                   Total_Days_in_Month__c, Worked_Days__c, 
                   Standard_Gross_Salary__c, Actual_Gross_Salary__c, Basic_Pay__c, HRA__c, Bucket_Allowance__c,
                   Conveyance_Allowance__c, Variable_Pay_Earned__c,
                   Holiday_Pay__c, Comp_Off_Days_Paid__c, Arrears_Amount__c, Arrears_Remarks__c,
                   Email_Sent__c, Email_Sent_Date__c, Email_Delivery_Status__c, Email_Error_Message__c,
                   EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c, Professional_Tax__c, 
                   PF_Admin_Charges__c, EDLI_Charges__c, TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Is_Salary_Held__c, Hold_Reason__c, Hold_Date__c, Release_Status__c, Released_Date__c, Released_By__c,
                   Total_Deductions__c, LOP_Days__c,
                   CTC__c, Net_Payable__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId
            ORDER BY Employee__r.Name ASC
        ];
    }

    private static Contact resolveCurrentEmployeeContact() {
        Id currentUserId = UserInfo.getUserId();
        User currentUser = [SELECT ContactId, Name FROM User WHERE Id = :currentUserId LIMIT 1];

        if (currentUser.ContactId != null) {
            List<Contact> byId = [
                SELECT Id, Name, Birthdate, Employee_Id__c
                FROM Contact
                WHERE Id = :currentUser.ContactId
                LIMIT 1
            ];
            if (!byId.isEmpty()) return byId[0];
        }

        List<Contact> byName = [
            SELECT Id, Name, Birthdate, Employee_Id__c
            FROM Contact
            WHERE Name = :currentUser.Name
            LIMIT 1
        ];
        return !byName.isEmpty() ? byName[0] : null;
    }

    @TestVisible
    private static String computePayslipPassword(Contact emp, String fallbackName) {
        String rawName = (emp != null && String.isNotBlank(emp.Name))
            ? emp.Name
            : (String.isNotBlank(fallbackName) ? fallbackName : 'USER');
        String cleanName = rawName.replaceAll('[^A-Za-z]', '').toUpperCase();
        if (String.isBlank(cleanName)) cleanName = 'USER';
        String namePart = cleanName.length() >= 4
            ? cleanName.substring(0, 4)
            : cleanName.rightPad(4, 'X');

        String yearPart = '0000';
        if (emp != null && emp.Birthdate != null) {
            yearPart = String.valueOf(emp.Birthdate.year());
        } else if (emp != null && String.isNotBlank(emp.Employee_Id__c)) {
            String cleanEmpId = emp.Employee_Id__c.replaceAll('[^0-9A-Za-z]', '').toUpperCase();
            if (String.isNotBlank(cleanEmpId)) {
                yearPart = cleanEmpId.length() >= 4 ? cleanEmpId.right(4) : cleanEmpId.leftPad(4, '0');
            }
        }
        return namePart + yearPart;
    }

    private static List<Monthly_Payslip__c> queryPayslipsForContact(Id contactId) {
        if (contactId == null) return new List<Monthly_Payslip__c>();
        return [
            SELECT Id, Name, Payroll_Period__c, Payroll_Period__r.Name, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c, 
                   Net_Payable__c, Actual_Gross_Salary__c, Total_Deductions__c, Standard_Gross_Salary__c,
                   Basic_Pay__c, HRA__c, Conveyance_Allowance__c, Bucket_Allowance__c,
                   Variable_Pay_Earned__c, Holiday_Pay__c, Comp_Off_Days_Paid__c, 
                   Arrears_Amount__c, Arrears_Remarks__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                   EPF_Employee__c, ESI_Employee__c, Professional_Tax__c, TDS__c,
                   LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Is_Partial_Hold__c, Hold_Reason__c, Released_Amount__c, Retained_Amount__c,
                   Settlement_Status__c, Settlement_Remarks__c, Held_Salary_Release__c,
                   Worked_Days__c, Total_Days_in_Month__c, LOP_Days__c,
                   Employee__r.Name, Employee__r.Employee_Id__c, Employee__r.User_Designation__c,
                   Employee__r.User_Department__c, Employee__r.PAN_Number__c, Employee__r.UAN_Number__c,
                   Employee__r.Date_of_joining__c, Employee__r.Work_Location__c
            FROM Monthly_Payslip__c
            WHERE Employee__c = :contactId
              AND Is_Salary_Held__c != true
              AND (Release_Status__c = 'Released' OR Release_Status__c = 'Paid')
            ORDER BY Payroll_Period__r.Year__c DESC, Payroll_Period__r.Month__c DESC
        ];
    }

    @AuraEnabled(cacheable=true)
    public static List<Monthly_Payslip__c> getMyPayslips() {
        PayrollSecurityUtil.assertPayrollAdmin();
        Contact emp = resolveCurrentEmployeeContact();
        return emp != null ? queryPayslipsForContact(emp.Id) : new List<Monthly_Payslip__c>();
    }

    /**
     * @description Verifies the employee's Aadhaar-style password (First 4 letters CAPS + Birth Year)
     * before returning their released payslips in the Self-Service Portal.
     */
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> verifyAndLoadMyPayslips(String enteredPassword) {
        Map<String, Object> res = new Map<String, Object>();
        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null) {
            res.put('verified', true);
            res.put('payslips', new List<Monthly_Payslip__c>());
            return res;
        }

        String expectedPassword = computePayslipPassword(emp, UserInfo.getName());
        String trimmedInput = enteredPassword != null ? enteredPassword.trim() : '';
        if (!trimmedInput.equals(expectedPassword)) {
            res.put('verified', false);
            if (trimmedInput.toUpperCase().equals(expectedPassword)) {
                res.put('error', 'First 4 letters of your name must be in UPPERCASE followed by your Birth Year (e.g., AKSH1998).');
            } else {
                res.put('error', 'Incorrect password. Use the first 4 letters of your Name (CAPS) + Birth Year (e.g., AKSH1998).');
            }
            return res;
        }

        res.put('verified', true);
        res.put('payslips', queryPayslipsForContact(emp.Id));
        return res;
    }

    /**
     * @description Validates ownership and password, then returns payslip PDF bytes + encryption key
     * so LWC encrypts the downloaded PDF with the employee's password.
     */
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getProtectedPayslipPDF(Id payslipId, String enteredPassword) {
        Map<String, Object> res = new Map<String, Object>();
        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null || payslipId == null) {
            res.put('success', false);
            res.put('error', 'Unable to verify employee payslip access.');
            return res;
        }

        String expectedPassword = computePayslipPassword(emp, UserInfo.getName());
        String trimmedInput = enteredPassword != null ? enteredPassword.trim() : '';
        if (!trimmedInput.equals(expectedPassword)) {
            res.put('success', false);
            res.put('error', 'Invalid password. Please unlock your payslips with First 4 letters (CAPS) + Birth Year.');
            return res;
        }

        List<Monthly_Payslip__c> ownedSlips = [
            SELECT Id
            FROM Monthly_Payslip__c
            WHERE Id = :payslipId
              AND Employee__c = :emp.Id
              AND Is_Salary_Held__c != true
              AND (Release_Status__c = 'Released' OR Release_Status__c = 'Paid')
            LIMIT 1
        ];
        if (ownedSlips.isEmpty()) {
            res.put('success', false);
            res.put('error', 'Payslip not found or not released for your account.');
            return res;
        }

        res.put('success', true);
        res.put('pdfBase64', renderPayslipPDFBase64(payslipId));
        res.put('pdfPassword', expectedPassword);
        return res;
    }

    @AuraEnabled(cacheable=false)
    public static String getPayslipPDFBase64(Id payslipId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        return renderPayslipPDFBase64(payslipId);
    }

    private static String renderPayslipPDFBase64(Id payslipId) {
        PageReference pdf = Page.MonthlyPayslipPDF;
        pdf.getParameters().put('id', payslipId);
        Blob pdfBlob;
        if (!Test.isRunningTest()) {
            pdfBlob = pdf.getContentAsPDF();
        } else {
            pdfBlob = Blob.valueOf('Fake PDF');
        }
        return EncodingUtil.base64Encode(pdfBlob);
    }

    @AuraEnabled
    public static PayrollEmailDeliveryService.DeliveryResult sendSinglePayslipEmail(Id payslipId) {
        return PayrollEmailDeliveryService.sendSinglePayslipEmail(payslipId);
    }

    @AuraEnabled
    public static PayrollEmailDeliveryService.DeliveryResult sendBatchPayslipEmails(Id periodId) {
        return PayrollEmailDeliveryService.sendBatchPayslipEmails(periodId);
    }

    /**
     * @description Updates salary hold status and reason for an employee's payslip.
     */
    @AuraEnabled
    public static ActionResult updateSalaryHoldStatus(Id payslipId, Boolean isHeld, String holdReason) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (payslipId == null) {
            res.success = false;
            res.message = 'Payslip ID is required.';
            return res;
        }
        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Is_Salary_Held__c, Hold_Reason__c, Hold_Date__c, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];
            ps.Is_Salary_Held__c = isHeld;
            if (isHeld) {
                ps.Hold_Reason__c = String.isNotBlank(holdReason) ? holdReason : 'Held by Management';
                ps.Hold_Date__c = Datetime.now();
                ps.Release_Status__c = 'Held';
            } else {
                ps.Hold_Reason__c = null;
                ps.Hold_Date__c = null;
                ps.Release_Status__c = 'Under Review';
            }
            update ps;
            res.success = true;
            res.message = isHeld ? 'Salary marked as Held.' : 'Salary hold removed. Ready for review.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error updating hold status: ' + ex.getMessage();
        }
        return res;
    }

    private static Decimal computeNetAdditions(Monthly_Payslip__c ps) {
        Decimal rel = ps.Held_Salary_Release__c != null ? ps.Held_Salary_Release__c : 0;
        Decimal reimb = ps.Reimbursement_Amount__c != null ? ps.Reimbursement_Amount__c : 0;
        return rel + reimb;
    }

    private static Decimal calculateBaseDeductions(Monthly_Payslip__c ps) {
        Decimal epf = ps.EPF_Employee__c != null ? ps.EPF_Employee__c : 0;
        Decimal esi = ps.ESI_Employee__c != null ? ps.ESI_Employee__c : 0;
        Decimal pt = ps.Professional_Tax__c != null ? ps.Professional_Tax__c : 0;
        Decimal tds = ps.TDS__c != null ? ps.TDS__c : 0;
        Decimal lwf = ps.LWF__c != null ? ps.LWF__c : 0;
        Decimal loan = ps.Loan_Advance__c != null ? ps.Loan_Advance__c : 0;
        return epf + esi + pt + tds + lwf + loan;
    }

    /**
     * @description Sets or updates an ad-hoc partial salary hold on a payslip (e.g. ₹5,000 for asset damage assessment).
     */
    @AuraEnabled
    public static ActionResult setPartialSalaryHold(Id payslipId, Decimal holdAmount, String holdReason) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (payslipId == null || holdAmount == null || holdAmount <= 0) {
            res.success = false;
            res.message = 'Valid payslip and hold amount greater than zero are required.';
            return res;
        }
        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Actual_Gross_Salary__c, EPF_Employee__c, ESI_Employee__c, Professional_Tax__c,
                       TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c, Held_Salary_Release__c, Reimbursement_Amount__c,
                       Is_Partial_Hold__c, Hold_Reason__c, Hold_Date__c, Settlement_Status__c, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];

            if (ps.Release_Status__c == 'Paid') {
                res.success = false;
                res.message = 'Cannot modify partial hold after salary has already been marked as Paid.';
                return res;
            }
            if (ps.Settlement_Status__c == 'Settled' || ps.Settlement_Status__c == 'Fully Released' || ps.Settlement_Status__c == 'Fully Retained') {
                res.success = false;
                res.message = 'Cannot modify a partial hold that has already been settled.';
                return res;
            }

            Decimal baseDeductions = calculateBaseDeductions(ps);
            Decimal maxHoldable = (ps.Actual_Gross_Salary__c != null ? ps.Actual_Gross_Salary__c : 0) - baseDeductions + computeNetAdditions(ps);

            if (holdAmount > maxHoldable) {
                res.success = false;
                res.message = 'Hold amount (₹' + holdAmount + ') cannot exceed available net payable amount (₹' + maxHoldable.setScale(2) + ').';
                return res;
            }

            ps.Hold_Salary__c = holdAmount;
            ps.Is_Partial_Hold__c = true;
            ps.Hold_Reason__c = String.isNotBlank(holdReason) ? holdReason : 'Ad-hoc salary hold';
            ps.Hold_Date__c = Datetime.now();
            ps.Settlement_Status__c = 'Pending Assessment';
            ps.Total_Deductions__c = baseDeductions + holdAmount;
            ps.Net_Payable__c = (ps.Actual_Gross_Salary__c - ps.Total_Deductions__c) + computeNetAdditions(ps);

            update ps;

            res.success = true;
            res.message = 'Partial salary hold of ₹' + holdAmount.setScale(2) + ' applied successfully. Net payable adjusted to ₹' + ps.Net_Payable__c.setScale(2) + '.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error applying partial hold: ' + ex.getMessage();
        }
        return res;
    }

    /**
     * @description Clears an unsettled partial salary hold before salary disbursement.
     */
    @AuraEnabled
    public static ActionResult clearPartialSalaryHold(Id payslipId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (payslipId == null) {
            res.success = false;
            res.message = 'Payslip ID is required.';
            return res;
        }
        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Actual_Gross_Salary__c, EPF_Employee__c, ESI_Employee__c, Professional_Tax__c,
                       TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c, Held_Salary_Release__c, Reimbursement_Amount__c,
                       Is_Partial_Hold__c, Hold_Reason__c, Hold_Date__c, Settlement_Status__c, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];

            if (ps.Release_Status__c == 'Paid') {
                res.success = false;
                res.message = 'Cannot clear partial hold after salary has already been marked as Paid. Use Settle Partial Hold instead.';
                return res;
            }
            if (ps.Settlement_Status__c == 'Settled' || ps.Settlement_Status__c == 'Fully Released' || ps.Settlement_Status__c == 'Fully Retained') {
                res.success = false;
                res.message = 'Cannot clear a partial hold that has already been settled.';
                return res;
            }

            Decimal baseDeductions = calculateBaseDeductions(ps);
            ps.Hold_Salary__c = 0;
            ps.Is_Partial_Hold__c = false;
            ps.Hold_Reason__c = null;
            ps.Hold_Date__c = null;
            ps.Settlement_Status__c = null;
            ps.Total_Deductions__c = baseDeductions;
            ps.Net_Payable__c = ((ps.Actual_Gross_Salary__c != null ? ps.Actual_Gross_Salary__c : 0) - baseDeductions) + computeNetAdditions(ps);

            update ps;

            res.success = true;
            res.message = 'Partial salary hold cleared. Net payable restored to ₹' + ps.Net_Payable__c.setScale(2) + '.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error clearing partial hold: ' + ex.getMessage();
        }
        return res;
    }

    /**
     * @description Settles a previously held partial amount: specifies how much is released to the employee
     * and how much is permanently retained by the company (e.g. ₹3,000 released, ₹2,000 retained for damage).
     */
    @AuraEnabled
    public static ActionResult settlePartialSalaryHold(Id payslipId, Decimal releaseAmount, Decimal retainAmount, String settlementRemarks, Id targetPeriodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (payslipId == null) {
            res.success = false;
            res.message = 'Payslip ID is required.';
            return res;
        }
        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Employee__c, Payroll_Period__c, Hold_Salary__c, Is_Partial_Hold__c,
                       Released_Amount__c, Retained_Amount__c, Settlement_Remarks__c, Settlement_Date__c,
                       Settlement_Period__c, Settlement_Status__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];

            Decimal totalHeld = ps.Hold_Salary__c != null ? ps.Hold_Salary__c : 0;
            if (totalHeld <= 0) {
                res.success = false;
                res.message = 'This payslip does not have an active hold amount to settle.';
                return res;
            }
            if (ps.Settlement_Status__c == 'Settled' || ps.Settlement_Status__c == 'Fully Released' || ps.Settlement_Status__c == 'Fully Retained') {
                res.success = false;
                res.message = 'This partial hold has already been settled.';
                return res;
            }

            Decimal rel = releaseAmount != null ? releaseAmount : 0;
            Decimal ret = retainAmount != null ? retainAmount : 0;

            if ((rel + ret) != totalHeld) {
                res.success = false;
                res.message = 'Sum of Released Amount (₹' + rel + ') and Retained Amount (₹' + ret + ') must equal total held amount (₹' + totalHeld + ').';
                return res;
            }

            if (rel > 0 && targetPeriodId != null) {
                if (targetPeriodId == ps.Payroll_Period__c) {
                    res.success = false;
                    res.message = 'Crediting Payroll Period cannot be the same period where the salary was withheld. Please select the next month\'s payroll period.';
                    return res;
                }
                List<Payroll_Period__c> targetPeriods = [
                    SELECT Id, Name, Status__c
                    FROM Payroll_Period__c
                    WHERE Id = :targetPeriodId
                    LIMIT 1
                ];
                if (!targetPeriods.isEmpty() && (targetPeriods[0].Status__c == 'Paid' || targetPeriods[0].Status__c == 'Released')) {
                    res.success = false;
                    res.message = 'Cannot credit held salary release into an already ' + targetPeriods[0].Status__c + ' period (' + targetPeriods[0].Name + ').';
                    return res;
                }
            }

            ps.Released_Amount__c = rel;
            ps.Retained_Amount__c = ret;
            ps.Settlement_Remarks__c = settlementRemarks;
            ps.Settlement_Date__c = Datetime.now();
            ps.Settlement_Period__c = targetPeriodId;
            ps.Settlement_Status__c = (ret == totalHeld) ? 'Fully Retained' : (rel == totalHeld ? 'Fully Released' : 'Settled');

            update ps;

            // If target period is specified and already has a payslip for this employee, apply the release credit immediately
            if (targetPeriodId != null && rel > 0) {
                List<Monthly_Payslip__c> targetSlips = [
                    SELECT Id, Actual_Gross_Salary__c, Total_Deductions__c, Held_Salary_Release__c, Reimbursement_Amount__c, Net_Payable__c
                    FROM Monthly_Payslip__c
                    WHERE Payroll_Period__c = :targetPeriodId AND Employee__c = :ps.Employee__c
                    LIMIT 1
                ];
                if (!targetSlips.isEmpty()) {
                    Monthly_Payslip__c tps = targetSlips[0];
                    Decimal curRel = tps.Held_Salary_Release__c != null ? tps.Held_Salary_Release__c : 0;
                    tps.Held_Salary_Release__c = curRel + rel;
                    tps.Net_Payable__c = (tps.Actual_Gross_Salary__c - tps.Total_Deductions__c) + computeNetAdditions(tps);
                    update tps;
                }
            }

            res.success = true;
            String msg = 'Hold settlement confirmed! ';
            if (rel > 0) {
                msg += '₹' + rel.setScale(2) + ' released to employee. ';
            }
            if (ret > 0) {
                msg += '₹' + ret.setScale(2) + ' retained towards damage recovery. ';
            }
            res.message = msg;
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error settling hold: ' + ex.getMessage();
        }
        return res;
    }

    /**
     * @description Marks all eligible (non-held) employee salaries for a period as 'Paid'
     * once bank salary disbursement is confirmed. Withheld employees remain 'Held'.
     */
    @AuraEnabled
    public static ActionResult markPayrollPeriodAsPaid(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (periodId == null) {
            res.success = false;
            res.message = 'Payroll Period ID is required.';
            return res;
        }
        try {
            List<Monthly_Payslip__c> payslips = [
                SELECT Id, Is_Salary_Held__c, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :periodId
            ];

            if (payslips.isEmpty()) {
                res.success = false;
                res.message = 'No payslips found for this period.';
                return res;
            }

            List<Monthly_Payslip__c> toUpdate = new List<Monthly_Payslip__c>();
            Integer paidCount = 0;
            Integer heldCount = 0;

            for (Monthly_Payslip__c ps : payslips) {
                if (ps.Is_Salary_Held__c == true) {
                    heldCount++;
                    if (ps.Release_Status__c != 'Held') {
                        ps.Release_Status__c = 'Held';
                        toUpdate.add(ps);
                    }
                } else {
                    ps.Release_Status__c = 'Paid';
                    toUpdate.add(ps);
                    paidCount++;
                }
            }

            if (!toUpdate.isEmpty()) {
                update toUpdate;
            }

            Payroll_Period__c period = [SELECT Id, Status__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
            period.Status__c = 'Paid';
            update period;

            res.success = true;
            String msg = 'Salary disbursements successfully marked as Paid for ' + paidCount + ' employee(s).';
            if (heldCount > 0) {
                msg += ' (' + heldCount + ' salary(ies) held).';
            }
            res.message = msg;
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error marking period as Paid: ' + ex.getMessage();
        }
        return res;
    }

    /**
     * @description Releases payroll for a given period: marks all non-held payslips as Released,
     * updates Payroll Period status to Paid/Released, and returns counts of released vs held employees.
     */
    @AuraEnabled
    public static ActionResult releasePayrollPeriod(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (periodId == null) {
            res.success = false;
            res.message = 'Payroll Period ID is required.';
            return res;
        }
        try {
            List<Monthly_Payslip__c> payslips = [
                SELECT Id, Is_Salary_Held__c, Release_Status__c, Released_Date__c, Released_By__c
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :periodId
            ];

            if (payslips.isEmpty()) {
                res.success = false;
                res.message = 'No payslips found for this period.';
                return res;
            }

            String currentUserName = UserInfo.getName();
            Datetime now = Datetime.now();
            List<Monthly_Payslip__c> toUpdate = new List<Monthly_Payslip__c>();
            Integer releasedCount = 0;
            Integer heldCount = 0;

            for (Monthly_Payslip__c ps : payslips) {
                if (ps.Is_Salary_Held__c == true) {
                    heldCount++;
                    if (ps.Release_Status__c != 'Held') {
                        ps.Release_Status__c = 'Held';
                        toUpdate.add(ps);
                    }
                } else {
                    ps.Release_Status__c = 'Released';
                    ps.Released_Date__c = now;
                    ps.Released_By__c = currentUserName;
                    toUpdate.add(ps);
                    releasedCount++;
                }
            }

            if (!toUpdate.isEmpty()) {
                update toUpdate;
            }

            // Update Payroll_Period__c status
            Payroll_Period__c period = [SELECT Id, Status__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
            period.Status__c = 'Released';
            update period;

            res.success = true;
            String msg = 'Payroll successfully released! ' + releasedCount + ' employee payslip(s) released to portal.';
            if (heldCount > 0) {
                msg += ' (' + heldCount + ' salary(ies) held).';
            }
            res.message = msg;
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error releasing payroll: ' + ex.getMessage();
        }
        return res;
    }

    /**
     * @description Releases an individual held employee's salary after clearance.
     */
    @AuraEnabled
    public static ActionResult releaseSingleEmployeeSalary(Id payslipId, Boolean sendEmailNow) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (payslipId == null) {
            res.success = false;
            res.message = 'Payslip ID is required.';
            return res;
        }
        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Is_Salary_Held__c, Hold_Reason__c, Release_Status__c, Released_Date__c, Released_By__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];
            ps.Is_Salary_Held__c = false;
            ps.Hold_Reason__c = null;
            ps.Release_Status__c = 'Released';
            ps.Released_Date__c = Datetime.now();
            ps.Released_By__c = UserInfo.getName();
            update ps;

            if (sendEmailNow == true) {
                PayrollEmailDeliveryService.sendSinglePayslipEmail(payslipId);
            }

            res.success = true;
            res.message = 'Salary released successfully and made visible in portal.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error releasing salary: ' + ex.getMessage();
        }
        return res;
    }

    // ─── Module 5: Ad-Hoc Bonus, Incentives & Reimbursements ─────────────────────

    @AuraEnabled(cacheable=false)
    public static List<Payroll_Adhoc_Adjustment__c> getAdhocAdjustments(Id periodId, Id employeeId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null || employeeId == null) {
            return new List<Payroll_Adhoc_Adjustment__c>();
        }
        return [
            SELECT Id, Name, Adjustment_Type__c, Amount__c, Remarks__c, CreatedDate
            FROM Payroll_Adhoc_Adjustment__c
            WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId
            ORDER BY CreatedDate DESC
        ];
    }

    @AuraEnabled
    public static ActionResult saveAdhocAdjustment(Id periodId, Id employeeId, String adjustmentType, Decimal amount, String remarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (periodId == null || employeeId == null || amount == null || amount <= 0) {
            res.success = false;
            res.message = 'Valid Payroll Period, Employee, and positive Amount are required.';
            return res;
        }
        if (String.isBlank(adjustmentType)) {
            adjustmentType = 'Bonus / Incentive';
        }
        try {
            List<Monthly_Payslip__c> existingSlips = [
                SELECT Id, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId
                LIMIT 1
            ];
            if (!existingSlips.isEmpty() && existingSlips[0].Release_Status__c == 'Paid') {
                res.success = false;
                res.message = 'Cannot add ad-hoc adjustments after salary has already been marked as Paid.';
                return res;
            }

            Payroll_Adhoc_Adjustment__c adj = new Payroll_Adhoc_Adjustment__c(
                Payroll_Period__c = periodId,
                Employee__c = employeeId,
                Adjustment_Type__c = adjustmentType,
                Amount__c = amount,
                Remarks__c = remarks
            );
            insert adj;

            syncPayslipWithAdhocAdjustments(periodId, employeeId);

            res.success = true;
            res.message = adjustmentType + ' of ₹' + amount.setScale(2) + ' saved and synced to payslip.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error saving ad-hoc adjustment: ' + ex.getMessage();
        }
        return res;
    }

    @AuraEnabled
    public static ActionResult deleteAdhocAdjustment(Id adjustmentId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ActionResult res = new ActionResult();
        if (adjustmentId == null) {
            res.success = false;
            res.message = 'Adjustment ID is required.';
            return res;
        }
        try {
            Payroll_Adhoc_Adjustment__c adj = [
                SELECT Id, Payroll_Period__c, Employee__c
                FROM Payroll_Adhoc_Adjustment__c
                WHERE Id = :adjustmentId
                LIMIT 1
            ];
            List<Monthly_Payslip__c> existingSlips = [
                SELECT Id, Release_Status__c
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :adj.Payroll_Period__c AND Employee__c = :adj.Employee__c
                LIMIT 1
            ];
            if (!existingSlips.isEmpty() && existingSlips[0].Release_Status__c == 'Paid') {
                res.success = false;
                res.message = 'Cannot delete ad-hoc adjustments after salary has already been marked as Paid.';
                return res;
            }

            Id pId = adj.Payroll_Period__c;
            Id eId = adj.Employee__c;
            delete adj;

            syncPayslipWithAdhocAdjustments(pId, eId);

            res.success = true;
            res.message = 'Ad-hoc adjustment removed and payslip recalculated.';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error removing ad-hoc adjustment: ' + ex.getMessage();
        }
        return res;
    }

    private static void syncPayslipWithAdhocAdjustments(Id periodId, Id employeeId) {
        List<Monthly_Payslip__c> slips = [
            SELECT Id, Employee__c, Payroll_Period__c,
                   Payroll_Period__r.Month__c, Payroll_Period__r.Year__c,
                   Basic_Pay__c, HRA__c, Bucket_Allowance__c, Conveyance_Allowance__c,
                   Variable_Pay_Earned__c, Holiday_Pay__c, Arrears_Amount__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                   Actual_Gross_Salary__c, EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Held_Salary_Release__c, Total_Deductions__c, Net_Payable__c, CTC__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId
            LIMIT 1
        ];
        if (slips.isEmpty()) return;

        Monthly_Payslip__c ps = slips[0];
        Decimal bonusSum = 0;
        Decimal reimbSum = 0;
        List<String> remarkParts = new List<String>();

        for (Payroll_Adhoc_Adjustment__c adj : [
            SELECT Adjustment_Type__c, Amount__c, Remarks__c
            FROM Payroll_Adhoc_Adjustment__c
            WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId
            ORDER BY CreatedDate ASC
        ]) {
            Decimal amt = adj.Amount__c != null ? adj.Amount__c : 0;
            if (amt <= 0) continue;
            if (adj.Adjustment_Type__c == 'Expense Reimbursement') {
                reimbSum += amt;
            } else {
                bonusSum += amt;
            }
            String lp = adj.Adjustment_Type__c + ' ₹' + amt.setScale(2).toPlainString();
            if (String.isNotBlank(adj.Remarks__c)) lp += ' (' + adj.Remarks__c + ')';
            remarkParts.add(lp);
        }

        String joinedRemarks = !remarkParts.isEmpty() ? String.join(remarkParts, '; ') : null;
        if (joinedRemarks != null && joinedRemarks.length() > 255) {
            joinedRemarks = joinedRemarks.substring(0, 252) + '...';
        }

        ps.Adhoc_Bonus_Amount__c = bonusSum;
        ps.Reimbursement_Amount__c = reimbSum;
        ps.Adhoc_Adjustment_Remarks__c = joinedRemarks;

        recomputePayslipGrossAndTaxes(ps);
    }

    public static void syncPayslipVariablePay(Id periodId, Id employeeId, Decimal variableAmount) {
        if (periodId == null || employeeId == null) return;
        List<Monthly_Payslip__c> slips = [
            SELECT Id, Employee__c, Payroll_Period__c, Release_Status__c,
                   Payroll_Period__r.Month__c, Payroll_Period__r.Year__c,
                   Basic_Pay__c, HRA__c, Bucket_Allowance__c, Conveyance_Allowance__c,
                   Variable_Pay_Earned__c, Holiday_Pay__c, Arrears_Amount__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                   Actual_Gross_Salary__c, EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c, LWF__c, Loan_Advance__c, Hold_Salary__c,
                   Held_Salary_Release__c, Total_Deductions__c, Net_Payable__c, CTC__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId
            LIMIT 1
        ];
        if (slips.isEmpty() || slips[0].Release_Status__c == 'Paid') return;

        Monthly_Payslip__c ps = slips[0];
        ps.Variable_Pay_Earned__c = variableAmount != null ? variableAmount.setScale(2) : 0;
        recomputePayslipGrossAndTaxes(ps);
    }

    private static void recomputePayslipGrossAndTaxes(Monthly_Payslip__c ps) {
        Id periodId = ps.Payroll_Period__c;
        Id employeeId = ps.Employee__c;
        Decimal basic = ps.Basic_Pay__c != null ? ps.Basic_Pay__c : 0;
        Decimal hra = ps.HRA__c != null ? ps.HRA__c : 0;
        Decimal bucket = ps.Bucket_Allowance__c != null ? ps.Bucket_Allowance__c : 0;
        Decimal conv = ps.Conveyance_Allowance__c != null ? ps.Conveyance_Allowance__c : 0;
        Decimal varPay = ps.Variable_Pay_Earned__c != null ? ps.Variable_Pay_Earned__c : 0;
        Decimal holPay = ps.Holiday_Pay__c != null ? ps.Holiday_Pay__c : 0;
        Decimal arrAmt = ps.Arrears_Amount__c != null ? ps.Arrears_Amount__c : 0;
        Decimal bonusSum = ps.Adhoc_Bonus_Amount__c != null ? ps.Adhoc_Bonus_Amount__c : 0;

        ps.Actual_Gross_Salary__c = (basic + hra + bucket + conv + varPay + holPay + arrAmt + bonusSum).setScale(2);

        // Recompute ESI and Section 192 TDS with updated taxable Gross (Basic/EPF remains unchanged)
        List<Salary_Details__c> sds = [
            SELECT Gross_Salary__c FROM Salary_Details__c WHERE Contact__c = :employeeId AND Is_Active__c = true LIMIT 1
        ];
        List<Contact> cons = [
            SELECT Professional_Tax_State__c, Work_Location__c, Tax_Regime__c FROM Contact WHERE Id = :employeeId LIMIT 1
        ];
        if (!sds.isEmpty() && !cons.isEmpty()) {
            Salary_Details__c sd = sds[0];
            Contact con = cons[0];
            Integer mNum = getMonthNumber(ps.Payroll_Period__r.Month__c);
            Integer yNum = ps.Payroll_Period__r.Year__c != null ? (Integer)ps.Payroll_Period__r.Year__c : Date.today().year();
            String fy = PayrollCalculationService.getFinancialYear(mNum, yNum);
            Decimal annualGross = sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0;
            Decimal monthlyGross = annualGross / 12;

            List<User> empUsers = [SELECT Id FROM User WHERE ContactId = :employeeId AND IsActive = true LIMIT 1];
            Tax_Declaration__c td = null;
            if (!empUsers.isEmpty()) {
                List<Tax_Declaration__c> tds = [
                    SELECT Tax_Regime__c, Section_80C_Total__c, Section_80D_Total__c, Home_Loan_Interest__c, Rent_Paid_Annual__c
                    FROM Tax_Declaration__c
                    WHERE Employee__c = :empUsers[0].Id AND Status__c = 'Approved' AND Financial_Year__c = :fy
                    LIMIT 1
                ];
                if (!tds.isEmpty()) td = tds[0];
            }

            Decimal cumTds = 0;
            for (Monthly_Payslip__c pastPs : [
                SELECT TDS__c, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c
                FROM Monthly_Payslip__c
                WHERE Employee__c = :employeeId AND Payroll_Period__c != :periodId AND TDS__c > 0
            ]) {
                Integer pm = getMonthNumber(pastPs.Payroll_Period__r.Month__c);
                Integer py = pastPs.Payroll_Period__r.Year__c != null ? (Integer)pastPs.Payroll_Period__r.Year__c : 0;
                if (PayrollCalculationService.getFinancialYear(pm, py) == fy) {
                    cumTds += pastPs.TDS__c;
                }
            }

            String ptState = String.isNotBlank(con.Professional_Tax_State__c) ? con.Professional_Tax_State__c : 'Tamil Nadu';
            PayrollCalculationService.DeductionResult calc = PayrollCalculationService.calculateDeductionsForAmount(
                basic,
                ps.Actual_Gross_Salary__c,
                monthlyGross,
                annualGross + bonusSum + varPay,
                ptState,
                td != null ? td.Tax_Regime__c : con.Tax_Regime__c,
                fy,
                td,
                mNum,
                yNum,
                cumTds
            );
            ps.ESI_Employee__c = calc.esiEmployee;
            ps.ESI_Employer_Contribution__c = calc.esiEmployer;
            ps.TDS__c = calc.tds != null ? calc.tds : 0;
            ps.CTC__c = ps.Actual_Gross_Salary__c + calc.pfEmployer + ps.ESI_Employer_Contribution__c;
        }

        Decimal thisHold = ps.Hold_Salary__c != null ? ps.Hold_Salary__c : 0;
        ps.Total_Deductions__c = calculateBaseDeductions(ps) + thisHold;
        ps.Net_Payable__c = (ps.Actual_Gross_Salary__c - ps.Total_Deductions__c) + computeNetAdditions(ps);
        update ps;
    }

    private static Integer getMonthNumber(String monthName) {
        Map<String, Integer> mapMonth = new Map<String, Integer>{
            'January' => 1, 'February' => 2, 'March' => 3, 'April' => 4, 'May' => 5, 'June' => 6,
            'July' => 7, 'August' => 8, 'September' => 9, 'October' => 10, 'November' => 11, 'December' => 12
        };
        return mapMonth.get(monthName != null ? monthName : 'January');
    }
}
