@isTest
public class LoanManagementControllerTest {

    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];
        Profile adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        Long ts = DateTime.now().getTime();
        User adminUser = new User(
            Alias = 'lnadm',
            Email = 'lnadmin' + ts + '@qbay.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'LoanAdmin',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = adminProfile.Id,
            UserRoleId = r.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'lnadmin' + ts + '@qbay.com'
        );
        insert adminUser;

        Account acc;
        Contact emp1;
        Contact emp2;
        System.runAs(adminUser) {
            acc = new Account(Name = 'Qbay Loan Emp', OwnerId = adminUser.Id);
            insert acc;

            emp1 = new Contact(
                FirstName = 'Loan', LastName = 'TesterOne', AccountId = acc.Id,
                Email = 'loan1' + ts + '@qbay.com',
                Employee_Id__c = 'LN-01', User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            emp2 = new Contact(
                FirstName = 'Loan', LastName = 'TesterTwo', AccountId = acc.Id,
                Email = 'loan2' + ts + '@qbay.com',
                Employee_Id__c = 'LN-02', User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            insert new List<Contact>{ emp1, emp2 };

            insert new List<Salary_Details__c>{
                new Salary_Details__c(
                    Contact__c = emp1.Id, Gross_Salary__c = 600000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true
                ),
                new Salary_Details__c(
                    Contact__c = emp2.Id, Gross_Salary__c = 360000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true
                )
            };
        }

        Profile commProfile = [
            SELECT Id FROM Profile
            WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%'
            ORDER BY CreatedDate DESC LIMIT 1
        ];
        User portalUser1 = new User(
            Alias = 'lnp1', Email = emp1.Email, EmailEncodingKey = 'UTF-8',
            FirstName = 'Loan', LastName = 'TesterOne',
            LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = commProfile.Id, TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'lnp1' + ts + '@qbay.com',
            ContactId = emp1.Id, Employee_IDs__c = 'LN-01'
        );
        insert portalUser1;
    }

    @isTest
    static void testLoanValidationsLifecycleAndPortal() {
        Contact emp1 = [SELECT Id FROM Contact WHERE Employee_Id__c = 'LN-01' LIMIT 1];
        Contact emp2 = [SELECT Id FROM Contact WHERE Employee_Id__c = 'LN-02' LIMIT 1];
        User portalUser1 = [SELECT Id FROM User WHERE Employee_IDs__c = 'LN-01' LIMIT 1];

        Test.startTest();
        // 1. Validate 2x Monthly Gross limit (600,000 / 6 = 100,000 max for emp1)
        Boolean limitBlocked = false;
        try {
            LoanManagementController.createEmployeeLoan(emp1.Id, 120000, 6, Date.today(), Date.today());
        } catch (AuraHandledException ex) {
            limitBlocked = true;
        }
        System.assertEquals(true, limitBlocked, 'Loan exceeding 2x monthly gross must be blocked');

        // 2. Issue valid Active loan for emp1 (60,000 over 6 months = 10,000 EMI)
        Id loan1Id = LoanManagementController.createEmployeeLoan(emp1.Id, 60000, 6, Date.today(), Date.today());
        System.assertNotEquals(null, loan1Id);

        // 3. Enforce One Active Loan per Employee (both controller and trigger)
        Boolean dupBlocked = false;
        try {
            LoanManagementController.createEmployeeLoan(emp1.Id, 10000, 2, Date.today(), Date.today());
        } catch (AuraHandledException ex) {
            dupBlocked = true;
        }
        System.assertEquals(true, dupBlocked, 'Second active loan for same employee must be blocked');

        Database.SaveResult trigDup = Database.insert(new Employee_Loan__c(
            Employee__c = emp1.Id, Loan_Amount__c = 10000, Total_Installments__c = 2, Status__c = 'Active'
        ), false);
        System.assertEquals(false, trigDup.isSuccess(), 'Trigger must block duplicate active loan');

        // 4. Test One-Time Override and Direct Repayment leading to auto-Completion
        LoanManagementController.setOneTimeOverride(loan1Id, 15000);
        LoanManagementController.recordDirectRepayment(loan1Id, 20000, Date.today());
        LoanManagementController.recordDirectRepayment(loan1Id, 40000, Date.today());

        Employee_Loan__c updatedLoan1 = [
            SELECT Status__c, Total_Repaid_Amount__c, Outstanding_Balance__c
            FROM Employee_Loan__c WHERE Id = :loan1Id
        ];
        System.assertEquals(60000, updatedLoan1.Total_Repaid_Amount__c);
        System.assertEquals(0, updatedLoan1.Outstanding_Balance__c);
        System.assertEquals('Completed', updatedLoan1.Status__c, 'Trigger should auto-complete fully repaid loan');

        // 5. After Completed, employee can obtain a new Active loan
        Id loan2Id = LoanManagementController.createEmployeeLoan(emp1.Id, 24000, 4, Date.today(), Date.today());
        LoanManagementController.updateLoanStatus(loan2Id, 'On Hold');
        LoanManagementController.updateLoanStatus(loan2Id, 'Active');

        // Also issue a loan for emp2
        LoanManagementController.createEmployeeLoan(emp2.Id, 30000, 5, Date.today(), Date.today());

        // 6. Verify Admin Workspace
        LoanManagementController.AdminLoanWorkspace adminWs = LoanManagementController.getAdminLoanWorkspace();
        System.assertEquals(2, adminWs.activeCount);
        System.assertEquals(1, adminWs.completedCount);
        System.assert(adminWs.loans.size() >= 3);

        // 7. Verify Employee Self-Service Portal view scoped to portalUser1
        System.runAs(portalUser1) {
            LoanManagementController.EmployeeLoanDashboard myDash = LoanManagementController.getMyLoanDashboard();
            System.assertEquals(true, myDash.employeeFound);
            System.assertEquals(true, myDash.hasActiveLoan);
            System.assertEquals(24000, myDash.activeLoanAmount);
            System.assertEquals(2, myDash.loans.size(), 'Employee must see only their own 2 loans');
        }
        Test.stopTest();
    }

    @isTest
    static void testLoanRepaymentPostedOnlyWhenPaid() {
        Contact emp1 = [SELECT Id FROM Contact WHERE Employee_Id__c = 'LN-01' LIMIT 1];
        Id loanId = LoanManagementController.createEmployeeLoan(emp1.Id, 30000, 3, Date.newInstance(2026, 9, 1), Date.newInstance(2026, 9, 1));

        Payroll_Period__c sepPeriod = new Payroll_Period__c(
            Name = 'September 2026 Loan Test', Month__c = 'September', Year__c = 2026, Status__c = 'Draft'
        );
        insert sepPeriod;

        Test.startTest();
        // 1. Draft / Under Review Payroll Run deducts on payslip, but must NOT post Loan_Repayment__c yet
        PayrollProcessingService.PayrollResult runRes = PayrollProcessingService.runPayroll(sepPeriod.Id);
        System.assertEquals(true, runRes.success);

        List<Loan_Repayment__c> repsAfterRun = [SELECT Id FROM Loan_Repayment__c WHERE Employee_Loan__c = :loanId];
        System.assertEquals(0, repsAfterRun.size(), 'Draft Run Payroll must not post Loan Repayment ledger rows');

        Employee_Loan__c loanBeforePaid = [SELECT Outstanding_Balance__c FROM Employee_Loan__c WHERE Id = :loanId];
        System.assertEquals(30000, loanBeforePaid.Outstanding_Balance__c);

        // 2. Marking Payroll Period as Paid must post the Loan Repayment once
        PayrollProcessingService.ActionResult paidRes = PayrollProcessingService.markPayrollPeriodAsPaid(sepPeriod.Id);
        System.assertEquals(true, paidRes.success, paidRes.message);

        List<Loan_Repayment__c> repsAfterPaid = [SELECT Amount_Deducted__c FROM Loan_Repayment__c WHERE Employee_Loan__c = :loanId];
        System.assertEquals(1, repsAfterPaid.size(), 'Marking period Paid must post 1 Loan Repayment record');
        System.assertEquals(10000, repsAfterPaid[0].Amount_Deducted__c);

        Employee_Loan__c loanAfterPaid = [SELECT Total_Repaid_Amount__c, Outstanding_Balance__c FROM Employee_Loan__c WHERE Id = :loanId];
        System.assertEquals(10000, loanAfterPaid.Total_Repaid_Amount__c);
        System.assertEquals(20000, loanAfterPaid.Outstanding_Balance__c);

        // 3. Re-calling markPayrollPeriodAsPaid must not create duplicate repayment
        PayrollProcessingService.markPayrollPeriodAsPaid(sepPeriod.Id);
        System.assertEquals(1, [SELECT COUNT() FROM Loan_Repayment__c WHERE Employee_Loan__c = :loanId]);
        Test.stopTest();
    }
}
