/**
 * @description Controller powering Payroll Dashboard Admin Loans & Advances hub
 * and Employee Self-Service My Loans & Advances portal.
 * Respects EmployeeLoanTrigger policy rules (one Active loan per employee, max 2x Monthly Gross).
 */
public without sharing class LoanManagementController {

    public class RepaymentRow {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public Decimal amountDeducted { get; set; }
        @AuraEnabled public Date deductionDate { get; set; }
        @AuraEnabled public String sourceType { get; set; }
        @AuraEnabled public String periodName { get; set; }
        @AuraEnabled public String payslipName { get; set; }
    }

    public class LoanRow {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public Decimal loanAmount { get; set; }
        @AuraEnabled public Integer totalInstallments { get; set; }
        @AuraEnabled public Decimal installmentAmount { get; set; }
        @AuraEnabled public Decimal totalRepaid { get; set; }
        @AuraEnabled public Decimal outstandingBalance { get; set; }
        @AuraEnabled public Decimal progressPercent { get; set; }
        @AuraEnabled public Decimal oneTimeOverride { get; set; }
        @AuraEnabled public Date appliedDate { get; set; }
        @AuraEnabled public Date disbursementDate { get; set; }
        @AuraEnabled public Date deductionStartDate { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal maxAllowedLoan { get; set; }
        @AuraEnabled public Integer estimatedRemainingMonths { get; set; }
        @AuraEnabled public List<RepaymentRow> repayments { get; set; }
    }

    public class EmployeeLoanOption {
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal maxAllowedLoan { get; set; }
        @AuraEnabled public Boolean hasActiveLoan { get; set; }
        @AuraEnabled public String activeLoanName { get; set; }
    }

    public class AdminLoanWorkspace {
        @AuraEnabled public Integer activeCount { get; set; }
        @AuraEnabled public Integer onHoldCount { get; set; }
        @AuraEnabled public Integer completedCount { get; set; }
        @AuraEnabled public Decimal totalActivePrincipal { get; set; }
        @AuraEnabled public Decimal totalActiveRepaid { get; set; }
        @AuraEnabled public Decimal totalActiveOutstanding { get; set; }
        @AuraEnabled public List<LoanRow> loans { get; set; }
        @AuraEnabled public List<EmployeeLoanOption> employeeOptions { get; set; }
    }

    public class EmployeeLoanDashboard {
        @AuraEnabled public Boolean employeeFound { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String empCode { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal maxAllowedLoan { get; set; }
        @AuraEnabled public Boolean hasActiveLoan { get; set; }
        @AuraEnabled public Decimal activeLoanAmount { get; set; }
        @AuraEnabled public Decimal activePaidAmount { get; set; }
        @AuraEnabled public Decimal activeRemainingBalance { get; set; }
        @AuraEnabled public List<LoanRow> loans { get; set; }
    }

    /**
     * @description Loads complete Admin Loan workspace: KPI summary, all loans with repayment ledger,
     * and eligible employee list with 2-month gross limits & active-loan flags.
     */
    @AuraEnabled(cacheable=false)
    public static AdminLoanWorkspace getAdminLoanWorkspace() {
        PayrollSecurityUtil.assertPayrollAdmin();
        AdminLoanWorkspace ws = new AdminLoanWorkspace();
        ws.activeCount = 0;
        ws.onHoldCount = 0;
        ws.completedCount = 0;
        ws.totalActivePrincipal = 0;
        ws.totalActiveRepaid = 0;
        ws.totalActiveOutstanding = 0;

        Map<Id, Decimal> annualGrossByEmp = new Map<Id, Decimal>();
        for (Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c
            FROM Salary_Details__c
            WHERE Is_Active__c = true AND Contact__c != null
        ]) {
            annualGrossByEmp.put(sd.Contact__c, sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0);
        }

        List<Employee_Loan__c> allLoans = [
            SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.User_Department__c, Employee__r.User_Designation__c,
                   Loan_Amount__c, Total_Installments__c, Installment_Amount__c,
                   Total_Repaid_Amount__c, Outstanding_Balance__c, One_Time_Override_Amount__c,
                   Loan_Applied_Date__c, Disbursement_Date__c, Deduction_Start_Date__c, Status__c,
                   (SELECT Id, Name, Amount_Deducted__c, Deduction_Date__c,
                           Monthly_Payslip__c, Monthly_Payslip__r.Name,
                           Monthly_Payslip__r.Payroll_Period__r.Name
                    FROM Loan_Repayments__r
                    ORDER BY Deduction_Date__c DESC, CreatedDate DESC)
            FROM Employee_Loan__c
            ORDER BY CreatedDate DESC
        ];

        Map<Id, String> activeLoanNameByEmp = new Map<Id, String>();
        for (Employee_Loan__c l : allLoans) {
            if (l.Status__c == 'Active') {
                ws.activeCount++;
                ws.totalActivePrincipal += (l.Loan_Amount__c != null ? l.Loan_Amount__c : 0);
                ws.totalActiveRepaid += (l.Total_Repaid_Amount__c != null ? l.Total_Repaid_Amount__c : 0);
                ws.totalActiveOutstanding += (l.Outstanding_Balance__c != null ? l.Outstanding_Balance__c : 0);
                if (l.Employee__c != null) {
                    activeLoanNameByEmp.put(l.Employee__c, l.Name);
                }
            } else if (l.Status__c == 'On Hold') {
                ws.onHoldCount++;
            } else if (l.Status__c == 'Completed') {
                ws.completedCount++;
            }
        }

        ws.loans = buildLoanRows(allLoans, annualGrossByEmp);

        List<EmployeeLoanOption> empOpts = new List<EmployeeLoanOption>();
        for (Contact c : [
            SELECT Id, Name, Employee_Id__c, User_Department__c
            FROM Contact
            WHERE Id IN :annualGrossByEmp.keySet() AND Employee_Id__c != null
            ORDER BY Name ASC
        ]) {
            Decimal annGross = annualGrossByEmp.get(c.Id);
            EmployeeLoanOption opt = new EmployeeLoanOption();
            opt.employeeId = c.Id;
            opt.name = c.Name;
            opt.empCode = c.Employee_Id__c;
            opt.department = c.User_Department__c;
            opt.monthlyGross = (annGross / 12).setScale(2);
            opt.maxAllowedLoan = (annGross / 6).setScale(2);
            opt.hasActiveLoan = activeLoanNameByEmp.containsKey(c.Id);
            opt.activeLoanName = activeLoanNameByEmp.get(c.Id);
            empOpts.add(opt);
        }
        ws.employeeOptions = empOpts;
        return ws;
    }

    /**
     * @description Loads self-service Loan & Advance details for the logged-in employee.
     */
    @AuraEnabled(cacheable=false)
    public static EmployeeLoanDashboard getMyLoanDashboard() {
        EmployeeLoanDashboard dash = new EmployeeLoanDashboard();
        dash.employeeFound = false;
        dash.hasActiveLoan = false;
        dash.activeLoanAmount = 0;
        dash.activePaidAmount = 0;
        dash.activeRemainingBalance = 0;
        dash.loans = new List<LoanRow>();

        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null) {
            return dash;
        }

        dash.employeeFound = true;
        dash.employeeName = emp.Name;
        dash.empCode = emp.Employee_Id__c;

        Map<Id, Decimal> annualGrossByEmp = new Map<Id, Decimal>();
        for (Salary_Details__c sd : [
            SELECT Contact__c, Gross_Salary__c
            FROM Salary_Details__c
            WHERE Contact__c = :emp.Id AND Is_Active__c = true
            LIMIT 1
        ]) {
            Decimal ann = sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0;
            annualGrossByEmp.put(emp.Id, ann);
            dash.monthlyGross = (ann / 12).setScale(2);
            dash.maxAllowedLoan = (ann / 6).setScale(2);
        }

        List<Employee_Loan__c> myLoans = [
            SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.User_Department__c, Employee__r.User_Designation__c,
                   Loan_Amount__c, Total_Installments__c, Installment_Amount__c,
                   Total_Repaid_Amount__c, Outstanding_Balance__c, One_Time_Override_Amount__c,
                   Loan_Applied_Date__c, Disbursement_Date__c, Deduction_Start_Date__c, Status__c,
                   (SELECT Id, Name, Amount_Deducted__c, Deduction_Date__c,
                           Monthly_Payslip__c, Monthly_Payslip__r.Name,
                           Monthly_Payslip__r.Payroll_Period__r.Name
                    FROM Loan_Repayments__r
                    ORDER BY Deduction_Date__c DESC, CreatedDate DESC)
            FROM Employee_Loan__c
            WHERE Employee__c = :emp.Id
            ORDER BY CreatedDate DESC
        ];

        for (Employee_Loan__c l : myLoans) {
            if (l.Status__c == 'Active') {
                dash.hasActiveLoan = true;
                dash.activeLoanAmount = l.Loan_Amount__c != null ? l.Loan_Amount__c : 0;
                dash.activePaidAmount = l.Total_Repaid_Amount__c != null ? l.Total_Repaid_Amount__c : 0;
                dash.activeRemainingBalance = l.Outstanding_Balance__c != null ? l.Outstanding_Balance__c : 0;
                break;
            }
        }

        dash.loans = buildLoanRows(myLoans, annualGrossByEmp);
        return dash;
    }

    /**
     * @description Issues a new Active loan after validating 1-active-loan and 2x Gross limit.
     */
    @AuraEnabled
    public static Id createEmployeeLoan(
        Id employeeId,
        Decimal loanAmount,
        Integer totalInstallments,
        Date deductionStartDate,
        Date disbursementDate
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (employeeId == null || loanAmount == null || loanAmount <= 0 || totalInstallments == null || totalInstallments <= 0) {
            throw new AuraHandledException('Employee, positive Loan Amount, and positive Total Installments are required.');
        }

        List<Employee_Loan__c> existingActive = [
            SELECT Id, Name FROM Employee_Loan__c
            WHERE Employee__c = :employeeId AND Status__c = 'Active'
            LIMIT 1
        ];
        if (!existingActive.isEmpty()) {
            throw new AuraHandledException('Employee already has an Active loan (' + existingActive[0].Name + '). Only one Active loan is permitted per employee.');
        }

        List<Salary_Details__c> sds = [
            SELECT Gross_Salary__c FROM Salary_Details__c
            WHERE Contact__c = :employeeId AND Is_Active__c = true
            LIMIT 1
        ];
        if (sds.isEmpty() || sds[0].Gross_Salary__c == null || sds[0].Gross_Salary__c <= 0) {
            throw new AuraHandledException('No active Salary Details found for this employee.');
        }
        Decimal maxAllowed = (sds[0].Gross_Salary__c / 6).setScale(2);
        if (loanAmount > maxAllowed) {
            throw new AuraHandledException('Loan amount exceeds 2 months Gross Salary limit (Max: ₹' + maxAllowed.format() + ').');
        }

        Date todayDate = Date.today();
        Employee_Loan__c loan = new Employee_Loan__c(
            Employee__c = employeeId,
            Loan_Amount__c = loanAmount.setScale(2),
            Total_Installments__c = totalInstallments,
            Deduction_Start_Date__c = deductionStartDate != null ? deductionStartDate : todayDate,
            Disbursement_Date__c = disbursementDate != null ? disbursementDate : todayDate,
            Loan_Applied_Date__c = todayDate,
            Status__c = 'Active'
        );
        try {
            insert loan;
            return loan.Id;
        } catch (DmlException ex) {
            throw new AuraHandledException(ex.getDmlMessage(0));
        }
    }

    /**
     * @description Updates loan lifecycle status (Active, On Hold, Cancelled, Completed).
     */
    @AuraEnabled
    public static Boolean updateLoanStatus(Id loanId, String newStatus) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (loanId == null || String.isBlank(newStatus)) {
            throw new AuraHandledException('Loan ID and Status are required.');
        }
        Set<String> allowed = new Set<String>{ 'Active', 'On Hold', 'Completed', 'Cancelled' };
        if (!allowed.contains(newStatus)) {
            throw new AuraHandledException('Invalid Loan status: ' + newStatus);
        }
        try {
            Employee_Loan__c loan = [SELECT Id, Status__c FROM Employee_Loan__c WHERE Id = :loanId LIMIT 1];
            loan.Status__c = newStatus;
            update loan;
            return true;
        } catch (DmlException ex) {
            throw new AuraHandledException(ex.getDmlMessage(0));
        }
    }

    /**
     * @description Sets or clears a one-time EMI override for the next payroll execution.
     */
    @AuraEnabled
    public static Boolean setOneTimeOverride(Id loanId, Decimal overrideAmount) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (loanId == null) {
            throw new AuraHandledException('Loan ID is required.');
        }
        Employee_Loan__c loan = [
            SELECT Id, Status__c, Outstanding_Balance__c, One_Time_Override_Amount__c
            FROM Employee_Loan__c
            WHERE Id = :loanId
            LIMIT 1
        ];
        if (loan.Status__c != 'Active') {
            throw new AuraHandledException('One-time EMI override can only be set on an Active loan.');
        }
        if (overrideAmount == null || overrideAmount <= 0) {
            loan.One_Time_Override_Amount__c = null;
        } else {
            Decimal cap = loan.Outstanding_Balance__c != null ? loan.Outstanding_Balance__c : overrideAmount;
            if (overrideAmount > cap) {
                throw new AuraHandledException('Override amount cannot exceed Remaining Balance (₹' + cap.setScale(2) + ').');
            }
            loan.One_Time_Override_Amount__c = overrideAmount.setScale(2);
        }
        update loan;
        return true;
    }

    /**
     * @description Records an out-of-payroll direct/cash/UPI loan repayment and updates balance.
     */
    @AuraEnabled
    public static Boolean recordDirectRepayment(Id loanId, Decimal amount, Date repaymentDate) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (loanId == null || amount == null || amount <= 0) {
            throw new AuraHandledException('Loan ID and positive Repayment Amount are required.');
        }
        Employee_Loan__c loan = [
            SELECT Id, Status__c, Outstanding_Balance__c
            FROM Employee_Loan__c
            WHERE Id = :loanId
            LIMIT 1
        ];
        if (loan.Status__c == 'Completed' || loan.Status__c == 'Cancelled') {
            throw new AuraHandledException('Cannot record repayment on a ' + loan.Status__c + ' loan.');
        }
        Decimal bal = loan.Outstanding_Balance__c != null ? loan.Outstanding_Balance__c : 0;
        if (amount > bal) {
            throw new AuraHandledException('Repayment amount exceeds Remaining Balance (₹' + bal.setScale(2) + ').');
        }

        insert new Loan_Repayment__c(
            Employee_Loan__c = loanId,
            Amount_Deducted__c = amount.setScale(2),
            Deduction_Date__c = repaymentDate != null ? repaymentDate : Date.today()
        );
        return true;
    }

    private static Contact resolveCurrentEmployeeContact() {
        Id uid = UserInfo.getUserId();
        User u = [SELECT Id, ContactId, Email, Employee_IDs__c FROM User WHERE Id = :uid LIMIT 1];
        if (u.ContactId != null) {
            List<Contact> cons = [SELECT Id, Name, Employee_Id__c FROM Contact WHERE Id = :u.ContactId LIMIT 1];
            if (!cons.isEmpty()) return cons[0];
        }
        List<Contact> byInternalUser = [
            SELECT Id, Name, Employee_Id__c
            FROM Contact
            WHERE Internal_User__c = :uid
            LIMIT 1
        ];
        if (!byInternalUser.isEmpty()) return byInternalUser[0];

        if (String.isNotBlank(u.Employee_IDs__c)) {
            List<Contact> byCode = [
                SELECT Id, Name, Employee_Id__c
                FROM Contact
                WHERE Employee_Id__c = :u.Employee_IDs__c
                LIMIT 1
            ];
            if (!byCode.isEmpty()) return byCode[0];
        }
        if (String.isNotBlank(u.Email)) {
            List<Contact> byEmail = [
                SELECT Id, Name, Employee_Id__c
                FROM Contact
                WHERE Email = :u.Email
                LIMIT 1
            ];
            if (!byEmail.isEmpty()) return byEmail[0];
        }
        return null;
    }

    private static List<LoanRow> buildLoanRows(List<Employee_Loan__c> records, Map<Id, Decimal> annualGrossByEmp) {
        List<LoanRow> rows = new List<LoanRow>();
        for (Employee_Loan__c l : records) {
            LoanRow r = new LoanRow();
            r.id = l.Id;
            r.name = l.Name;
            r.employeeId = l.Employee__c;
            r.employeeName = l.Employee__r != null ? l.Employee__r.Name : '';
            r.empCode = l.Employee__r != null ? l.Employee__r.Employee_Id__c : '';
            r.department = l.Employee__r != null ? l.Employee__r.User_Department__c : '';
            r.designation = l.Employee__r != null ? l.Employee__r.User_Designation__c : '';
            r.status = l.Status__c;
            r.loanAmount = l.Loan_Amount__c != null ? l.Loan_Amount__c.setScale(2) : 0;
            r.totalInstallments = l.Total_Installments__c != null ? l.Total_Installments__c.intValue() : 0;
            r.installmentAmount = l.Installment_Amount__c != null ? l.Installment_Amount__c.setScale(2) : 0;
            r.totalRepaid = l.Total_Repaid_Amount__c != null ? l.Total_Repaid_Amount__c.setScale(2) : 0;
            r.outstandingBalance = l.Outstanding_Balance__c != null ? l.Outstanding_Balance__c.setScale(2) : 0;
            r.oneTimeOverride = l.One_Time_Override_Amount__c != null ? l.One_Time_Override_Amount__c.setScale(2) : null;
            r.appliedDate = l.Loan_Applied_Date__c;
            r.disbursementDate = l.Disbursement_Date__c;
            r.deductionStartDate = l.Deduction_Start_Date__c;

            Decimal annGross = annualGrossByEmp != null && annualGrossByEmp.containsKey(l.Employee__c)
                ? annualGrossByEmp.get(l.Employee__c) : 0;
            r.monthlyGross = (annGross / 12).setScale(2);
            r.maxAllowedLoan = (annGross / 6).setScale(2);

            r.progressPercent = (r.loanAmount > 0)
                ? Math.min(100, ((r.totalRepaid / r.loanAmount) * 100).setScale(1))
                : 0;

            if (r.status == 'Active' && r.outstandingBalance > 0 && r.installmentAmount > 0) {
                r.estimatedRemainingMonths = (Integer)Math.ceil(r.outstandingBalance / r.installmentAmount);
            } else {
                r.estimatedRemainingMonths = 0;
            }

            List<RepaymentRow> repList = new List<RepaymentRow>();
            if (l.Loan_Repayments__r != null) {
                for (Loan_Repayment__c rep : l.Loan_Repayments__r) {
                    RepaymentRow rr = new RepaymentRow();
                    rr.id = rep.Id;
                    rr.name = rep.Name;
                    rr.amountDeducted = rep.Amount_Deducted__c != null ? rep.Amount_Deducted__c.setScale(2) : 0;
                    rr.deductionDate = rep.Deduction_Date__c;
                    rr.sourceType = rep.Monthly_Payslip__c != null ? 'Salary Deduction' : 'Direct Repayment';
                    rr.payslipName = rep.Monthly_Payslip__r != null ? rep.Monthly_Payslip__r.Name : '-';
                    rr.periodName = (rep.Monthly_Payslip__r != null && rep.Monthly_Payslip__r.Payroll_Period__r != null)
                        ? rep.Monthly_Payslip__r.Payroll_Period__r.Name
                        : 'Direct Settlement';
                    repList.add(rr);
                }
            }
            r.repayments = repList;
            rows.add(r);
        }
        return rows;
    }
}
