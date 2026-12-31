@isTest
public class PayrollProcessingServiceTest {
    
    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];

        Profile adminProfile = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User adminUser = new User(
            Alias = 'adm', 
            Email='adminuser' + DateTime.now().getTime() + '@qbay.com', 
            EmailEncodingKey='UTF-8', 
            LastName='Admin', 
            LanguageLocaleKey='en_US', 
            LocaleSidKey='en_US', 
            ProfileId = adminProfile.Id, 
            UserRoleId = r.Id,
            TimeZoneSidKey='America/Los_Angeles', 
            UserName='adminuser' + DateTime.now().getTime() + '@qbay.com'
        );
        insert adminUser;

        System.runAs(adminUser) {
            Account acc = new Account(Name = 'Qbay Employees', OwnerId = adminUser.Id);
            insert acc;

            Contact con = new Contact(
                FirstName = 'Test', 
                LastName = 'Employee', 
                AccountId = acc.Id, 
                Email = 'test' + DateTime.now().getTime() + '@qbay.com',
                Birthdate = Date.newInstance(1998, 5, 10),
                Employee_Id__c = 'Q-001',
                User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime'
            );
            insert con;

            Profile communityProfile = [SELECT Id FROM Profile WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%' ORDER BY CreatedDate DESC LIMIT 1];
            User commUser = new User(
                Alias = 'commu', 
                Email=con.Email, 
                EmailEncodingKey='UTF-8', 
                FirstName='Test',
                LastName=con.LastName, 
                LanguageLocaleKey='en_US', 
                LocaleSidKey='en_US', 
                ProfileId = communityProfile.Id, 
                TimeZoneSidKey='Asia/Kolkata', 
                UserName='commuser' + DateTime.now().getTime() + '@qbay.com',
                ContactId = con.Id
            );
            insert commUser;

            Salary_Details__c sd = new Salary_Details__c(
                Contact__c = con.Id,
                Gross_Salary__c = 600000,
                Basic_Percentage__c = 40,
                HRA_percentage__c = 20,
                Is_Active__c = true
            );
            insert sd;

            Bank_Details__c bd = new Bank_Details__c(
                Contact__c = con.Id,
                Account_Number__c = '1234567890',
                IFSC_Code__c = 'HDFC0001234',
                Status__c = 'Active'
            );
            insert bd;

            List<Employee_Attendance__c> atts = new List<Employee_Attendance__c>();
            for(Integer i=1; i<=20; i++) {
                atts.add(new Employee_Attendance__c(
                    Employee_Name__c = commUser.Id,
                    Date__c = Date.newInstance(2026, 4, i),
                    Status__c = 'Present'
                ));
            }
            insert atts;

            Payroll_Period__c pp = new Payroll_Period__c(
                Name = 'April 2026',
                Month__c = 'April',
                Year__c = 2026,
                Status__c = 'Draft'
            );
            insert pp;
        }
    }

    @isTest
    static void testRunPayroll() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        
        Test.startTest();
        PayrollProcessingService.PayrollResult result = PayrollProcessingService.runPayroll(pp.Id);
        Test.stopTest();

        System.assert(result.success, 'Payroll run should be successful: ' + result.message);
        System.assert(result.processedCount > 0, 'Should process at least one payslip');
        
        List<Monthly_Payslip__c> payslips = [SELECT Net_Payable__c, LOP_Days__c, Worked_Days__c, Total_Days_in_Month__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :pp.Id];
        System.assert(!payslips.isEmpty(), 'Payslip should be created');
        System.assertNotEquals(null, payslips[0].LOP_Days__c, 'LOP_Days__c must always be populated');
        System.assertEquals(0, payslips[0].LOP_Days__c, 'LOP_Days__c should be 0 when no LOP exists');
        System.assertEquals(payslips[0].Total_Days_in_Month__c, payslips[0].Worked_Days__c, 'Worked days should equal total days with 0 LOP');
    }

    @isTest
    static void testHolidayPayAutoInclusion() {
        User commUser = [SELECT Id, ContactId FROM User WHERE ContactId != null AND Email LIKE '%qbay.com' LIMIT 1];
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        // Create an approved holiday comp-off request
        CompOff_Request__c co = new CompOff_Request__c(
            Employee__c = commUser.Id,
            Worked_Date__c = Date.newInstance(2026, 4, 14),
            Status__c = 'Approved',
            Holiday_Pay_Flag__c = true,
            Comp_Type__c = 'Full Day',
            Day_Type__c = 'Holiday',
            Holiday_Name__c = 'Tamil New Year'
        );
        insert co;

        Test.startTest();
        PayrollProcessingService.PayrollResult result = PayrollProcessingService.runPayroll(pp.Id);
        Test.stopTest();

        System.assert(result.success, 'Payroll run should be successful: ' + result.message);

        Monthly_Payslip__c ps = [SELECT Holiday_Pay__c, Comp_Off_Days_Paid__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :pp.Id AND Employee__c = :commUser.ContactId LIMIT 1];
        System.assert(ps.Holiday_Pay__c > 0, 'Holiday pay should be calculated');
        System.assertEquals(1.0, ps.Comp_Off_Days_Paid__c, 'Should record 1 comp off day paid');

        CompOff_Request__c updatedCo = [SELECT Is_Encashed_Paid__c, Payroll_Period__c FROM CompOff_Request__c WHERE Id = :co.Id];
        System.assertEquals(true, updatedCo.Is_Encashed_Paid__c, 'Comp-off should be marked as encashed');
        System.assertEquals(pp.Id, updatedCo.Payroll_Period__c, 'Comp-off should be linked to payroll period');
    }

    @isTest
    static void testSalaryRevisionAndArrears() {
        User commUser = [SELECT Id, ContactId FROM User WHERE ContactId != null AND Email LIKE '%qbay.com' LIMIT 1];
        Payroll_Period__c aprPeriod = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        // Run April payroll first
        PayrollProcessingService.runPayroll(aprPeriod.Id);

        Salary_Details__c sd = [SELECT Id, Gross_Salary__c FROM Salary_Details__c WHERE Contact__c = :commUser.ContactId LIMIT 1];

        // Create May Payroll Period
        Payroll_Period__c mayPeriod = new Payroll_Period__c(
            Name = 'May 2026',
            Month__c = 'May',
            Year__c = 2026,
            Status__c = 'Draft'
        );
        insert mayPeriod;

        // Perform retrospective salary increment effective from April 1, 2026
        sd.Gross_Salary__c = 720000; // Increased from 600,000 to 720,000 (10k/month increment)
        sd.Effective_From_Date__c = Date.newInstance(2026, 4, 1);
        update sd;

        Test.startTest();
        Integer queriesBefore = Limits.getQueries();
        PayrollProcessingService.PayrollResult result = PayrollProcessingService.runPayroll(mayPeriod.Id);
        Integer queriesUsedMay = Limits.getQueries() - queriesBefore;
        System.assert(queriesUsedMay < 40, 'Batch-cached runPayroll should stay well under SOQL limit; used: ' + queriesUsedMay);

        // Verify consecutive next month (June 2026) does NOT double-count April arrears
        Payroll_Period__c junePeriod = new Payroll_Period__c(
            Name = 'June 2026',
            Month__c = 'June',
            Year__c = 2026,
            Status__c = 'Draft'
        );
        insert junePeriod;
        PayrollProcessingService.PayrollResult juneRes = PayrollProcessingService.runPayroll(junePeriod.Id);
        Test.stopTest();

        System.assert(result.success, 'May payroll run should succeed: ' + result.message);
        System.assert(juneRes.success, 'June payroll run should succeed: ' + juneRes.message);

        Monthly_Payslip__c mayPs = [SELECT Arrears_Amount__c, Arrears_Remarks__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :mayPeriod.Id AND Employee__c = :commUser.ContactId LIMIT 1];
        System.assert(mayPs.Arrears_Amount__c > 0, 'Arrears should be calculated for April revision');
        System.assertNotEquals(null, mayPs.Arrears_Remarks__c, 'Arrears remarks should be populated');

        Monthly_Payslip__c junePs = [SELECT Arrears_Amount__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :junePeriod.Id AND Employee__c = :commUser.ContactId LIMIT 1];
        System.assertEquals(0, junePs.Arrears_Amount__c, 'June must NOT double-count arrears already settled in May');
    }

    @isTest
    static void testInternExclusionStandardUserAndLopDays() {
        User commUser = [SELECT Id, ContactId FROM User WHERE ContactId != null AND Alias = 'commu' LIMIT 1];
        User adminUser = [SELECT Id FROM User WHERE Alias = 'adm' LIMIT 1];
        Contact existingCon = [SELECT Id, AccountId FROM Contact WHERE Id = :commUser.ContactId LIMIT 1];
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        // 1. Add 2 Approved LOP Leave days for main employee in April 2026
        Leave_Type__c lopType = new Leave_Type__c(Leave_Type_Name__c = 'Loss of Pay', Leave_Code__c = 'LOP');
        insert lopType;
        insert new Leave_Request__c(
            Employee__c = commUser.Id,
            Leave_Type__c = lopType.Id,
            Start_Date__c = Date.newInstance(2026, 4, 15),
            End_Date__c = Date.newInstance(2026, 4, 16),
            Total_Days__c = 2,
            Status__c = 'Approved'
        );

        // 2. Add an Intern-Stipend employee with active Salary_Details__c -> must be skipped
        Contact internCon = new Contact(
            FirstName = 'Test',
            LastName = 'Intern',
            AccountId = existingCon.AccountId,
            Email = 'intern' + DateTime.now().getTime() + '@qbay.com',
            Employee_Id__c = 'Q-INT1',
            Employee_Category__c = 'Intern-Stipend',
            Professional_Tax_State__c = 'Tamil Nadu',
            Tax_Regime__c = 'New Regime'
        );
        // 3. Add an internal Standard User employee linked via Contact.Internal_User__c -> must be included
        Contact stdEmpCon = new Contact(
            FirstName = 'Standard',
            LastName = 'Employee',
            AccountId = existingCon.AccountId,
            Email = 'stdemp' + DateTime.now().getTime() + '@qbay.com',
            Employee_Id__c = 'Q-STD1',
            Employee_Category__c = 'On-Role(Team Member)',
            Internal_User__c = adminUser.Id,
            Professional_Tax_State__c = 'Tamil Nadu',
            Tax_Regime__c = 'New Regime'
        );
        insert new List<Contact>{ internCon, stdEmpCon };

        Profile commProfile = [SELECT Id FROM Profile WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%' ORDER BY CreatedDate DESC LIMIT 1];
        User internUser = new User(
            Alias = 'intru',
            Email = internCon.Email,
            EmailEncodingKey = 'UTF-8',
            FirstName = 'Test',
            LastName = 'Intern',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = commProfile.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'intru' + DateTime.now().getTime() + '@qbay.com',
            ContactId = internCon.Id
        );
        insert internUser;

        insert new List<Salary_Details__c>{
            new Salary_Details__c(Contact__c = internCon.Id, Gross_Salary__c = 600000, Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true),
            new Salary_Details__c(Contact__c = stdEmpCon.Id, Gross_Salary__c = 600000, Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true)
        };

        Test.startTest();
        PayrollProcessingService.PayrollResult result = PayrollProcessingService.runPayroll(pp.Id);
        Test.stopTest();

        System.assert(result.success, 'Payroll run should succeed: ' + result.message);

        Map<Id, Monthly_Payslip__c> byEmp = new Map<Id, Monthly_Payslip__c>();
        for (Monthly_Payslip__c ps : [
            SELECT Employee__c, LOP_Days__c, Worked_Days__c, Total_Days_in_Month__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp.Id
        ]) {
            byEmp.put(ps.Employee__c, ps);
        }

        System.assert(!byEmp.containsKey(internCon.Id), 'Intern-Stipend employee must be excluded from regular CTC payroll run');
        System.assert(byEmp.containsKey(stdEmpCon.Id), 'Internal Standard User linked via Contact.Internal_User__c must be included');
        System.assertEquals(0, byEmp.get(stdEmpCon.Id).LOP_Days__c, 'Standard User LOP_Days__c should be populated as 0');
        System.assertEquals(2, byEmp.get(commUser.ContactId).LOP_Days__c, 'Employee LOP_Days__c must be explicitly saved as 2');
        System.assertEquals(28, byEmp.get(commUser.ContactId).Worked_Days__c, '30 total days - 2 LOP = 28 worked days');
    }

    @isTest
    static void testBankDisbursementFileGeneration() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Test.startTest();
        // 1. Generic NEFT
        PayrollProcessingService.BankDisbursementPayload p1 = PayrollProcessingService.generateBankDisbursementData(pp.Id, 'GENERIC_NEFT');
        System.assertNotEquals(null, p1);
        System.assert(p1.recordCount > 0);
        System.assert(p1.totalAmount > 0);
        System.assert(p1.fileName.contains('GENERIC_NEFT'));

        // 2. HDFC CMS
        PayrollProcessingService.BankDisbursementPayload p2 = PayrollProcessingService.generateBankDisbursementData(pp.Id, 'HDFC_CMS');
        System.assertNotEquals(null, p2);
        System.assert(p2.fileName.contains('HDFC_CMS'));

        // 3. ICICI Eazypay
        PayrollProcessingService.BankDisbursementPayload p3 = PayrollProcessingService.generateBankDisbursementData(pp.Id, 'ICICI_EAZYPAY');
        System.assertNotEquals(null, p3);
        System.assert(p3.fileName.contains('ICICI_EAZYPAY'));
        Test.stopTest();
    }

    @isTest
    static void testDashboardAndReporting() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Test.startTest();
        List<PayrollProcessingService.PayslipWrapper> dashboardData = PayrollProcessingService.getDashboardData(pp.Id);
        System.assert(!dashboardData.isEmpty(), 'Dashboard data should be populated');

        List<Monthly_Payslip__c> payslips = PayrollProcessingService.getPayslips(pp.Id);
        System.assert(!payslips.isEmpty(), 'Payslips list should not be empty');

        List<Payroll_Period__c> periods = PayrollProcessingService.getPeriods();
        System.assert(!periods.isEmpty(), 'Periods should not be empty');

        String pdfBase64 = PayrollProcessingService.getPayslipPDFBase64(payslips[0].Id);
        System.assertNotEquals(null, pdfBase64, 'PDF base64 should be generated');
        Test.stopTest();
    }

    @isTest
    static void testGetMyPayslipsFallback() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Test.startTest();
        List<Monthly_Payslip__c> mySlips = PayrollProcessingService.getMyPayslips();
        System.assertNotEquals(null, mySlips);
        Test.stopTest();
    }

    @isTest
    static void testSalaryHoldAndReleaseWorkflow() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Monthly_Payslip__c ps = [SELECT Id, Is_Salary_Held__c, Release_Status__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :pp.Id LIMIT 1];
        System.assertEquals(false, ps.Is_Salary_Held__c, 'Initial hold status should be false');

        Test.startTest();
        // 1. Put Salary on Hold
        PayrollProcessingService.ActionResult holdRes = PayrollProcessingService.updateSalaryHoldStatus(ps.Id, true, 'Notice Period Settlement & Asset Clearance');
        System.assert(holdRes.success, 'Hold salary should succeed: ' + holdRes.message);

        Monthly_Payslip__c heldPs = [SELECT Id, Is_Salary_Held__c, Hold_Reason__c, Release_Status__c, Hold_Date__c FROM Monthly_Payslip__c WHERE Id = :ps.Id];
        System.assertEquals(true, heldPs.Is_Salary_Held__c, 'Should be marked as held');
        System.assertEquals('Notice Period Settlement & Asset Clearance', heldPs.Hold_Reason__c);
        System.assertEquals('Held', heldPs.Release_Status__c);
        System.assertNotEquals(null, heldPs.Hold_Date__c);

        // 2. Verify Bank File Excludes Held Employee
        PayrollProcessingService.BankDisbursementPayload bankPayload = PayrollProcessingService.generateBankDisbursementData(pp.Id, 'GENERIC_NEFT');
        System.assertNotEquals(null, bankPayload);
        System.assertEquals(0, bankPayload.recordCount, 'Held employees must be excluded from bank disbursement file');

        // 2b. Mark Period as Paid (when bank payment completes)
        PayrollProcessingService.ActionResult paidRes = PayrollProcessingService.markPayrollPeriodAsPaid(pp.Id);
        System.assert(paidRes.success, 'Mark as Paid should succeed: ' + paidRes.message);

        Payroll_Period__c paidPp = [SELECT Status__c FROM Payroll_Period__c WHERE Id = :pp.Id];
        System.assertEquals('Paid', paidPp.Status__c, 'Period should be marked Paid');

        // 3. Release Entire Payroll Period (Held records stay held, others become Released)
        PayrollProcessingService.ActionResult periodRelRes = PayrollProcessingService.releasePayrollPeriod(pp.Id);
        System.assert(periodRelRes.success, 'Period release should succeed');

        Payroll_Period__c updatedPp = [SELECT Status__c FROM Payroll_Period__c WHERE Id = :pp.Id];
        System.assertEquals('Released', updatedPp.Status__c, 'Period should be marked Released');

        // 4. Release Single Employee Salary Later (Unhold)
        PayrollProcessingService.ActionResult unholdRes = PayrollProcessingService.releaseSingleEmployeeSalary(ps.Id, false);
        System.assert(unholdRes.success, 'Unhold salary should succeed: ' + unholdRes.message);

        Monthly_Payslip__c releasedPs = [SELECT Id, Is_Salary_Held__c, Release_Status__c, Released_Date__c, Released_By__c FROM Monthly_Payslip__c WHERE Id = :ps.Id];
        System.assertEquals(false, releasedPs.Is_Salary_Held__c, 'Should no longer be held');
        System.assertEquals('Released', releasedPs.Release_Status__c, 'Status should be Released');
        System.assertNotEquals(null, releasedPs.Released_Date__c);
        Test.stopTest();
    }

    @isTest
    static void testPartialHoldAndSettlementWorkflow() {
        Payroll_Period__c pp1 = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp1.Id);

        Monthly_Payslip__c ps1 = [
            SELECT Id, Employee__c, Net_Payable__c, Total_Deductions__c, Actual_Gross_Salary__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp1.Id
            LIMIT 1
        ];
        Decimal initialNet = ps1.Net_Payable__c;

        Test.startTest();
        // 1. Apply Partial Hold of ₹5,000 for asset/laptop damage
        PayrollProcessingService.ActionResult holdRes = PayrollProcessingService.setPartialSalaryHold(
            ps1.Id, 5000, 'Laptop damaged screen - repair estimate pending'
        );
        System.assert(holdRes.success, 'Partial hold should succeed: ' + holdRes.message);

        Monthly_Payslip__c heldPs = [
            SELECT Id, Hold_Salary__c, Is_Partial_Hold__c, Hold_Reason__c, Settlement_Status__c, Net_Payable__c
            FROM Monthly_Payslip__c
            WHERE Id = :ps1.Id
        ];
        System.assertEquals(5000, heldPs.Hold_Salary__c);
        System.assertEquals(true, heldPs.Is_Partial_Hold__c);
        System.assertEquals('Pending Assessment', heldPs.Settlement_Status__c);
        System.assertEquals(initialNet - 5000, heldPs.Net_Payable__c, 'Net pay should decrease exactly by ₹5,000');

        // 2. Validate hold cannot exceed net payable
        PayrollProcessingService.ActionResult excessiveHoldRes = PayrollProcessingService.setPartialSalaryHold(
            ps1.Id, 9999999, 'Excessive amount'
        );
        System.assertEquals(false, excessiveHoldRes.success, 'Excessive hold must be rejected');

        // 3. Create Period 2 (May 2026) for next-month settlement
        Payroll_Period__c pp2 = new Payroll_Period__c(
            Name = 'May 2026',
            Month__c = 'May',
            Year__c = 2026,
            Status__c = 'Draft'
        );
        insert pp2;

        // 4. Validate settlement sum mismatch error (3000 + 1000 != 5000)
        PayrollProcessingService.ActionResult mismatchRes = PayrollProcessingService.settlePartialSalaryHold(
            ps1.Id, 3000, 1000, 'Mismatch test', pp2.Id
        );
        System.assertEquals(false, mismatchRes.success, 'Mismatched settlement sum must be rejected');

        // 4b. Validate same-period release is rejected (cannot credit back into August/same hold month)
        PayrollProcessingService.ActionResult samePeriodRes = PayrollProcessingService.settlePartialSalaryHold(
            ps1.Id, 3000, 2000, 'Same period test', pp1.Id
        );
        System.assertEquals(false, samePeriodRes.success, 'Crediting held release into same source period must be rejected');

        // 5. Settle: ₹3,000 released to employee, ₹2,000 permanently retained for repair
        PayrollProcessingService.ActionResult settleRes = PayrollProcessingService.settlePartialSalaryHold(
            ps1.Id, 3000, 2000, 'Repair invoice ₹2,000 settled. Remaining ₹3,000 released to employee.', pp2.Id
        );
        System.assert(settleRes.success, 'Settlement should succeed: ' + settleRes.message);

        // 5b. Validate already-settled hold cannot be settled a second time
        PayrollProcessingService.ActionResult doubleSettleRes = PayrollProcessingService.settlePartialSalaryHold(
            ps1.Id, 3000, 2000, 'Duplicate settle test', pp2.Id
        );
        System.assertEquals(false, doubleSettleRes.success, 'Already settled hold must not allow double settlement');

        Monthly_Payslip__c settledPs = [
            SELECT Id, Released_Amount__c, Retained_Amount__c, Settlement_Status__c, Settlement_Remarks__c, Settlement_Period__c
            FROM Monthly_Payslip__c
            WHERE Id = :ps1.Id
        ];
        System.assertEquals(3000, settledPs.Released_Amount__c);
        System.assertEquals(2000, settledPs.Retained_Amount__c);
        System.assertEquals('Settled', settledPs.Settlement_Status__c);
        System.assertEquals(pp2.Id, settledPs.Settlement_Period__c);

        // 6. Run Payroll for Period 2 (May 2026) - Verifies auto roll-forward of Held_Salary_Release__c
        PayrollProcessingService.PayrollResult runP2Res = PayrollProcessingService.runPayroll(pp2.Id);
        System.assert(runP2Res.success, 'Period 2 payroll run should succeed');

        Monthly_Payslip__c ps2 = [
            SELECT Id, Held_Salary_Release__c, Net_Payable__c, Actual_Gross_Salary__c, Total_Deductions__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp2.Id AND Employee__c = :ps1.Employee__c
            LIMIT 1
        ];
        System.assertEquals(3000, ps2.Held_Salary_Release__c, 'Released hold must roll forward into Period 2 as Held_Salary_Release__c');
        Decimal expectedNet2 = (ps2.Actual_Gross_Salary__c - ps2.Total_Deductions__c) + 3000;
        System.assertEquals(expectedNet2, ps2.Net_Payable__c, 'Net Payable in Period 2 must include +₹3,000 released hold');

        // 7. Verify Dashboard Data wrapper mapping
        List<PayrollProcessingService.PayslipWrapper> wrappers = PayrollProcessingService.getDashboardData(pp1.Id);
        System.assert(!wrappers.isEmpty(), 'Dashboard wrappers should return records');
        PayrollProcessingService.PayslipWrapper w = wrappers[0];
        System.assertEquals(5000, w.holdSalaryAmount);
        System.assertEquals(3000, w.releasedAmount);
        System.assertEquals(2000, w.retainedAmount);
        System.assertEquals('Settled', w.settlementStatus);

        // 8. Verify PDF Controller exposes hold and release flags cleanly
        MonthlyPayslipPDFController pdfCtrl1 = new MonthlyPayslipPDFController(new ApexPages.StandardController(ps1));
        System.assertEquals(true, pdfCtrl1.hasHoldSalary, 'PDF controller should detect partial hold');
        System.assert(pdfCtrl1.adjustmentSummary.contains('Salary Hold'), 'PDF controller should format hold summary');

        MonthlyPayslipPDFController pdfCtrl2 = new MonthlyPayslipPDFController(new ApexPages.StandardController(ps2));
        System.assertEquals(true, pdfCtrl2.hasHeldSalaryRelease, 'PDF controller should detect held release credit');
        System.assert(pdfCtrl2.adjustmentSummary.contains('Held Salary Release Credit'), 'PDF controller should format release credit');

        // 9. Verify Payroll Register Excel Export includes Held Release column
        PayrollProcessingService.BankDisbursementPayload regPayload = PayrollProcessingService.generatePayrollRegisterData(pp2.Id);
        System.assertNotEquals(null, regPayload);
        String regHtml = EncodingUtil.base64Decode(regPayload.fileContentBase64).toString();
        System.assert(regHtml.contains('Held Salary Release (+)'), 'Excel register must include Held Salary Release column');
        System.assert(regHtml.contains('Hold / Settlement Info'), 'Excel register must include Hold / Settlement Info column');

        // 10. Verify settled hold cannot be cleared or edited
        PayrollProcessingService.ActionResult clearSettledRes = PayrollProcessingService.clearPartialSalaryHold(ps1.Id);
        System.assertEquals(false, clearSettledRes.success, 'Settled partial hold must not be cleared');

        Test.stopTest();
    }

    @isTest
    static void testClearPartialSalaryHoldBeforePayment() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Monthly_Payslip__c ps = [SELECT Id, Net_Payable__c FROM Monthly_Payslip__c WHERE Payroll_Period__c = :pp.Id LIMIT 1];
        Decimal originalNet = ps.Net_Payable__c;

        Test.startTest();
        PayrollProcessingService.ActionResult applyRes = PayrollProcessingService.setPartialSalaryHold(ps.Id, 2500, 'Pending verification');
        System.assert(applyRes.success, 'Partial hold apply should succeed');

        PayrollProcessingService.ActionResult clearRes = PayrollProcessingService.clearPartialSalaryHold(ps.Id);
        System.assert(clearRes.success, 'Clearing pending partial hold should succeed: ' + clearRes.message);

        Monthly_Payslip__c restoredPs = [SELECT Hold_Salary__c, Is_Partial_Hold__c, Settlement_Status__c, Net_Payable__c FROM Monthly_Payslip__c WHERE Id = :ps.Id];
        System.assertEquals(0, restoredPs.Hold_Salary__c);
        System.assertEquals(false, restoredPs.Is_Partial_Hold__c);
        System.assertEquals(null, restoredPs.Settlement_Status__c);
        System.assertEquals(originalNet, restoredPs.Net_Payable__c, 'Net payable should be restored after clearing hold');
        Test.stopTest();
    }

    @isTest
    static void testAdhocBonusAndReimbursementWorkflow() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);

        Monthly_Payslip__c psBefore = [
            SELECT Id, Employee__c, Basic_Pay__c, EPF_Employee__c, Actual_Gross_Salary__c, Net_Payable__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp.Id
            LIMIT 1
        ];
        Decimal origBasic = psBefore.Basic_Pay__c;
        Decimal origEpf = psBefore.EPF_Employee__c;
        Decimal origGross = psBefore.Actual_Gross_Salary__c;

        Test.startTest();
        // 1. Add Taxable Bonus / Incentive (₹10,000)
        PayrollProcessingService.ActionResult bonusRes = PayrollProcessingService.saveAdhocAdjustment(
            pp.Id, psBefore.Employee__c, 'Bonus / Incentive', 10000, 'Q2 Performance Bonus'
        );
        System.assert(bonusRes.success, 'Bonus adjustment should succeed: ' + bonusRes.message);

        // 2. Add Non-Taxable Expense Reimbursement (₹2,500)
        PayrollProcessingService.ActionResult reimbRes = PayrollProcessingService.saveAdhocAdjustment(
            pp.Id, psBefore.Employee__c, 'Expense Reimbursement', 2500, 'Client Travel Claim'
        );
        System.assert(reimbRes.success, 'Reimbursement adjustment should succeed: ' + reimbRes.message);

        Monthly_Payslip__c psAfter = [
            SELECT Id, Basic_Pay__c, EPF_Employee__c, Adhoc_Bonus_Amount__c, Reimbursement_Amount__c,
                   Adhoc_Adjustment_Remarks__c, Actual_Gross_Salary__c, Total_Deductions__c, Net_Payable__c
            FROM Monthly_Payslip__c
            WHERE Id = :psBefore.Id
        ];
        System.assertEquals(origBasic, psAfter.Basic_Pay__c, 'Basic pay must remain unchanged');
        System.assertEquals(origEpf, psAfter.EPF_Employee__c, 'EPF must remain unchanged for ad-hoc bonus');
        System.assertEquals(10000, psAfter.Adhoc_Bonus_Amount__c);
        System.assertEquals(2500, psAfter.Reimbursement_Amount__c);
        System.assertEquals(origGross + 10000, psAfter.Actual_Gross_Salary__c, 'Gross should increase by taxable bonus only');
        System.assertEquals((psAfter.Actual_Gross_Salary__c - psAfter.Total_Deductions__c) + 2500, psAfter.Net_Payable__c, 'Net pay should include non-taxable reimbursement');

        // 3. Verify getAdhocAdjustments returns 2 rows
        List<Payroll_Adhoc_Adjustment__c> adjs = PayrollProcessingService.getAdhocAdjustments(pp.Id, psBefore.Employee__c);
        System.assertEquals(2, adjs.size());

        // 4. Verify re-running payroll preserves adjustments
        PayrollProcessingService.runPayroll(pp.Id);
        Monthly_Payslip__c psRerun = [
            SELECT Id, Adhoc_Bonus_Amount__c, Reimbursement_Amount__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp.Id AND Employee__c = :psBefore.Employee__c
            LIMIT 1
        ];
        System.assertEquals(10000, psRerun.Adhoc_Bonus_Amount__c);
        System.assertEquals(2500, psRerun.Reimbursement_Amount__c);

        // 5. Verify PDF controller flags
        MonthlyPayslipPDFController pdfCtrl = new MonthlyPayslipPDFController(new ApexPages.StandardController(psRerun));
        System.assertEquals(true, pdfCtrl.hasAdhocBonus);
        System.assertEquals(true, pdfCtrl.hasReimbursement);

        // 6. Verify deleting one adjustment recalculates cleanly
        PayrollProcessingService.ActionResult delRes = PayrollProcessingService.deleteAdhocAdjustment(adjs[0].Id);
        System.assert(delRes.success, 'Delete adhoc adjustment should succeed');
        List<Payroll_Adhoc_Adjustment__c> remainingAdjs = PayrollProcessingService.getAdhocAdjustments(pp.Id, psBefore.Employee__c);
        System.assertEquals(1, remainingAdjs.size());

        // 7. Verify Paid lock prevents further edits
        PayrollProcessingService.markPayrollPeriodAsPaid(pp.Id);
        PayrollProcessingService.ActionResult lockedRes = PayrollProcessingService.saveAdhocAdjustment(
            pp.Id, psBefore.Employee__c, 'Bonus / Incentive', 1000, 'After Paid test'
        );
        System.assertEquals(false, lockedRes.success, 'Cannot add adjustments after period is Paid');

        Test.stopTest();
    }

    @isTest
    static void testPayslipPasswordProtection() {
        // 1. Verify password formatting helper rules
        Contact aksh = new Contact(FirstName = 'Akshaya', LastName = 'Pandian', Birthdate = Date.newInstance(1998, 11, 3), Employee_Id__c = 'Qbay0005');
        // Note: formula uses Contact.Name in SOQL; mock in memory via SObject Name isn't directly writable without insert/deserialize
        Contact c1 = (Contact) JSON.deserialize('{"Name":"Akshaya Pandian","Birthdate":"1998-11-03","Employee_Id__c":"Qbay0005"}', Contact.class);
        Contact c2 = (Contact) JSON.deserialize('{"Name":"Liya S.S","Birthdate":"2002-03-04","Employee_Id__c":"Qbay008"}', Contact.class);
        Contact cNoDob = (Contact) JSON.deserialize('{"Name":"Akshaya Pandian","Employee_Id__c":"Qbay0005"}', Contact.class);

        System.assertEquals('AKSH1998', PayrollProcessingService.computePayslipPassword(c1, null));
        System.assertEquals('LIYA2002', PayrollProcessingService.computePayslipPassword(c2, null));
        System.assertEquals('AKSH0005', PayrollProcessingService.computePayslipPassword(cNoDob, null));

        // 2. Prepare released payslip for community user (Birthdate already populated in @testSetup)
        User commUser = [SELECT Id, ContactId FROM User WHERE ContactId != null AND Alias = 'commu' LIMIT 1];
        Contact empCon = [SELECT Id, AccountId FROM Contact WHERE Id = :commUser.ContactId LIMIT 1];

        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];
        PayrollProcessingService.runPayroll(pp.Id);
        PayrollProcessingService.releasePayrollPeriod(pp.Id);

        Monthly_Payslip__c myPs = [
            SELECT Id
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp.Id AND Employee__c = :empCon.Id
            LIMIT 1
        ];

        // Create a second contact & payslip to verify ownership protection
        Contact otherCon = new Contact(
            FirstName = 'Other',
            LastName = 'Person',
            AccountId = empCon.AccountId,
            Email = 'other_' + DateTime.now().getTime() + '@qbay.com'
        );
        insert otherCon;
        Monthly_Payslip__c otherPs = new Monthly_Payslip__c(
            Payroll_Period__c = pp.Id,
            Employee__c = otherCon.Id,
            Release_Status__c = 'Released',
            Net_Payable__c = 10000
        );
        insert otherPs;

        Test.startTest();
        System.runAs(commUser) {
            Map<String, Object> badRes = PayrollProcessingService.verifyAndLoadMyPayslips('WRONG123');
            System.assertEquals(false, badRes.get('verified'));

            Map<String, Object> lowerRes = PayrollProcessingService.verifyAndLoadMyPayslips('test1998');
            System.assertEquals(false, lowerRes.get('verified'));
            System.assert(String.valueOf(lowerRes.get('error')).contains('UPPERCASE'));

            Map<String, Object> okRes = PayrollProcessingService.verifyAndLoadMyPayslips('TEST1998');
            System.assertEquals(true, okRes.get('verified'));
            List<Monthly_Payslip__c> slips = (List<Monthly_Payslip__c>) okRes.get('payslips');
            System.assertEquals(1, slips.size(), 'Should load own released payslip after unlock');

            Map<String, Object> badPdf = PayrollProcessingService.getProtectedPayslipPDF(myPs.Id, 'WRONG123');
            System.assertEquals(false, badPdf.get('success'));

            Map<String, Object> idorPdf = PayrollProcessingService.getProtectedPayslipPDF(otherPs.Id, 'TEST1998');
            System.assertEquals(false, idorPdf.get('success'), 'Must block accessing another employee payslip');

            Map<String, Object> okPdf = PayrollProcessingService.getProtectedPayslipPDF(myPs.Id, 'TEST1998');
            System.assertEquals(true, okPdf.get('success'));
            System.assertEquals('TEST1998', okPdf.get('pdfPassword'));
            System.assertNotEquals(null, okPdf.get('pdfBase64'));
        }
        Test.stopTest();
    }
}
