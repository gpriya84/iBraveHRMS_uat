@isTest
public class PayrollVariablePayServiceTest {

    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];
        Profile adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        User adminUser = new User(
            Alias = 'vpadm',
            Email = 'vpadmin' + DateTime.now().getTime() + '@qbay.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'VarAdmin',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = adminProfile.Id,
            UserRoleId = r.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'vpadmin' + DateTime.now().getTime() + '@qbay.com'
        );
        insert adminUser;

        System.runAs(adminUser) {
            Account acc = new Account(Name = 'Qbay VarPay Emp', OwnerId = adminUser.Id);
            insert acc;

            Contact eligibleCon = new Contact(
                FirstName = 'Var', LastName = 'Eligible', AccountId = acc.Id,
                Email = 'varelig' + DateTime.now().getTime() + '@qbay.com',
                Employee_Id__c = 'VP-01', User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            Contact noticeCon = new Contact(
                FirstName = 'Var', LastName = 'Notice', AccountId = acc.Id,
                Email = 'varnotice' + DateTime.now().getTime() + '@qbay.com',
                Employee_Id__c = 'VP-02', User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Exit_Date__c = Date.newInstance(2026, 9, 30),
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            Contact matCon = new Contact(
                FirstName = 'Var', LastName = 'Maternity', AccountId = acc.Id,
                Email = 'varmat' + DateTime.now().getTime() + '@qbay.com',
                Employee_Id__c = 'VP-03', User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu', Tax_Regime__c = 'New Regime'
            );
            insert new List<Contact>{ eligibleCon, noticeCon, matCon };

            Profile commProfile = [SELECT Id FROM Profile WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%' ORDER BY CreatedDate DESC LIMIT 1];
            User uElig;
            User uMat;
            System.runAs(new User(Id = UserInfo.getUserId())) {
                Long ts = DateTime.now().getTime();
                uElig = new User(
                    Alias = 'vpel', Email = eligibleCon.Email, EmailEncodingKey = 'UTF-8',
                    FirstName = 'Var', LastName = 'Eligible',
                    LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                    ProfileId = commProfile.Id, TimeZoneSidKey = 'Asia/Kolkata',
                    UserName = 'vpel' + ts + '@qbay.com',
                    ContactId = eligibleCon.Id,
                    Employee_IDs__c = 'VP-01'
                );
                uMat = new User(
                    Alias = 'vpma', Email = matCon.Email, EmailEncodingKey = 'UTF-8',
                    FirstName = 'Var', LastName = 'Maternity',
                    LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                    ProfileId = commProfile.Id, TimeZoneSidKey = 'Asia/Kolkata',
                    UserName = 'vpma' + ts + '@qbay.com',
                    ContactId = matCon.Id,
                    Employee_IDs__c = 'VP-03'
                );
                insert new List<User>{ uElig, uMat };
            }
            matCon.Internal_User__c = uMat.Id;
            eligibleCon.Internal_User__c = uElig.Id;
            update new List<Contact>{ matCon, eligibleCon };

            Leave_Type__c matType = new Leave_Type__c(Leave_Type_Name__c = 'Maternity Leave', Leave_Code__c = 'QML');
            insert matType;
            insert new Leave_Request__c(
                Employee__c = uMat.Id,
                Leave_Type__c = matType.Id,
                Start_Date__c = Date.newInstance(2026, 9, 1),
                End_Date__c = Date.newInstance(2026, 9, 30),
                Total_Days__c = 30,
                Status__c = 'Approved'
            );

            insert new List<Salary_Details__c>{
                new Salary_Details__c(
                    Contact__c = eligibleCon.Id, Gross_Salary__c = 600000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20,
                    Variable_Pay__c = 60000, Variable_Pay_Frequency__c = 'Quarterly', Is_Active__c = true
                ),
                new Salary_Details__c(
                    Contact__c = noticeCon.Id, Gross_Salary__c = 600000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20,
                    Variable_Pay__c = 48000, Variable_Pay_Frequency__c = 'Quarterly', Is_Active__c = true
                ),
                new Salary_Details__c(
                    Contact__c = matCon.Id, Gross_Salary__c = 600000,
                    Basic_Percentage__c = 40, HRA_percentage__c = 20,
                    Variable_Pay__c = 48000, Variable_Pay_Frequency__c = 'Quarterly', Is_Active__c = true
                )
            };

            insert new List<Payroll_Period__c>{
                new Payroll_Period__c(Name = 'Sep 2026', Month__c = 'September', Year__c = 2026, Status__c = 'Draft'),
                new Payroll_Period__c(Name = 'Oct 2026', Month__c = 'October', Year__c = 2026, Status__c = 'Draft')
            };
        }
    }

    @isTest
    static void testScheduleAndEligibilityHelpers() {
        Test.startTest();
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Monthly', 4));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Quarterly', 6));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Quarterly', 9));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Quarterly', 12));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Quarterly', 3));
        System.assertEquals(false, PayrollVariablePayService.isScheduledPayoutMonth('Quarterly', 10));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Half-Yearly', 9));
        System.assertEquals(false, PayrollVariablePayService.isScheduledPayoutMonth('Half-Yearly', 6));
        System.assertEquals(true, PayrollVariablePayService.isScheduledPayoutMonth('Annual', 3));
        System.assertEquals(false, PayrollVariablePayService.isScheduledPayoutMonth('Annual', 9));

        System.assertEquals(5000, PayrollVariablePayService.computeCycleBaseAmount(60000, 'Monthly'));
        System.assertEquals(15000, PayrollVariablePayService.computeCycleBaseAmount(60000, 'Quarterly'));
        System.assertEquals(30000, PayrollVariablePayService.computeCycleBaseAmount(60000, 'Half-Yearly'));
        System.assertEquals(60000, PayrollVariablePayService.computeCycleBaseAmount(60000, 'Annual'));

        Contact c = new Contact(LastName = 'Test');
        System.assertEquals('Eligible', PayrollVariablePayService.evaluateEligibility(c, false, 29).status);
        System.assertEquals('Ineligible - Extended LOP', PayrollVariablePayService.evaluateEligibility(c, false, 30).status);
        System.assertEquals('Ineligible - Maternity Leave', PayrollVariablePayService.evaluateEligibility(c, true, 0).status);
        c.Exit_Date__c = Date.today();
        System.assertEquals('Ineligible - Notice Period', PayrollVariablePayService.evaluateEligibility(c, false, 0).status);
        Test.stopTest();
    }

    @isTest
    static void testPrepareApproveDeferAndRunPayroll() {
        Payroll_Period__c sepPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'September' LIMIT 1];
        Payroll_Period__c octPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'October' LIMIT 1];

        Test.startTest();
        // 1. Prepare September Q2 payouts (Notice & Maternity auto-excluded, Eligible = 15000 pending)
        PayrollVariablePayService.VariablePayWorkspacePayload sepWs = PayrollVariablePayService.prepareAndGetVariablePayouts(sepPeriod.Id);
        System.assertEquals(3, sepWs.payouts.size(), 'All 3 quarterly employees should appear in Sep Q2 review');

        Id eligPayoutId;
        Id noticePayoutId;
        for (PayrollVariablePayService.VariablePayoutRow row : sepWs.payouts) {
            if (row.empCode == 'VP-01') {
                eligPayoutId = row.payoutId;
                System.assertEquals('Eligible', row.eligibilityStatus);
                System.assertEquals(15000, row.calculatedAmount);
            } else if (row.empCode == 'VP-02') {
                noticePayoutId = row.payoutId;
                System.assertEquals('Ineligible - Notice Period', row.eligibilityStatus);
                System.assertEquals('Excluded', row.approvalStatus);
            } else if (row.empCode == 'VP-03') {
                System.assertEquals('Ineligible - Maternity Leave', row.eligibilityStatus);
                System.assertEquals('Excluded', row.approvalStatus);
            }
        }

        // 2. Bulk approve eligible + override notice period + exclude again
        Integer bulkCount = PayrollVariablePayService.bulkApproveEligiblePayouts(sepPeriod.Id);
        System.assertEquals(1, bulkCount);
        PayrollVariablePayService.approveVariablePayout(noticePayoutId, 5000, true, 'Exception approved');
        PayrollVariablePayService.excludeVariablePayout(noticePayoutId, 'Reverted exclusion');

        // 3. Defer VP-01 Sep Q2 payout to October (out-of-cycle carry forward)
        PayrollVariablePayService.deferVariablePayout(eligPayoutId, octPeriod.Id, 'Deferred Q2 review');

        // 4. Prepare October -> VP-01 appears with 15000 carried from Sep 2026
        PayrollVariablePayService.VariablePayWorkspacePayload octWs = PayrollVariablePayService.prepareAndGetVariablePayouts(octPeriod.Id);
        System.assertEquals(1, octWs.payouts.size(), 'Deferred payout must automatically flow into October');
        System.assertEquals(15000, octWs.payouts[0].deferredAmount);
        PayrollVariablePayService.approveVariablePayout(octWs.payouts[0].payoutId, 15000, false, 'Approved deferred payout');

        // 5. Run Payroll for October -> VP-01 receives exact 15000 Variable_Pay_Earned__c
        PayrollProcessingService.PayrollResult runResult = PayrollProcessingService.runPayroll(octPeriod.Id);
        System.assertEquals(true, runResult.success, 'Payroll run should succeed: ' + runResult.message);

        Monthly_Payslip__c ps = [
            SELECT Variable_Pay_Earned__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :octPeriod.Id AND Employee__r.Employee_Id__c = 'VP-01'
            LIMIT 1
        ];
        System.assertEquals(15000, ps.Variable_Pay_Earned__c, 'Approved deferred variable payout must flow into Monthly Payslip');

        // 6. Test manual pull-forward of another quarterly employee into October
        Contact matCon = [SELECT Id FROM Contact WHERE Employee_Id__c = 'VP-03' LIMIT 1];
        Boolean pulled = PayrollVariablePayService.pullEmployeeVariablePayout(octPeriod.Id, matCon.Id);
        System.assertEquals(true, pulled);
        Test.stopTest();
    }

    @isTest
    static void testApprovedLopLeaveReducesWorkedDaysAndVariablePay() {
        Contact eligCon = [SELECT Id, Internal_User__c FROM Contact WHERE Employee_Id__c = 'VP-01' LIMIT 1];
        Payroll_Period__c octPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'October' LIMIT 1];

        Leave_Type__c lopType = new Leave_Type__c(Leave_Type_Name__c = 'Loss of Pay', Leave_Code__c = 'LOP');
        insert lopType;
        insert new Leave_Request__c(
            Employee__c = eligCon.Internal_User__c,
            Leave_Type__c = lopType.Id,
            Start_Date__c = Date.newInstance(2026, 10, 5),
            End_Date__c = Date.newInstance(2026, 10, 9),
            Total_Days__c = 5,
            Status__c = 'Approved'
        );

        Test.startTest();
        Map<Id, Decimal> lopMap = PayrollVariablePayService.getLopLeaveDaysByContactId(
            new Set<Id>{ eligCon.Id }, Date.newInstance(2026, 10, 1), Date.newInstance(2026, 10, 31)
        );
        System.assertEquals(5, lopMap.get(eligCon.Id), 'LOP Leave Request mapped via User must return 5 days');

        PayrollProcessingService.PayrollResult runRes = PayrollProcessingService.runPayroll(octPeriod.Id);
        System.assertEquals(true, runRes.success, 'Run payroll should succeed');

        Monthly_Payslip__c ps = [
            SELECT Worked_Days__c, Total_Days_in_Month__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :octPeriod.Id AND Employee__c = :eligCon.Id
            LIMIT 1
        ];
        System.assertEquals(26, ps.Worked_Days__c, '31 total days - 5 approved LOP Leave days = 26 Worked Days');
        Test.stopTest();
    }

    @isTest
    static void testVariablePayLopProrationAndFutureOnlyDeferral() {
        Contact eligCon = [SELECT Id, Internal_User__c FROM Contact WHERE Employee_Id__c = 'VP-01' LIMIT 1];
        Payroll_Period__c sepPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'September' LIMIT 1];

        // Add past (Aug 2026) and future (Dec 2026) Draft periods to test deferral filtering
        Payroll_Period__c augPast = new Payroll_Period__c(Name = 'Aug 2026', Month__c = 'August', Year__c = 2026, Status__c = 'Draft');
        Payroll_Period__c decFuture = new Payroll_Period__c(Name = 'Dec 2026', Month__c = 'December', Year__c = 2026, Status__c = 'Draft');
        insert new List<Payroll_Period__c>{ augPast, decFuture };

        // Add 2 approved LOP days for VP-01 in September 2026 (30 days -> 28 paid days)
        Leave_Type__c lopType = new Leave_Type__c(Leave_Type_Name__c = 'Loss of Pay', Leave_Code__c = 'LOP');
        insert lopType;
        insert new Leave_Request__c(
            Employee__c = eligCon.Internal_User__c,
            Leave_Type__c = lopType.Id,
            Start_Date__c = Date.newInstance(2026, 9, 10),
            End_Date__c = Date.newInstance(2026, 9, 11),
            Total_Days__c = 2,
            Status__c = 'Approved'
        );

        // Point noticeCon.Internal_User__c mistakenly to eligCon's User to prove User.ContactId takes precedence
        Contact noticeCon = [SELECT Id FROM Contact WHERE Employee_Id__c = 'VP-02' LIMIT 1];
        System.runAs(new User(Id = UserInfo.getUserId())) {
            noticeCon.Internal_User__c = eligCon.Internal_User__c;
            update noticeCon;
        }

        Test.startTest();
        PayrollVariablePayService.VariablePayWorkspacePayload sepWs = PayrollVariablePayService.prepareAndGetVariablePayouts(sepPeriod.Id);
        Map<Id, Decimal> lopCheck = PayrollVariablePayService.getLopLeaveDaysByContactId(
            new Set<Id>{ eligCon.Id, noticeCon.Id }, Date.newInstance(2026, 9, 1), Date.newInstance(2026, 9, 30)
        );
        Test.stopTest();

        System.assertEquals(2, lopCheck.get(eligCon.Id), 'Authoritative User.ContactId must receive the 2 LOP days');
        System.assertEquals(null, lopCheck.get(noticeCon.Id), 'Mis-linked Internal_User__c must NOT hijack another employee LOP days');

        Boolean foundVp01 = false;
        for (PayrollVariablePayService.VariablePayoutRow row : sepWs.payouts) {
            if (row.empCode == 'VP-01') {
                foundVp01 = true;
                // 60000 annual / 4 quarters = 15000; 28/30 paid days = 14000.00
                System.assertEquals(14000.00, row.calculatedAmount, 'Quarterly variable pay must be prorated for 2 LOP days in 30-day Sep');
                System.assert(row.eligibilityReason != null && row.eligibilityReason.contains('LOP-prorated'), 'Reason must note LOP proration');
            }
        }
        System.assert(foundVp01, 'VP-01 payout row must be present');

        Set<String> optLabels = new Set<String>();
        for (Map<String, String> opt : sepWs.targetPeriodOptions) {
            optLabels.add(opt.get('label'));
        }
        System.assert(!optLabels.contains('Aug 2026'), 'Past period Aug 2026 must NOT appear in targetPeriodOptions');
        System.assert(optLabels.contains('Oct 2026'), 'Future period Oct 2026 must appear in targetPeriodOptions');
        System.assert(optLabels.contains('Dec 2026'), 'Future period Dec 2026 must appear in targetPeriodOptions');
    }
}
