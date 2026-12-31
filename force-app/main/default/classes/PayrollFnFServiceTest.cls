@isTest
public class PayrollFnFServiceTest {

    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];
        Profile adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        Long ts = DateTime.now().getTime();
        User adminUser = new User(
            Alias = 'fnfadm',
            Email = 'fnfadmin' + ts + '@qbay.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'FnFAdmin',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = adminProfile.Id,
            UserRoleId = r.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'fnfadmin' + ts + '@qbay.com'
        );
        insert adminUser;

        Account acc;
        Contact exitCon;
        Contact juniorCon;
        System.runAs(adminUser) {
            acc = new Account(Name = 'Qbay FnF Emp', OwnerId = adminUser.Id);
            insert acc;

            exitCon = new Contact(
                FirstName = 'Exit', LastName = 'Senior', AccountId = acc.Id,
                Email = 'exitsenior' + ts + '@qbay.com',
                Employee_Id__c = 'FNF-01', User_Department__c = 'Salesforce',
                Date_of_joining__c = Date.newInstance(2020, 1, 1),
                Exit_Date__c = Date.newInstance(2026, 12, 31),
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            juniorCon = new Contact(
                FirstName = 'Exit', LastName = 'Junior', AccountId = acc.Id,
                Email = 'exitjunior' + ts + '@qbay.com',
                Employee_Id__c = 'FNF-02', User_Department__c = 'Salesforce',
                Date_of_joining__c = Date.newInstance(2026, 6, 1),
                Exit_Date__c = Date.newInstance(2026, 12, 31),
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            insert new List<Contact>{ exitCon, juniorCon };

            insert new List<Salary_Details__c>{
                new Salary_Details__c(
                    Contact__c = exitCon.Id, Gross_Salary__c = 720000,
                    Basic_Percentage__c = 50, HRA_percentage__c = 20, Is_Active__c = true
                ),
                new Salary_Details__c(
                    Contact__c = juniorCon.Id, Gross_Salary__c = 360000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true
                )
            };

            insert new Employee_Loan__c(
                Employee__c = exitCon.Id,
                Loan_Amount__c = 20000,
                Total_Installments__c = 4,
                Deduction_Start_Date__c = Date.newInstance(2026, 11, 1),
                Status__c = 'Active'
            );

            Payroll_Period__c decPeriod = new Payroll_Period__c(
                Name = 'December 2026 FnF Test', Month__c = 'December', Year__c = 2026, Status__c = 'Under Review'
            );
            insert decPeriod;

            insert new Monthly_Payslip__c(
                Employee__c = exitCon.Id,
                Payroll_Period__c = decPeriod.Id,
                Basic_Pay__c = 30000,
                Actual_Gross_Salary__c = 60000,
                Net_Payable__c = 50000,
                Is_Salary_Held__c = true,
                Hold_Reason__c = 'Final Exit Clearance Pending',
                Release_Status__c = 'Held'
            );
        }

        Profile commProfile = [
            SELECT Id FROM Profile
            WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%'
            ORDER BY CreatedDate DESC LIMIT 1
        ];
        User uExit = new User(
            Alias = 'fnfe1', Email = exitCon.Email, EmailEncodingKey = 'UTF-8',
            FirstName = 'Exit', LastName = 'Senior',
            LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = commProfile.Id, TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'fnfe1' + ts + '@qbay.com',
            ContactId = exitCon.Id, Employee_IDs__c = 'FNF-01'
        );
        insert uExit;

        System.runAs(adminUser) {
            exitCon.Internal_User__c = uExit.Id;
            update exitCon;

            Leave_Type__c elType = new Leave_Type__c(Leave_Type_Name__c = 'Earned Leave', Leave_Code__c = 'EL');
            insert elType;
            insert new Employee_Leave_Balance__c(
                Employee__c = uExit.Id,
                Leave_Type__c = elType.Id,
                Year__c = '2026',
                Total_Allocated__c = 60,
                Used__c = 0,
                Is_Active__c = true
            );
        }
    }

    @isTest
    static void testFnFPoliciesHeldSalaryLoanAndPDF() {
        Contact exitCon = [SELECT Id FROM Contact WHERE Employee_Id__c = 'FNF-01' LIMIT 1];
        Contact juniorCon = [SELECT Id FROM Contact WHERE Employee_Id__c = 'FNF-02' LIMIT 1];

        Test.startTest();
        // 1. Junior employee (< 1 yr service) is ineligible for EL encashment or Gratuity
        PayrollFnFService.FnFPreviewPayload jrPrev = PayrollFnFService.calculateFnFPreview(
            juniorCon.Id, Date.newInstance(2026, 12, 1), Date.newInstance(2026, 12, 31), 'Gross / 30'
        );
        System.assertEquals(false, jrPrev.elEligible);
        System.assertEquals(false, jrPrev.gratuityEligible);
        System.assertEquals(0, jrPrev.elEncashDays);
        System.assertEquals(90, jrPrev.noticeRequiredDays);
        System.assertEquals(31, jrPrev.noticeServedDays);
        System.assertEquals(59, jrPrev.noticeShortfallDays);

        // 2. Senior employee (6 yrs service, 60 EL days -> capped at 45, 50k held payslip, 20k active loan)
        PayrollFnFService.FnFPreviewPayload srPrev = PayrollFnFService.calculateFnFPreview(
            exitCon.Id, Date.newInstance(2026, 12, 2), Date.newInstance(2026, 12, 31), 'Gross / 30'
        );
        System.assertEquals(true, srPrev.elEligible);
        System.assertEquals(true, srPrev.gratuityEligible);
        System.assertEquals(45, srPrev.elEncashDays, 'EL encashment must be strictly capped at 45 days');
        System.assertEquals(50000, srPrev.heldSalaryAmount, 'Must pull Month 3 Held Salary');
        System.assertEquals(20000, srPrev.loanRecoveryAmount, 'Must pull Active Loan balance');
        System.assertEquals(60, srPrev.noticeShortfallDays);

        // Verify Basic / 30 switch halves daily rate when Basic = 50%
        PayrollFnFService.FnFPreviewPayload srBasicPrev = PayrollFnFService.calculateFnFPreview(
            exitCon.Id, Date.newInstance(2026, 12, 2), Date.newInstance(2026, 12, 31), 'Basic / 30'
        );
        System.assertEquals(1000, srBasicPrev.dailyRate);

        // 3. Save Draft -> Approve -> Mark Paid -> Generate PDF
        srPrev.noticeWaivedDays = 30;
        srPrev.noticeShortfallDays = 30;
        srPrev.noticeRecoveryAmount = 30 * srPrev.dailyRate;
        Id fnfId = PayrollFnFService.saveFnFSettlement(JSON.serialize(srPrev));
        System.assertNotEquals(null, fnfId);

        PayrollFnFService.approveFnFSettlement(fnfId);
        PayrollFnFService.markFnFAsPaid(fnfId);

        String pdfBase64 = PayrollFnFService.getFnFPDFBase64(fnfId);
        System.assert(String.isNotBlank(pdfBase64));

        // Verify PDF controller renders cleanly
        Test.setCurrentPage(Page.FnFSettlementVF);
        ApexPages.currentPage().getParameters().put('id', fnfId);
        FnFSettlementPDFController pdfCtrl = new FnFSettlementPDFController();
        System.assertEquals(fnfId, pdfCtrl.settlement.Id);

        // Verify Held Payslip was settled and Loan auto-completed
        Monthly_Payslip__c settledPs = [SELECT Is_Salary_Held__c, Release_Status__c, Settlement_Status__c FROM Monthly_Payslip__c WHERE Employee__c = :exitCon.Id LIMIT 1];
        System.assertEquals(false, settledPs.Is_Salary_Held__c);
        System.assertEquals('Released', settledPs.Release_Status__c);
        System.assertEquals('Settled', settledPs.Settlement_Status__c);

        Employee_Loan__c closedLoan = [SELECT Status__c, Outstanding_Balance__c FROM Employee_Loan__c WHERE Employee__c = :exitCon.Id LIMIT 1];
        System.assertEquals('Completed', closedLoan.Status__c, 'Active loan recovered via F&F must auto-complete');
        System.assertEquals(0, closedLoan.Outstanding_Balance__c);

        PayrollFnFService.FnFWorkspacePayload ws = PayrollFnFService.getFnFWorkspace();
        System.assertEquals(1, ws.paidCount);
        Test.stopTest();
    }
}
