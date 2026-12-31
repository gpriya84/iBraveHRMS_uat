/**
 * @description Service managing Full & Final (F&F) Exit Settlements:
 * - 90-day Notice Period shortfall & Clause 12.1 set-off recovery
 * - Earned Leave (EL) encashment (eligible after 1 year of service, max 45 days cap)
 * - Statutory Gratuity (>= 5 years continuous service)
 * - Withheld final month salary capture & settlement lock
 * - Pending Active Loan balance recovery & auto-completion
 */
public without sharing class PayrollFnFService {

    public static final Integer DEFAULT_NOTICE_DAYS = 90;
    public static final Decimal MAX_EL_ENCASH_DAYS = 45;
    public static final Integer EL_MIN_SERVICE_DAYS = 365;
    public static final Integer GRATUITY_MIN_YEARS = 5;

    public class FnFEmployeeOption {
        @AuraEnabled public Id contactId { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public Date joiningDate { get; set; }
        @AuraEnabled public Date exitDate { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal monthlyBasic { get; set; }
        @AuraEnabled public Boolean hasExitDate { get; set; }
        @AuraEnabled public Id existingSettlementId { get; set; }
        @AuraEnabled public String existingSettlementName { get; set; }
        @AuraEnabled public String existingStatus { get; set; }
    }

    public class FnFRow {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public Date resignationDate { get; set; }
        @AuraEnabled public Date exitDate { get; set; }
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public String dailyRateBasis { get; set; }
        @AuraEnabled public Id heldPayslipId { get; set; }
        @AuraEnabled public String heldPayslipName { get; set; }
        @AuraEnabled public Decimal heldSalaryAmount { get; set; }
        @AuraEnabled public Integer noticeRequiredDays { get; set; }
        @AuraEnabled public Integer noticeServedDays { get; set; }
        @AuraEnabled public Integer noticeWaivedDays { get; set; }
        @AuraEnabled public Integer noticeShortfallDays { get; set; }
        @AuraEnabled public Decimal noticeRecoveryAmount { get; set; }
        @AuraEnabled public Decimal elAvailableDays { get; set; }
        @AuraEnabled public Decimal elEncashDays { get; set; }
        @AuraEnabled public Decimal elEncashmentAmount { get; set; }
        @AuraEnabled public Integer gratuityYears { get; set; }
        @AuraEnabled public Decimal gratuityAmount { get; set; }
        @AuraEnabled public Decimal otherPayablesAmount { get; set; }
        @AuraEnabled public Decimal loanRecoveryAmount { get; set; }
        @AuraEnabled public Decimal assetRecoveryAmount { get; set; }
        @AuraEnabled public Decimal tdsAmount { get; set; }
        @AuraEnabled public Decimal totalEarnings { get; set; }
        @AuraEnabled public Decimal totalRecoveries { get; set; }
        @AuraEnabled public Decimal netSettlementAmount { get; set; }
        @AuraEnabled public String remarks { get; set; }
        @AuraEnabled public Date paidDate { get; set; }
    }

    public class FnFPreviewPayload {
        @AuraEnabled public Id settlementId { get; set; }
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public Date joiningDate { get; set; }
        @AuraEnabled public Date resignationDate { get; set; }
        @AuraEnabled public Date exitDate { get; set; }
        @AuraEnabled public String serviceDurationLabel { get; set; }
        @AuraEnabled public Boolean elEligible { get; set; }
        @AuraEnabled public Boolean gratuityEligible { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal monthlyBasic { get; set; }
        @AuraEnabled public String dailyRateBasis { get; set; }
        @AuraEnabled public Decimal dailyRate { get; set; }
        @AuraEnabled public Id heldPayslipId { get; set; }
        @AuraEnabled public String heldPayslipName { get; set; }
        @AuraEnabled public String heldPeriodName { get; set; }
        @AuraEnabled public Decimal heldSalaryAmount { get; set; }
        @AuraEnabled public Integer noticeRequiredDays { get; set; }
        @AuraEnabled public Integer noticeServedDays { get; set; }
        @AuraEnabled public Integer noticeWaivedDays { get; set; }
        @AuraEnabled public Integer noticeShortfallDays { get; set; }
        @AuraEnabled public Decimal noticeRecoveryAmount { get; set; }
        @AuraEnabled public Decimal elAvailableDays { get; set; }
        @AuraEnabled public Decimal elEncashDays { get; set; }
        @AuraEnabled public Decimal elEncashmentAmount { get; set; }
        @AuraEnabled public Integer gratuityYears { get; set; }
        @AuraEnabled public Decimal gratuityAmount { get; set; }
        @AuraEnabled public Decimal otherPayablesAmount { get; set; }
        @AuraEnabled public Id loanId { get; set; }
        @AuraEnabled public String loanName { get; set; }
        @AuraEnabled public Decimal loanRecoveryAmount { get; set; }
        @AuraEnabled public Decimal assetRecoveryAmount { get; set; }
        @AuraEnabled public Decimal tdsAmount { get; set; }
        @AuraEnabled public Decimal totalEarnings { get; set; }
        @AuraEnabled public Decimal totalRecoveries { get; set; }
        @AuraEnabled public Decimal netSettlementAmount { get; set; }
        @AuraEnabled public String remarks { get; set; }
    }

    public class FnFWorkspacePayload {
        @AuraEnabled public Integer totalCount { get; set; }
        @AuraEnabled public Integer draftCount { get; set; }
        @AuraEnabled public Integer approvedCount { get; set; }
        @AuraEnabled public Integer paidCount { get; set; }
        @AuraEnabled public Integer pendingExitCount { get; set; }
        @AuraEnabled public Decimal totalNetPaid { get; set; }
        @AuraEnabled public List<FnFRow> settlements { get; set; }
        @AuraEnabled public List<FnFEmployeeOption> employeeOptions { get; set; }
    }

    @AuraEnabled(cacheable=false)
    public static FnFWorkspacePayload getFnFWorkspace() {
        PayrollSecurityUtil.assertPayrollAdmin();
        FnFWorkspacePayload ws = new FnFWorkspacePayload();
        ws.totalCount = 0;
        ws.draftCount = 0;
        ws.approvedCount = 0;
        ws.paidCount = 0;
        ws.pendingExitCount = 0;
        ws.totalNetPaid = 0;

        List<Payroll_FnF_Settlement__c> allRecs = [
            SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.User_Department__c, Employee__r.User_Designation__c,
                   Held_Payslip__c, Held_Payslip__r.Name,
                   Resignation_Date__c, Exit_Date__c, Status__c, Daily_Rate_Basis__c,
                   Held_Salary_Amount__c, Notice_Required_Days__c, Notice_Served_Days__c,
                   Notice_Waived_Days__c, Notice_Shortfall_Days__c, Notice_Recovery_Amount__c,
                   EL_Available_Days__c, EL_Encash_Days__c, EL_Encashment_Amount__c,
                   Gratuity_Years__c, Gratuity_Amount__c, Other_Payables_Amount__c,
                   Loan_Recovery_Amount__c, Asset_Recovery_Amount__c, TDS_Amount__c,
                   Total_Earnings__c, Total_Recoveries__c, Net_Settlement_Amount__c,
                   Remarks__c, Paid_Date__c
            FROM Payroll_FnF_Settlement__c
            ORDER BY CreatedDate DESC
        ];

        Map<Id, Payroll_FnF_Settlement__c> latestByEmp = new Map<Id, Payroll_FnF_Settlement__c>();
        List<FnFRow> rows = new List<FnFRow>();
        for (Payroll_FnF_Settlement__c s : allRecs) {
            ws.totalCount++;
            if (s.Status__c == 'Draft') ws.draftCount++;
            else if (s.Status__c == 'Approved') ws.approvedCount++;
            else if (s.Status__c == 'Paid') {
                ws.paidCount++;
                ws.totalNetPaid += (s.Net_Settlement_Amount__c != null ? s.Net_Settlement_Amount__c : 0);
            }
            if (s.Employee__c != null && !latestByEmp.containsKey(s.Employee__c)) {
                latestByEmp.put(s.Employee__c, s);
            }
            rows.add(mapRow(s));
        }
        ws.settlements = rows;

        Map<Id, Salary_Details__c> activeSalaries = new Map<Id, Salary_Details__c>();
        for (Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c
            FROM Salary_Details__c
            WHERE Is_Active__c = true AND Contact__c != null
        ]) {
            activeSalaries.put(sd.Contact__c, sd);
        }

        List<FnFEmployeeOption> empOpts = new List<FnFEmployeeOption>();
        for (Contact c : [
            SELECT Id, Name, Employee_Id__c, User_Department__c, User_Designation__c,
                   Date_of_joining__c, Exit_Date__c
            FROM Contact
            WHERE Id IN :activeSalaries.keySet() AND Employee_Id__c != null
            ORDER BY Exit_Date__c DESC NULLS LAST, Name ASC
        ]) {
            Salary_Details__c sd = activeSalaries.get(c.Id);
            FnFEmployeeOption opt = new FnFEmployeeOption();
            opt.contactId = c.Id;
            opt.name = c.Name;
            opt.empCode = c.Employee_Id__c;
            opt.department = c.User_Department__c;
            opt.designation = c.User_Designation__c;
            opt.joiningDate = c.Date_of_joining__c;
            opt.exitDate = c.Exit_Date__c;
            opt.hasExitDate = (c.Exit_Date__c != null);
            Decimal annGross = sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0;
            Decimal annBasic = sd.Basic_Pay_PF_Retirement_Benefits__c != null
                ? sd.Basic_Pay_PF_Retirement_Benefits__c
                : (annGross * 0.40);
            opt.monthlyGross = (annGross / 12).setScale(2);
            opt.monthlyBasic = (annBasic / 12).setScale(2);

            Payroll_FnF_Settlement__c existing = latestByEmp.get(c.Id);
            if (existing != null) {
                opt.existingSettlementId = existing.Id;
                opt.existingSettlementName = existing.Name;
                opt.existingStatus = existing.Status__c;
            } else if (opt.hasExitDate) {
                ws.pendingExitCount++;
            }
            empOpts.add(opt);
        }
        ws.employeeOptions = empOpts;
        return ws;
    }

    /**
     * @description Computes auto-populated F&F settlement preview from policy rules:
     * - Held final month salary (if Is_Salary_Held__c = true)
     * - Earned Leave encashment (EL only, >= 1 yr service, max 45 days cap)
     * - Gratuity (>= 5 yrs service: 15/26 * Basic * Years)
     * - 90-day Notice shortfall recovery & Active Loan balance recovery
     */
    @AuraEnabled(cacheable=false)
    public static FnFPreviewPayload calculateFnFPreview(
        Id employeeId,
        Date resignationDate,
        Date exitDate,
        String dailyRateBasis
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (employeeId == null) {
            throw new AuraHandledException('Employee is required.');
        }

        Contact c = [
            SELECT Id, Name, Employee_Id__c, User_Department__c, User_Designation__c,
                   Date_of_joining__c, Exit_Date__c, Internal_User__c
            FROM Contact
            WHERE Id = :employeeId
            LIMIT 1
        ];

        Date effExitDate = exitDate != null ? exitDate : (c.Exit_Date__c != null ? c.Exit_Date__c : Date.today());
        Date effResignDate = resignationDate != null ? resignationDate : effExitDate;
        String rateBasis = String.isNotBlank(dailyRateBasis) ? dailyRateBasis : 'Gross / 30';

        List<Salary_Details__c> sds = [
            SELECT Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c, Basic_Percentage__c
            FROM Salary_Details__c
            WHERE Contact__c = :employeeId AND Is_Active__c = true
            LIMIT 1
        ];
        if (sds.isEmpty()) {
            throw new AuraHandledException('No active Salary Details found for ' + c.Name + '.');
        }
        Salary_Details__c sd = sds[0];
        Decimal annGross = sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0;
        Decimal monthlyGross = (annGross / 12).setScale(2);
        Decimal annBasic = sd.Basic_Pay_PF_Retirement_Benefits__c != null
            ? sd.Basic_Pay_PF_Retirement_Benefits__c
            : (annGross * ((sd.Basic_Percentage__c != null ? sd.Basic_Percentage__c : 40) / 100));
        Decimal monthlyBasic = (annBasic / 12).setScale(2);

        Decimal dailyRate = (rateBasis == 'Basic / 30')
            ? (monthlyBasic / 30).setScale(2)
            : (monthlyGross / 30).setScale(2);

        // Service tenure check
        Integer serviceDays = (c.Date_of_joining__c != null && effExitDate >= c.Date_of_joining__c)
            ? c.Date_of_joining__c.daysBetween(effExitDate)
            : 0;
        Integer completedYears = serviceDays / 365;
        Integer remMonths = Math.mod(serviceDays, 365) / 30;
        Boolean elEligible = (serviceDays >= EL_MIN_SERVICE_DAYS);
        Boolean gratuityEligible = (completedYears >= GRATUITY_MIN_YEARS);

        // Held final month salary check
        Id heldSlipId = null;
        String heldSlipName = '';
        String heldPeriodName = '';
        Decimal heldSalaryAmt = 0;
        for (Monthly_Payslip__c ps : [
            SELECT Id, Name, Payroll_Period__r.Name, Net_Payable__c, Hold_Salary__c, Is_Partial_Hold__c
            FROM Monthly_Payslip__c
            WHERE Employee__c = :employeeId
              AND (Is_Salary_Held__c = true OR (Is_Partial_Hold__c = true AND Settlement_Status__c = 'Pending Settlement'))
              AND Release_Status__c != 'Released'
            ORDER BY CreatedDate DESC
            LIMIT 1
        ]) {
            heldSlipId = ps.Id;
            heldSlipName = ps.Name;
            heldPeriodName = ps.Payroll_Period__r != null ? ps.Payroll_Period__r.Name : '';
            if (ps.Is_Partial_Hold__c == true && ps.Hold_Salary__c != null && ps.Hold_Salary__c > 0) {
                heldSalaryAmt = ps.Hold_Salary__c.setScale(2);
            } else {
                heldSalaryAmt = ps.Net_Payable__c != null ? ps.Net_Payable__c.setScale(2) : 0;
            }
        }

        // Earned Leave (EL) available balance lookup via User
        Set<Id> userIds = new Set<Id>();
        if (c.Internal_User__c != null) userIds.add(c.Internal_User__c);
        for (User u : [SELECT Id FROM User WHERE ContactId = :employeeId]) {
            userIds.add(u.Id);
        }

        Decimal elAvailable = 0;
        if (!userIds.isEmpty()) {
            for (Employee_Leave_Balance__c bal : [
                SELECT Available__c
                FROM Employee_Leave_Balance__c
                WHERE Employee__c IN :userIds
                  AND Is_Active__c = true
                  AND (Leave_Type__r.Leave_Code__c = 'EL' OR Leave_Type_Name__c = 'Earned Leave')
                ORDER BY Year__c DESC, CreatedDate DESC
                LIMIT 1
            ]) {
                elAvailable = bal.Available__c != null ? bal.Available__c : 0;
            }
        }
        Decimal elEncashDays = (elEligible && elAvailable > 0)
            ? Math.min(elAvailable, MAX_EL_ENCASH_DAYS).setScale(2)
            : 0;
        Decimal elEncashAmt = (elEncashDays * dailyRate).setScale(2);

        // Statutory Gratuity
        Decimal gratuityAmt = gratuityEligible
            ? (((15.0 / 26.0) * monthlyBasic * completedYears)).setScale(2)
            : 0;

        // 90-day Notice Period computation
        Integer servedDays = (effResignDate != null && effExitDate >= effResignDate)
            ? effResignDate.daysBetween(effExitDate) + 1
            : 0;
        Integer shortfallDays = Math.max(0, DEFAULT_NOTICE_DAYS - servedDays);
        Decimal noticeRecAmt = (Decimal.valueOf(shortfallDays) * dailyRate).setScale(2);

        // Active / On Hold Loan recovery
        Id loanId = null;
        String loanName = '';
        Decimal loanRecoveryAmt = 0;
        for (Employee_Loan__c loan : [
            SELECT Id, Name, Outstanding_Balance__c
            FROM Employee_Loan__c
            WHERE Employee__c = :employeeId
              AND (Status__c = 'Active' OR Status__c = 'On Hold')
              AND Outstanding_Balance__c > 0
            ORDER BY CreatedDate DESC
            LIMIT 1
        ]) {
            loanId = loan.Id;
            loanName = loan.Name;
            loanRecoveryAmt = loan.Outstanding_Balance__c != null ? loan.Outstanding_Balance__c.setScale(2) : 0;
        }

        Decimal totalEarn = (heldSalaryAmt + elEncashAmt + gratuityAmt).setScale(2);
        Decimal totalRec = (noticeRecAmt + loanRecoveryAmt).setScale(2);
        Decimal netAmt = (totalEarn - totalRec).setScale(2);

        FnFPreviewPayload p = new FnFPreviewPayload();
        p.employeeId = c.Id;
        p.employeeName = c.Name;
        p.empCode = c.Employee_Id__c;
        p.department = c.User_Department__c;
        p.designation = c.User_Designation__c;
        p.joiningDate = c.Date_of_joining__c;
        p.resignationDate = effResignDate;
        p.exitDate = effExitDate;
        p.serviceDurationLabel = completedYears + ' yr(s) ' + remMonths + ' mo(s)';
        p.elEligible = elEligible;
        p.gratuityEligible = gratuityEligible;
        p.monthlyGross = monthlyGross;
        p.monthlyBasic = monthlyBasic;
        p.dailyRateBasis = rateBasis;
        p.dailyRate = dailyRate;
        p.heldPayslipId = heldSlipId;
        p.heldPayslipName = heldSlipName;
        p.heldPeriodName = heldPeriodName;
        p.heldSalaryAmount = heldSalaryAmt;
        p.noticeRequiredDays = DEFAULT_NOTICE_DAYS;
        p.noticeServedDays = servedDays;
        p.noticeWaivedDays = 0;
        p.noticeShortfallDays = shortfallDays;
        p.noticeRecoveryAmount = noticeRecAmt;
        p.elAvailableDays = elAvailable;
        p.elEncashDays = elEncashDays;
        p.elEncashmentAmount = elEncashAmt;
        p.gratuityYears = gratuityEligible ? completedYears : 0;
        p.gratuityAmount = gratuityAmt;
        p.otherPayablesAmount = 0;
        p.loanId = loanId;
        p.loanName = loanName;
        p.loanRecoveryAmount = loanRecoveryAmt;
        p.assetRecoveryAmount = 0;
        p.tdsAmount = 0;
        p.totalEarnings = totalEarn;
        p.totalRecoveries = totalRec;
        p.netSettlementAmount = netAmt;
        return p;
    }

    @AuraEnabled
    public static Id saveFnFSettlement(String payloadJson) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (String.isBlank(payloadJson)) {
            throw new AuraHandledException('Settlement payload is required.');
        }
        FnFPreviewPayload p = (FnFPreviewPayload)JSON.deserialize(payloadJson, FnFPreviewPayload.class);
        if (p.employeeId == null) {
            throw new AuraHandledException('Employee ID is required.');
        }

        Payroll_FnF_Settlement__c rec;
        if (p.settlementId != null) {
            rec = [SELECT Id, Status__c FROM Payroll_FnF_Settlement__c WHERE Id = :p.settlementId LIMIT 1];
            if (rec.Status__c == 'Paid') {
                throw new AuraHandledException('Cannot modify a settlement that has already been marked Paid.');
            }
        } else {
            rec = new Payroll_FnF_Settlement__c(Status__c = 'Draft', Employee__c = p.employeeId);
        }

        Decimal heldAmt = val(p.heldSalaryAmount);
        Decimal elAmt = val(p.elEncashmentAmount);
        Decimal gratAmt = val(p.gratuityAmount);
        Decimal otherPay = val(p.otherPayablesAmount);
        Decimal noticeRec = val(p.noticeRecoveryAmount);
        Decimal loanRec = val(p.loanRecoveryAmount);
        Decimal assetRec = val(p.assetRecoveryAmount);
        Decimal tdsAmt = val(p.tdsAmount);

        Decimal totalEarn = (heldAmt + elAmt + gratAmt + otherPay).setScale(2);
        Decimal totalRec = (noticeRec + loanRec + assetRec + tdsAmt).setScale(2);
        Decimal netAmt = (totalEarn - totalRec).setScale(2);

        Integer reqDays = p.noticeRequiredDays != null ? p.noticeRequiredDays : DEFAULT_NOTICE_DAYS;
        Integer srvDays = p.noticeServedDays != null ? p.noticeServedDays : 0;
        Integer waivDays = p.noticeWaivedDays != null ? p.noticeWaivedDays : 0;
        Integer shortDays = Math.max(0, reqDays - srvDays - waivDays);

        rec.Held_Payslip__c = p.heldPayslipId;
        rec.Resignation_Date__c = p.resignationDate;
        rec.Exit_Date__c = p.exitDate;
        rec.Daily_Rate_Basis__c = String.isNotBlank(p.dailyRateBasis) ? p.dailyRateBasis : 'Gross / 30';
        rec.Held_Salary_Amount__c = heldAmt;
        rec.Notice_Required_Days__c = reqDays;
        rec.Notice_Served_Days__c = srvDays;
        rec.Notice_Waived_Days__c = waivDays;
        rec.Notice_Shortfall_Days__c = shortDays;
        rec.Notice_Recovery_Amount__c = noticeRec;
        rec.EL_Available_Days__c = val(p.elAvailableDays);
        rec.EL_Encash_Days__c = val(p.elEncashDays);
        rec.EL_Encashment_Amount__c = elAmt;
        rec.Gratuity_Years__c = p.gratuityYears != null ? p.gratuityYears : 0;
        rec.Gratuity_Amount__c = gratAmt;
        rec.Other_Payables_Amount__c = otherPay;
        rec.Loan_Recovery_Amount__c = loanRec;
        rec.Asset_Recovery_Amount__c = assetRec;
        rec.TDS_Amount__c = tdsAmt;
        rec.Total_Earnings__c = totalEarn;
        rec.Total_Recoveries__c = totalRec;
        rec.Net_Settlement_Amount__c = netAmt;
        rec.Remarks__c = p.remarks;

        upsert rec;
        return rec.Id;
    }

    @AuraEnabled
    public static Boolean approveFnFSettlement(Id settlementId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (settlementId == null) throw new AuraHandledException('Settlement ID is required.');
        Payroll_FnF_Settlement__c rec = [
            SELECT Id, Status__c FROM Payroll_FnF_Settlement__c WHERE Id = :settlementId LIMIT 1
        ];
        if (rec.Status__c == 'Paid') {
            throw new AuraHandledException('Settlement is already Paid.');
        }
        rec.Status__c = 'Approved';
        rec.Approved_By__c = UserInfo.getUserId();
        rec.Approved_Date__c = System.now();
        update rec;
        return true;
    }

    /**
     * @description Finalizes F&F Settlement as Paid:
     * 1) Marks Settlement Paid
     * 2) Clears/releases linked Held Payslip so it cannot be paid twice in regular payroll
     * 3) Posts final Loan Repayment receipt for recovered Loan balance (auto-completes loan)
     * 4) Records Earned Leave encashment usage & deactivates active EL balance
     */
    @AuraEnabled
    public static Boolean markFnFAsPaid(Id settlementId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (settlementId == null) throw new AuraHandledException('Settlement ID is required.');
        Payroll_FnF_Settlement__c rec = [
            SELECT Id, Name, Employee__c, Held_Payslip__c, Held_Salary_Amount__c,
                   Loan_Recovery_Amount__c, EL_Encash_Days__c, Exit_Date__c, Status__c,
                   Approved_By__c, Approved_Date__c
            FROM Payroll_FnF_Settlement__c
            WHERE Id = :settlementId
            LIMIT 1
        ];
        if (rec.Status__c == 'Paid') {
            throw new AuraHandledException('Settlement is already marked Paid.');
        }

        rec.Status__c = 'Paid';
        rec.Paid_Date__c = Date.today();
        if (rec.Approved_By__c == null) {
            rec.Approved_By__c = UserInfo.getUserId();
            rec.Approved_Date__c = System.now();
        }
        update rec;

        // 1. Ensure Contact Exit Date is stamped
        if (rec.Employee__c != null && rec.Exit_Date__c != null) {
            Contact empCon = [SELECT Id, Exit_Date__c, Internal_User__c FROM Contact WHERE Id = :rec.Employee__c LIMIT 1];
            if (empCon.Exit_Date__c == null) {
                empCon.Exit_Date__c = rec.Exit_Date__c;
                update empCon;
            }
        }

        // 2. Mark Held Month 3 Payslip settled so it is not double-disbursed
        if (rec.Held_Payslip__c != null) {
            Monthly_Payslip__c ps = [
                SELECT Id, Is_Salary_Held__c, Release_Status__c, Settlement_Status__c
                FROM Monthly_Payslip__c
                WHERE Id = :rec.Held_Payslip__c
                LIMIT 1
            ];
            ps.Is_Salary_Held__c = false;
            ps.Release_Status__c = 'Released';
            ps.Released_Date__c = System.now();
            ps.Released_By__c = UserInfo.getName();
            ps.Settlement_Status__c = 'Settled';
            ps.Settlement_Date__c = Date.today();
            ps.Settlement_Remarks__c = 'Settled via Full & Final Settlement ' + rec.Name;
            update ps;
        }

        // 3. Settle Active / On Hold Loan balance via Direct Loan_Repayment__c ledger
        if (rec.Employee__c != null && rec.Loan_Recovery_Amount__c != null && rec.Loan_Recovery_Amount__c > 0) {
            List<Employee_Loan__c> activeLoans = [
                SELECT Id, Outstanding_Balance__c
                FROM Employee_Loan__c
                WHERE Employee__c = :rec.Employee__c
                  AND (Status__c = 'Active' OR Status__c = 'On Hold')
                  AND Outstanding_Balance__c > 0
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
            if (!activeLoans.isEmpty()) {
                Employee_Loan__c loan = activeLoans[0];
                Decimal payAmt = Math.min(rec.Loan_Recovery_Amount__c, loan.Outstanding_Balance__c).setScale(2);
                if (payAmt > 0) {
                    insert new Loan_Repayment__c(
                        Employee_Loan__c = loan.Id,
                        Amount_Deducted__c = payAmt,
                        Deduction_Date__c = Date.today()
                    );
                }
            }
        }

        // 4. Consume Encashed Earned Leave balance
        if (rec.Employee__c != null && rec.EL_Encash_Days__c != null && rec.EL_Encash_Days__c > 0) {
            Set<Id> userIds = new Set<Id>();
            Contact c = [SELECT Id, Internal_User__c FROM Contact WHERE Id = :rec.Employee__c LIMIT 1];
            if (c.Internal_User__c != null) userIds.add(c.Internal_User__c);
            for (User u : [SELECT Id FROM User WHERE ContactId = :rec.Employee__c]) userIds.add(u.Id);
            if (!userIds.isEmpty()) {
                List<Employee_Leave_Balance__c> bals = [
                    SELECT Id, Used__c, Is_Active__c
                    FROM Employee_Leave_Balance__c
                    WHERE Employee__c IN :userIds
                      AND Is_Active__c = true
                      AND (Leave_Type__r.Leave_Code__c = 'EL' OR Leave_Type_Name__c = 'Earned Leave')
                    ORDER BY Year__c DESC, CreatedDate DESC
                    LIMIT 1
                ];
                if (!bals.isEmpty()) {
                    Employee_Leave_Balance__c bal = bals[0];
                    bal.Used__c = (bal.Used__c != null ? bal.Used__c : 0) + rec.EL_Encash_Days__c;
                    bal.Is_Active__c = false;
                    update bal;
                }
            }
        }

        return true;
    }

    @AuraEnabled(cacheable=false)
    public static String getFnFPDFBase64(Id settlementId) {
        PayrollSecurityUtil.assertFnFAccess(settlementId);
        if (settlementId == null) throw new AuraHandledException('Settlement ID is required.');
        PageReference pdf = Page.FnFSettlementVF;
        pdf.getParameters().put('id', settlementId);
        Blob pdfBlob = Test.isRunningTest() ? Blob.valueOf('Mock FnF PDF') : pdf.getContentAsPDF();
        return EncodingUtil.base64Encode(pdfBlob);
    }

    private static Decimal val(Decimal d) {
        return d != null ? d.setScale(2) : 0;
    }

    private static FnFRow mapRow(Payroll_FnF_Settlement__c s) {
        FnFRow r = new FnFRow();
        r.id = s.Id;
        r.name = s.Name;
        r.employeeId = s.Employee__c;
        r.employeeName = s.Employee__r != null ? s.Employee__r.Name : '';
        r.empCode = s.Employee__r != null ? s.Employee__r.Employee_Id__c : '';
        r.department = s.Employee__r != null ? s.Employee__r.User_Department__c : '';
        r.designation = s.Employee__r != null ? s.Employee__r.User_Designation__c : '';
        r.resignationDate = s.Resignation_Date__c;
        r.exitDate = s.Exit_Date__c;
        r.status = s.Status__c;
        r.dailyRateBasis = s.Daily_Rate_Basis__c;
        r.heldPayslipId = s.Held_Payslip__c;
        r.heldPayslipName = s.Held_Payslip__r != null ? s.Held_Payslip__r.Name : '';
        r.heldSalaryAmount = val(s.Held_Salary_Amount__c);
        r.noticeRequiredDays = s.Notice_Required_Days__c != null ? s.Notice_Required_Days__c.intValue() : DEFAULT_NOTICE_DAYS;
        r.noticeServedDays = s.Notice_Served_Days__c != null ? s.Notice_Served_Days__c.intValue() : 0;
        r.noticeWaivedDays = s.Notice_Waived_Days__c != null ? s.Notice_Waived_Days__c.intValue() : 0;
        r.noticeShortfallDays = s.Notice_Shortfall_Days__c != null ? s.Notice_Shortfall_Days__c.intValue() : 0;
        r.noticeRecoveryAmount = val(s.Notice_Recovery_Amount__c);
        r.elAvailableDays = val(s.EL_Available_Days__c);
        r.elEncashDays = val(s.EL_Encash_Days__c);
        r.elEncashmentAmount = val(s.EL_Encashment_Amount__c);
        r.gratuityYears = s.Gratuity_Years__c != null ? s.Gratuity_Years__c.intValue() : 0;
        r.gratuityAmount = val(s.Gratuity_Amount__c);
        r.otherPayablesAmount = val(s.Other_Payables_Amount__c);
        r.loanRecoveryAmount = val(s.Loan_Recovery_Amount__c);
        r.assetRecoveryAmount = val(s.Asset_Recovery_Amount__c);
        r.tdsAmount = val(s.TDS_Amount__c);
        r.totalEarnings = val(s.Total_Earnings__c);
        r.totalRecoveries = val(s.Total_Recoveries__c);
        r.netSettlementAmount = val(s.Net_Settlement_Amount__c);
        r.remarks = s.Remarks__c;
        r.paidDate = s.Paid_Date__c;
        return r;
    }
}
