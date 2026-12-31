/**
 * @description Service managing Contractual Variable Pay payout frequency schedules (PAY-21),
 * Admin pre-payroll approvals (PAY-22), policy eligibility rules (PAY-23), and cycle deferrals (PAY-24).
 */
public without sharing class PayrollVariablePayService {

    public static final Integer EXTENDED_LOP_THRESHOLD = 30;

    public class EligibilityEvaluation {
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public String reason { get; set; }
        @AuraEnabled public Boolean isEligible { get; set; }
    }

    public class VariablePayoutRow {
        @AuraEnabled public Id payoutId { get; set; }
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String frequency { get; set; }
        @AuraEnabled public Decimal annualVariable { get; set; }
        @AuraEnabled public Decimal deferredAmount { get; set; }
        @AuraEnabled public Decimal calculatedAmount { get; set; }
        @AuraEnabled public Decimal approvedAmount { get; set; }
        @AuraEnabled public String eligibilityStatus { get; set; }
        @AuraEnabled public String eligibilityReason { get; set; }
        @AuraEnabled public String approvalStatus { get; set; }
        @AuraEnabled public Id deferredToPeriodId { get; set; }
        @AuraEnabled public String deferredToPeriodName { get; set; }
        @AuraEnabled public String deferredFromPeriodName { get; set; }
        @AuraEnabled public String remarks { get; set; }
        @AuraEnabled public Boolean isIneligibleFlag { get; set; }
    }

    public class VariablePayWorkspacePayload {
        @AuraEnabled public Id periodId { get; set; }
        @AuraEnabled public String periodName { get; set; }
        @AuraEnabled public Boolean isPeriodPaid { get; set; }
        @AuraEnabled public List<VariablePayoutRow> payouts { get; set; }
        @AuraEnabled public List<Map<String, String>> targetPeriodOptions { get; set; }
        @AuraEnabled public List<Map<String, String>> pullableEmployeeOptions { get; set; }
    }

    /**
     * @description Evaluates whether a payout frequency is scheduled in the given month (FY Apr–Mar):
     * Monthly: every month; Quarterly: Jun(6), Sep(9), Dec(12), Mar(3);
     * Half-Yearly: Sep(9), Mar(3); Annual: Mar(3).
     */
    public static Boolean isScheduledPayoutMonth(String frequency, Integer monthNum) {
        if (String.isBlank(frequency) || frequency == 'Monthly') return true;
        if (monthNum == null) return false;
        if (frequency == 'Quarterly') {
            return monthNum == 6 || monthNum == 9 || monthNum == 12 || monthNum == 3;
        }
        if (frequency == 'Half-Yearly') {
            return monthNum == 9 || monthNum == 3;
        }
        if (frequency == 'Annual') {
            return monthNum == 3;
        }
        return false;
    }

    /**
     * @description Returns nominal cycle payout amount before LOP/attendance adjustment.
     */
    public static Decimal computeCycleBaseAmount(Decimal annualVariable, String frequency) {
        Decimal ann = annualVariable != null ? annualVariable : 0;
        if (ann <= 0) return 0;
        if (frequency == 'Quarterly') return (ann / 4).setScale(2);
        if (frequency == 'Half-Yearly') return (ann / 2).setScale(2);
        if (frequency == 'Annual') return ann.setScale(2);
        return (ann / 12).setScale(2);
    }

    /**
     * @description Evaluates PAY-23 policy eligibility:
     * 1) Serving Notice Period (Exit_Date__c != null)
     * 2) On approved Maternity Leave overlapping the period
     * 3) Extended LOP (>= 30 LOP days in period)
     */
    public static EligibilityEvaluation evaluateEligibility(
        Contact con,
        Boolean onMaternityLeave,
        Decimal periodLopDays
    ) {
        EligibilityEvaluation res = new EligibilityEvaluation();
        res.isEligible = true;
        res.status = 'Eligible';
        res.reason = 'Meets policy criteria';

        if (con != null && con.Exit_Date__c != null) {
            res.isEligible = false;
            res.status = 'Ineligible - Notice Period';
            res.reason = 'Employee serving notice period (Exit Date: ' + con.Exit_Date__c.format() + ')';
        } else if (onMaternityLeave == true) {
            res.isEligible = false;
            res.status = 'Ineligible - Maternity Leave';
            res.reason = 'On approved Maternity Leave during payout cycle';
        } else if (periodLopDays != null && periodLopDays >= EXTENDED_LOP_THRESHOLD) {
            res.isEligible = false;
            res.status = 'Ineligible - Extended LOP';
            res.reason = 'Exceeded ' + EXTENDED_LOP_THRESHOLD + ' LOP days limit (' + periodLopDays.intValue() + ' days)';
        }
        return res;
    }

    private class ContactLookupMaps {
        Map<Id, Id> userToContact = new Map<Id, Id>();
        Map<String, Id> empCodeToContact = new Map<String, Id>();
        Set<String> empCodes = new Set<String>();
    }

    private static ContactLookupMaps buildContactLookupMaps(Set<Id> contactIds) {
        ContactLookupMaps maps = new ContactLookupMaps();
        if (contactIds == null || contactIds.isEmpty()) return maps;

        // 1. Authoritative platform link first: Community User.ContactId (cannot accidentally collide)
        for (User u : [
            SELECT Id, ContactId
            FROM User
            WHERE ContactId IN :contactIds
        ]) {
            if (u.ContactId != null) {
                maps.userToContact.put(u.Id, u.ContactId);
            }
        }
        // 2. Fallback for internal Standard Users linked via Contact.Internal_User__c
        for (Contact c : [
            SELECT Id, Internal_User__c, Employee_Id__c
            FROM Contact
            WHERE Id IN :contactIds
        ]) {
            if (c.Internal_User__c != null && !maps.userToContact.containsKey(c.Internal_User__c)) {
                maps.userToContact.put(c.Internal_User__c, c.Id);
            }
            if (String.isNotBlank(c.Employee_Id__c)) {
                maps.empCodes.add(c.Employee_Id__c);
                maps.empCodeToContact.put(c.Employee_Id__c.trim().toUpperCase(), c.Id);
            }
        }
        return maps;
    }

    private static Id resolveLeaveContactId(Leave_Request__c lr, ContactLookupMaps maps) {
        if (lr.Employee__c != null && maps.userToContact.containsKey(lr.Employee__c)) {
            return maps.userToContact.get(lr.Employee__c);
        }
        if (String.isNotBlank(lr.Employee_ID__c)) {
            return maps.empCodeToContact.get(lr.Employee_ID__c.trim().toUpperCase());
        }
        return null;
    }

    /**
     * @description Queries Contact IDs with Approved Maternity Leave overlapping startDate..endDate.
     * Maps Leave_Request__c.Employee__c (User) and Employee_ID__c (Employee_Id__c code) back to Contact Id.
     */
    public static Set<Id> getMaternityLeaveContactIds(Set<Id> contactIds, Date startDate, Date endDate) {
        Set<Id> res = new Set<Id>();
        if (contactIds == null || contactIds.isEmpty() || startDate == null || endDate == null) return res;

        ContactLookupMaps maps = buildContactLookupMaps(contactIds);
        Set<Id> userIds = maps.userToContact.keySet();
        if (userIds.isEmpty() && maps.empCodes.isEmpty()) return res;

        for (Leave_Request__c lr : [
            SELECT Employee__c, Employee_ID__c
            FROM Leave_Request__c
            WHERE Status__c = 'Approved'
              AND Leave_Type__r.Leave_Type_Name__c = 'Maternity Leave'
              AND Start_Date__c <= :endDate AND End_Date__c >= :startDate
              AND (Employee__c IN :userIds OR Employee_ID__c IN :maps.empCodes)
        ]) {
            Id mappedCon = resolveLeaveContactId(lr, maps);
            if (mappedCon != null) res.add(mappedCon);
        }
        return res;
    }

    /**
     * @description Queries approved Loss of Pay Leave Request days per Contact within startDate..endDate.
     * Maps Leave_Request__c.Employee__c (User) and Employee_ID__c back to Contact Id and clamps cross-month dates.
     */
    public static Map<Id, Decimal> getLopLeaveDaysByContactId(Set<Id> contactIds, Date startDate, Date endDate) {
        Map<Id, Decimal> lopByContact = new Map<Id, Decimal>();
        if (contactIds == null || contactIds.isEmpty() || startDate == null || endDate == null) return lopByContact;

        ContactLookupMaps maps = buildContactLookupMaps(contactIds);
        Set<Id> userIds = maps.userToContact.keySet();
        if (userIds.isEmpty() && maps.empCodes.isEmpty()) return lopByContact;

        for (Leave_Request__c lr : [
            SELECT Employee__c, Employee_ID__c, Start_Date__c, End_Date__c, Total_Days__c
            FROM Leave_Request__c
            WHERE Status__c = 'Approved'
              AND Leave_Type__r.Leave_Type_Name__c = 'Loss of Pay'
              AND Start_Date__c <= :endDate AND End_Date__c >= :startDate
              AND (Employee__c IN :userIds OR Employee_ID__c IN :maps.empCodes)
        ]) {
            Id mappedCon = resolveLeaveContactId(lr, maps);
            if (mappedCon == null) continue;
            Date effStart = lr.Start_Date__c < startDate ? startDate : lr.Start_Date__c;
            Date effEnd = lr.End_Date__c > endDate ? endDate : lr.End_Date__c;
            Decimal d = (effStart == lr.Start_Date__c && effEnd == lr.End_Date__c && lr.Total_Days__c != null)
                ? lr.Total_Days__c
                : Decimal.valueOf(effStart.daysBetween(effEnd) + 1);
            lopByContact.put(mappedCon, (lopByContact.containsKey(mappedCon) ? lopByContact.get(mappedCon) : 0) + d);
        }
        return lopByContact;
    }

    /**
     * @description Generates / refreshes Variable Payout review rows for the period and returns workspace data.
     */
    @AuraEnabled(cacheable=false)
    public static VariablePayWorkspacePayload prepareAndGetVariablePayouts(Id periodId) {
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
        Integer mNum = PayrollCalculationService.getMonthNumber(period.Month__c);
        Integer yNum = period.Year__c != null ? (Integer)period.Year__c : Date.today().year();
        Integer daysInMonth = Date.daysInMonth(yNum, mNum);
        Date startDate = Date.newInstance(yNum, mNum, 1);
        Date endDate = Date.newInstance(yNum, mNum, daysInMonth);
        Boolean isPeriodPaid = (period.Status__c == 'Paid' || period.Status__c == 'Released');

        // Active Salary Details with Variable Pay > 0
        Map<Id, Salary_Details__c> salaryByEmp = new Map<Id, Salary_Details__c>();
        for (Salary_Details__c sd : [
            SELECT Id, Contact__c, Variable_Pay__c, Variable_Pay_Frequency__c
            FROM Salary_Details__c
            WHERE Is_Active__c = true AND Contact__c != null
        ]) {
            salaryByEmp.put(sd.Contact__c, sd);
        }

        // Incoming deferred payouts targeted to this period
        Map<Id, Decimal> incomingDeferredSum = new Map<Id, Decimal>();
        Map<Id, Id> incomingFromPeriodMap = new Map<Id, Id>();
        for (Payroll_Variable_Payout__c defRec : [
            SELECT Id, Employee__c, Payroll_Period__c, Calculated_Amount__c
            FROM Payroll_Variable_Payout__c
            WHERE Deferred_To_Period__c = :periodId AND Approval_Status__c = 'Deferred'
        ]) {
            Decimal addAmt = defRec.Calculated_Amount__c != null ? defRec.Calculated_Amount__c : 0;
            incomingDeferredSum.put(
                defRec.Employee__c,
                (incomingDeferredSum.containsKey(defRec.Employee__c) ? incomingDeferredSum.get(defRec.Employee__c) : 0) + addAmt
            );
            if (!incomingFromPeriodMap.containsKey(defRec.Employee__c)) {
                incomingFromPeriodMap.put(defRec.Employee__c, defRec.Payroll_Period__c);
            }
        }

        // Existing rows in this period
        Map<Id, Payroll_Variable_Payout__c> existingMap = new Map<Id, Payroll_Variable_Payout__c>();
        for (Payroll_Variable_Payout__c p : [
            SELECT Id, Employee__c, Payroll_Period__c, Salary_Detail__c, Payout_Frequency__c,
                   Calculated_Amount__c, Approved_Amount__c, Deferred_Amount__c,
                   Eligibility_Status__c, Eligibility_Reason__c, Approval_Status__c,
                   Deferred_To_Period__c, Deferred_From_Period__c, Remarks__c
            FROM Payroll_Variable_Payout__c
            WHERE Payroll_Period__c = :periodId
        ]) {
            existingMap.put(p.Employee__c, p);
        }

        Set<Id> relevantContacts = new Set<Id>();
        relevantContacts.addAll(salaryByEmp.keySet());
        relevantContacts.addAll(incomingDeferredSum.keySet());
        relevantContacts.addAll(existingMap.keySet());

        Map<Id, Contact> contactMap = new Map<Id, Contact>([
            SELECT Id, Name, Employee_Id__c, User_Department__c, Exit_Date__c
            FROM Contact
            WHERE Id IN :relevantContacts
        ]);

        // Map both Community Users (User.ContactId) and Internal Standard Users (Contact.Internal_User__c) for Attendance LOP lookup
        Map<Id, Id> userToContact = buildContactLookupMaps(relevantContacts).userToContact;

        Map<Id, Decimal> lopDaysMap = getLopLeaveDaysByContactId(relevantContacts, startDate, endDate);
        for (Employee_Attendance__c att : [
            SELECT Employee_Name__c
            FROM Employee_Attendance__c
            WHERE Date__c >= :startDate AND Date__c <= :endDate
              AND Employee_Name__c IN :userToContact.keySet() AND Status__c = 'LOP'
        ]) {
            Id cId = userToContact.get(att.Employee_Name__c);
            lopDaysMap.put(cId, (lopDaysMap.containsKey(cId) ? lopDaysMap.get(cId) : 0) + 1);
        }

        Set<Id> maternityIds = getMaternityLeaveContactIds(relevantContacts, startDate, endDate);

        if (!isPeriodPaid) {
            List<Payroll_Variable_Payout__c> toUpsert = new List<Payroll_Variable_Payout__c>();
            for (Id empId : relevantContacts) {
                Salary_Details__c sd = salaryByEmp.get(empId);
                Decimal annVar = (sd != null && sd.Variable_Pay__c != null) ? sd.Variable_Pay__c : 0;
                String freq = (sd != null && String.isNotBlank(sd.Variable_Pay_Frequency__c)) ? sd.Variable_Pay_Frequency__c : 'Monthly';
                Decimal deferredAmt = incomingDeferredSum.containsKey(empId) ? incomingDeferredSum.get(empId) : 0;
                Boolean scheduledNow = isScheduledPayoutMonth(freq, mNum);

                Payroll_Variable_Payout__c existingRow = existingMap.get(empId);
                if (existingRow == null && (!scheduledNow || annVar <= 0) && deferredAmt <= 0) {
                    continue;
                }

                Decimal cycleBase = (scheduledNow && annVar > 0) ? computeCycleBaseAmount(annVar, freq) : 0;
                Contact con = contactMap.get(empId);
                Decimal empLop = lopDaysMap.containsKey(empId) ? lopDaysMap.get(empId) : 0;
                // Prorate cycle variable payout for approved LOP days when empLop > 0 (keeps 0-LOP cycles exact)
                if (cycleBase > 0 && empLop > 0 && daysInMonth > 0) {
                    Decimal paidDays = Math.max(0, daysInMonth - empLop);
                    cycleBase = (cycleBase * paidDays / daysInMonth).setScale(2);
                }
                Decimal totalCalc = (cycleBase + deferredAmt).setScale(2);

                EligibilityEvaluation evalRes = evaluateEligibility(con, maternityIds.contains(empId), empLop);
                if (evalRes.isEligible && empLop > 0 && daysInMonth > 0) {
                    Decimal paidDays = Math.max(0, daysInMonth - empLop);
                    evalRes.reason = 'Meets policy criteria (LOP-prorated: ' + paidDays.stripTrailingZeros().toPlainString() + '/' + daysInMonth + ' days)';
                }

                if (existingRow == null) {
                    Payroll_Variable_Payout__c rec = new Payroll_Variable_Payout__c(
                        Employee__c = empId,
                        Payroll_Period__c = periodId,
                        Salary_Detail__c = sd != null ? sd.Id : null,
                        Payout_Frequency__c = freq,
                        Calculated_Amount__c = totalCalc,
                        Deferred_Amount__c = deferredAmt,
                        Deferred_From_Period__c = incomingFromPeriodMap.get(empId),
                        Eligibility_Status__c = evalRes.status,
                        Eligibility_Reason__c = evalRes.reason,
                        Approved_Amount__c = evalRes.isEligible ? totalCalc : 0,
                        Approval_Status__c = evalRes.isEligible ? 'Pending Approval' : 'Excluded'
                    );
                    toUpsert.add(rec);
                } else if (existingRow.Approval_Status__c == 'Pending Approval' || existingRow.Approval_Status__c == 'Excluded') {
                    existingRow.Calculated_Amount__c = totalCalc;
                    existingRow.Deferred_Amount__c = deferredAmt;
                    if (deferredAmt > 0 && existingRow.Deferred_From_Period__c == null) {
                        existingRow.Deferred_From_Period__c = incomingFromPeriodMap.get(empId);
                    }
                    if (existingRow.Eligibility_Status__c != 'Override Eligible') {
                        existingRow.Eligibility_Status__c = evalRes.status;
                        existingRow.Eligibility_Reason__c = evalRes.reason;
                        existingRow.Approved_Amount__c = evalRes.isEligible ? totalCalc : 0;
                        existingRow.Approval_Status__c = evalRes.isEligible ? 'Pending Approval' : 'Excluded';
                    }
                    toUpsert.add(existingRow);
                }
            }
            if (!toUpsert.isEmpty()) upsert toUpsert;
        }

        // Re-query for clean UI payload
        List<Payroll_Variable_Payout__c> finalRows = [
            SELECT Id, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c, Employee__r.User_Department__c,
                   Salary_Detail__r.Variable_Pay__c, Payout_Frequency__c,
                   Calculated_Amount__c, Approved_Amount__c, Deferred_Amount__c,
                   Eligibility_Status__c, Eligibility_Reason__c, Approval_Status__c,
                   Deferred_To_Period__c, Deferred_To_Period__r.Name,
                   Deferred_From_Period__c, Deferred_From_Period__r.Name, Remarks__c
            FROM Payroll_Variable_Payout__c
            WHERE Payroll_Period__c = :periodId
            ORDER BY Employee__r.Name ASC
        ];

        Set<Id> presentInPeriod = new Set<Id>();
        List<VariablePayoutRow> uiRows = new List<VariablePayoutRow>();
        for (Payroll_Variable_Payout__c r : finalRows) {
            presentInPeriod.add(r.Employee__c);
            VariablePayoutRow w = new VariablePayoutRow();
            w.payoutId = r.Id;
            w.employeeId = r.Employee__c;
            w.empCode = r.Employee__r != null ? r.Employee__r.Employee_Id__c : '';
            w.employeeName = r.Employee__r != null ? r.Employee__r.Name : '';
            w.department = r.Employee__r != null ? r.Employee__r.User_Department__c : '';
            w.frequency = String.isNotBlank(r.Payout_Frequency__c) ? r.Payout_Frequency__c : 'Monthly';
            w.annualVariable = (r.Salary_Detail__r != null && r.Salary_Detail__r.Variable_Pay__c != null) ? r.Salary_Detail__r.Variable_Pay__c : 0;
            w.deferredAmount = r.Deferred_Amount__c != null ? r.Deferred_Amount__c : 0;
            w.calculatedAmount = r.Calculated_Amount__c != null ? r.Calculated_Amount__c : 0;
            w.approvedAmount = r.Approved_Amount__c != null ? r.Approved_Amount__c : 0;
            w.eligibilityStatus = r.Eligibility_Status__c;
            w.eligibilityReason = r.Eligibility_Reason__c;
            w.approvalStatus = r.Approval_Status__c;
            w.deferredToPeriodId = r.Deferred_To_Period__c;
            w.deferredToPeriodName = r.Deferred_To_Period__r != null ? r.Deferred_To_Period__r.Name : '';
            w.deferredFromPeriodName = r.Deferred_From_Period__r != null ? r.Deferred_From_Period__r.Name : '';
            w.remarks = r.Remarks__c;
            w.isIneligibleFlag = (r.Eligibility_Status__c != null && r.Eligibility_Status__c.startsWith('Ineligible'));
            uiRows.add(w);
        }

        // Target period options for deferral: strictly FUTURE open periods only (never past months)
        List<Map<String, String>> targetOpts = new List<Map<String, String>>();
        for (Payroll_Period__c pp : [
            SELECT Id, Name, Month__c, Year__c, Status__c
            FROM Payroll_Period__c
            WHERE Id != :periodId AND Status__c != 'Paid' AND Status__c != 'Released'
            ORDER BY Year__c ASC, CreatedDate ASC
        ]) {
            Integer ppYear = pp.Year__c != null ? (Integer)pp.Year__c : 0;
            Integer ppMonth = String.isNotBlank(pp.Month__c) ? PayrollCalculationService.getMonthNumber(pp.Month__c) : 0;
            if (ppYear > yNum || (ppYear == yNum && ppMonth > mNum)) {
                targetOpts.add(new Map<String, String>{ 'label' => pp.Name, 'value' => pp.Id });
            }
        }

        // Employees with Variable Pay > 0 not yet in this month (for manual pull-forward)
        List<Map<String, String>> pullOpts = new List<Map<String, String>>();
        for (Id empId : salaryByEmp.keySet()) {
            Salary_Details__c sd = salaryByEmp.get(empId);
            if (!presentInPeriod.contains(empId) && sd.Variable_Pay__c != null && sd.Variable_Pay__c > 0 && contactMap.containsKey(empId)) {
                Contact c = contactMap.get(empId);
                pullOpts.add(new Map<String, String>{
                    'label' => c.Name + ' (' + (String.isNotBlank(sd.Variable_Pay_Frequency__c) ? sd.Variable_Pay_Frequency__c : 'Monthly') + ')',
                    'value' => empId
                });
            }
        }

        VariablePayWorkspacePayload resPayload = new VariablePayWorkspacePayload();
        resPayload.periodId = period.Id;
        resPayload.periodName = period.Name;
        resPayload.isPeriodPaid = isPeriodPaid;
        resPayload.payouts = uiRows;
        resPayload.targetPeriodOptions = targetOpts;
        resPayload.pullableEmployeeOptions = pullOpts;
        return resPayload;
    }

    @AuraEnabled
    public static Boolean pullEmployeeVariablePayout(Id periodId, Id employeeId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null || employeeId == null) {
            throw new AuraHandledException('Period and Employee are required.');
        }
        Payroll_Period__c period = [SELECT Id, Month__c, Year__c, Status__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
        if (period.Status__c == 'Paid' || period.Status__c == 'Released') {
            throw new AuraHandledException('Cannot modify Variable Pay for a Paid/Released period.');
        }
        List<Payroll_Variable_Payout__c> existing = [
            SELECT Id FROM Payroll_Variable_Payout__c
            WHERE Payroll_Period__c = :periodId AND Employee__c = :employeeId LIMIT 1
        ];
        if (!existing.isEmpty()) return true;

        List<Salary_Details__c> sds = [
            SELECT Id, Variable_Pay__c, Variable_Pay_Frequency__c
            FROM Salary_Details__c
            WHERE Contact__c = :employeeId AND Is_Active__c = true LIMIT 1
        ];
        if (sds.isEmpty() || sds[0].Variable_Pay__c == null || sds[0].Variable_Pay__c <= 0) {
            throw new AuraHandledException('Selected employee has no Annual Variable Pay configured.');
        }
        String freq = String.isNotBlank(sds[0].Variable_Pay_Frequency__c) ? sds[0].Variable_Pay_Frequency__c : 'Monthly';
        Decimal baseAmt = computeCycleBaseAmount(sds[0].Variable_Pay__c, freq);

        Contact con = [SELECT Id, Exit_Date__c FROM Contact WHERE Id = :employeeId LIMIT 1];
        Integer mNum = PayrollCalculationService.getMonthNumber(period.Month__c);
        Integer yNum = period.Year__c != null ? (Integer)period.Year__c : Date.today().year();
        Set<Id> matSet = getMaternityLeaveContactIds(new Set<Id>{ employeeId }, Date.newInstance(yNum, mNum, 1), Date.newInstance(yNum, mNum, Date.daysInMonth(yNum, mNum)));
        EligibilityEvaluation evalRes = evaluateEligibility(con, matSet.contains(employeeId), 0);

        insert new Payroll_Variable_Payout__c(
            Employee__c = employeeId,
            Payroll_Period__c = periodId,
            Salary_Detail__c = sds[0].Id,
            Payout_Frequency__c = freq,
            Calculated_Amount__c = baseAmt,
            Approved_Amount__c = evalRes.isEligible ? baseAmt : 0,
            Eligibility_Status__c = evalRes.status,
            Eligibility_Reason__c = evalRes.reason,
            Approval_Status__c = evalRes.isEligible ? 'Pending Approval' : 'Excluded',
            Remarks__c = 'Manually triggered by HR'
        );
        return true;
    }

    @AuraEnabled
    public static Boolean approveVariablePayout(Id payoutId, Decimal approvedAmount, Boolean isOverride, String remarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (payoutId == null) throw new AuraHandledException('Payout ID is required.');
        Payroll_Variable_Payout__c rec = [
            SELECT Id, Payroll_Period__c, Employee__c, Payroll_Period__r.Status__c, Eligibility_Status__c
            FROM Payroll_Variable_Payout__c WHERE Id = :payoutId LIMIT 1
        ];
        if (rec.Payroll_Period__r.Status__c == 'Paid' || rec.Payroll_Period__r.Status__c == 'Released') {
            throw new AuraHandledException('Cannot update Variable Pay on a Paid/Released period.');
        }
        Decimal amt = (approvedAmount != null && approvedAmount >= 0) ? approvedAmount.setScale(2) : 0;
        rec.Approved_Amount__c = amt;
        rec.Approval_Status__c = 'Approved';
        if (isOverride == true || (rec.Eligibility_Status__c != null && rec.Eligibility_Status__c.startsWith('Ineligible'))) {
            rec.Eligibility_Status__c = 'Override Eligible';
        }
        rec.Deferred_To_Period__c = null;
        rec.Remarks__c = remarks;
        rec.Reviewed_By__c = UserInfo.getUserId();
        rec.Reviewed_Date__c = System.now();
        update rec;

        PayrollProcessingService.syncPayslipVariablePay(rec.Payroll_Period__c, rec.Employee__c, amt);
        return true;
    }

    @AuraEnabled
    public static Boolean excludeVariablePayout(Id payoutId, String remarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (payoutId == null) throw new AuraHandledException('Payout ID is required.');
        Payroll_Variable_Payout__c rec = [
            SELECT Id, Payroll_Period__c, Employee__c, Payroll_Period__r.Status__c
            FROM Payroll_Variable_Payout__c WHERE Id = :payoutId LIMIT 1
        ];
        if (rec.Payroll_Period__r.Status__c == 'Paid' || rec.Payroll_Period__r.Status__c == 'Released') {
            throw new AuraHandledException('Cannot update Variable Pay on a Paid/Released period.');
        }
        rec.Approved_Amount__c = 0;
        rec.Approval_Status__c = 'Excluded';
        rec.Deferred_To_Period__c = null;
        rec.Remarks__c = remarks;
        rec.Reviewed_By__c = UserInfo.getUserId();
        rec.Reviewed_Date__c = System.now();
        update rec;

        PayrollProcessingService.syncPayslipVariablePay(rec.Payroll_Period__c, rec.Employee__c, 0);
        return true;
    }

    @AuraEnabled
    public static Boolean deferVariablePayout(Id payoutId, Id targetPeriodId, String remarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (payoutId == null || targetPeriodId == null) {
            throw new AuraHandledException('Payout ID and Target Period are required for deferral.');
        }
        Payroll_Variable_Payout__c rec = [
            SELECT Id, Payroll_Period__c, Employee__c, Payroll_Period__r.Status__c
            FROM Payroll_Variable_Payout__c WHERE Id = :payoutId LIMIT 1
        ];
        if (rec.Payroll_Period__r.Status__c == 'Paid' || rec.Payroll_Period__r.Status__c == 'Released') {
            throw new AuraHandledException('Cannot defer Variable Pay from a Paid/Released period.');
        }
        if (targetPeriodId == rec.Payroll_Period__c) {
            throw new AuraHandledException('Target deferral period must be different from current period.');
        }
        rec.Approved_Amount__c = 0;
        rec.Approval_Status__c = 'Deferred';
        rec.Deferred_To_Period__c = targetPeriodId;
        rec.Remarks__c = String.isNotBlank(remarks) ? remarks : 'Deferred to future payroll cycle';
        rec.Reviewed_By__c = UserInfo.getUserId();
        rec.Reviewed_Date__c = System.now();
        update rec;

        PayrollProcessingService.syncPayslipVariablePay(rec.Payroll_Period__c, rec.Employee__c, 0);
        return true;
    }

    @AuraEnabled
    public static Integer bulkApproveEligiblePayouts(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null) throw new AuraHandledException('Payroll Period ID is required.');
        Payroll_Period__c period = [SELECT Id, Status__c FROM Payroll_Period__c WHERE Id = :periodId LIMIT 1];
        if (period.Status__c == 'Paid' || period.Status__c == 'Released') {
            throw new AuraHandledException('Cannot bulk approve on a Paid/Released period.');
        }

        List<Payroll_Variable_Payout__c> eligibleRows = [
            SELECT Id, Employee__c, Calculated_Amount__c, Approved_Amount__c
            FROM Payroll_Variable_Payout__c
            WHERE Payroll_Period__c = :periodId
              AND Approval_Status__c = 'Pending Approval'
              AND Eligibility_Status__c = 'Eligible'
        ];
        for (Payroll_Variable_Payout__c r : eligibleRows) {
            Decimal amt = (r.Approved_Amount__c != null && r.Approved_Amount__c > 0) ? r.Approved_Amount__c : (r.Calculated_Amount__c != null ? r.Calculated_Amount__c : 0);
            r.Approved_Amount__c = amt;
            r.Approval_Status__c = 'Approved';
            r.Reviewed_By__c = UserInfo.getUserId();
            r.Reviewed_Date__c = System.now();
        }
        if (!eligibleRows.isEmpty()) {
            update eligibleRows;
            for (Payroll_Variable_Payout__c r : eligibleRows) {
                PayrollProcessingService.syncPayslipVariablePay(periodId, r.Employee__c, r.Approved_Amount__c);
            }
        }
        return eligibleRows.size();
    }
}
