@isTest
public class PayrollEmailDeliveryServiceTest {

    @testSetup
    static void setupTestData() {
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

            Contact con1 = new Contact(
                FirstName = 'Alice', 
                LastName = 'Smith', 
                AccountId = acc.Id, 
                Email = 'alice.smith' + DateTime.now().getTime() + '@qbay.com',
                Employee_Id__c = 'Q-010',
                User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime'
            );
            Contact con2 = new Contact(
                FirstName = 'Bob', 
                LastName = 'NoEmail', 
                AccountId = acc.Id, 
                Employee_Id__c = 'Q-011',
                User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime'
            );
            insert new List<Contact>{ con1, con2 };

            Profile communityProfile = [SELECT Id FROM Profile WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%' ORDER BY CreatedDate DESC LIMIT 1];
            User u1 = new User(
                Alias = 'alice', 
                Email=con1.Email, 
                EmailEncodingKey='UTF-8', 
                FirstName='Alice',
                LastName=con1.LastName, 
                LanguageLocaleKey='en_US', 
                LocaleSidKey='en_US', 
                ProfileId = communityProfile.Id, 
                TimeZoneSidKey='Asia/Kolkata', 
                UserName='alice' + DateTime.now().getTime() + '@qbay.com',
                ContactId = con1.Id
            );
            insert u1;

            Salary_Details__c sd = new Salary_Details__c(
                Contact__c = con1.Id,
                Gross_Salary__c = 600000,
                Basic_Percentage__c = 40,
                HRA_percentage__c = 20,
                Is_Active__c = true
            );
            insert sd;

            Payroll_Period__c pp = new Payroll_Period__c(
                Name = 'April 2026',
                Month__c = 'April',
                Year__c = 2026,
                Status__c = 'Draft'
            );
            insert pp;

            // Create payslips
            Monthly_Payslip__c ps1 = new Monthly_Payslip__c(
                Employee__c = con1.Id,
                Payroll_Period__c = pp.Id,
                Actual_Gross_Salary__c = 50000,
                Basic_Pay__c = 20000,
                HRA__c = 10000,
                Total_Deductions__c = 4000,
                Net_Payable__c = 46000,
                Total_Days_in_Month__c = 30,
                Worked_Days__c = 30
            );
            Monthly_Payslip__c ps2 = new Monthly_Payslip__c(
                Employee__c = con2.Id,
                Payroll_Period__c = pp.Id,
                Actual_Gross_Salary__c = 40000,
                Basic_Pay__c = 16000,
                HRA__c = 8000,
                Total_Deductions__c = 3000,
                Net_Payable__c = 37000,
                Total_Days_in_Month__c = 30,
                Worked_Days__c = 30
            );
            insert new List<Monthly_Payslip__c>{ ps1, ps2 };
        }
    }

    @isTest
    static void testSendSinglePayslipEmailSuccess() {
        Monthly_Payslip__c ps = [
            SELECT Id, Employee__r.Email 
            FROM Monthly_Payslip__c 
            WHERE Employee__r.Email != null 
            LIMIT 1
        ];

        Test.startTest();
        PayrollEmailDeliveryService.DeliveryResult result = PayrollEmailDeliveryService.sendSinglePayslipEmail(ps.Id);
        Test.stopTest();

        System.assert(result.success, 'Single email delivery should succeed: ' + result.message);
        System.assertEquals(1, result.sentCount, 'Should record 1 sent email');

        Monthly_Payslip__c updatedPs = [
            SELECT Email_Sent__c, Email_Sent_Date__c, Email_Delivery_Status__c 
            FROM Monthly_Payslip__c 
            WHERE Id = :ps.Id
        ];
        System.assertEquals(true, updatedPs.Email_Sent__c, 'Email_Sent__c should be true');
        System.assertEquals('Delivered', updatedPs.Email_Delivery_Status__c, 'Status should be Delivered');
        System.assertNotEquals(null, updatedPs.Email_Sent_Date__c, 'Sent date should be recorded');
    }

    @isTest
    static void testSendSinglePayslipEmailMissingEmail() {
        Monthly_Payslip__c ps = [
            SELECT Id, Employee__r.Email 
            FROM Monthly_Payslip__c 
            WHERE Employee__r.Email = null 
            LIMIT 1
        ];

        Test.startTest();
        PayrollEmailDeliveryService.DeliveryResult result = PayrollEmailDeliveryService.sendSinglePayslipEmail(ps.Id);
        Test.stopTest();

        System.assertEquals(false, result.success, 'Should fail due to missing email');
        System.assertEquals(1, result.failedCount, 'Should record 1 failed email');

        Monthly_Payslip__c updatedPs = [
            SELECT Email_Sent__c, Email_Delivery_Status__c, Email_Error_Message__c 
            FROM Monthly_Payslip__c 
            WHERE Id = :ps.Id
        ];
        System.assertEquals(false, updatedPs.Email_Sent__c, 'Email_Sent__c should remain false');
        System.assertEquals('Failed', updatedPs.Email_Delivery_Status__c, 'Status should be Failed');
    }

    @isTest
    static void testBatchEmailDelivery() {
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        Test.startTest();
        PayrollEmailDeliveryService.DeliveryResult result = PayrollProcessingService.sendBatchPayslipEmails(pp.Id);
        Test.stopTest();

        System.assert(result.success, 'Batch execution should be initiated: ' + result.message);
        System.assertNotEquals(null, result.jobId, 'Batch Job ID should be generated');
    }

    @isTest
    static void testPayrollProcessingServiceEmailWrappers() {
        Monthly_Payslip__c ps = [
            SELECT Id 
            FROM Monthly_Payslip__c 
            WHERE Employee__r.Email != null 
            LIMIT 1
        ];

        Test.startTest();
        PayrollEmailDeliveryService.DeliveryResult singleRes = PayrollProcessingService.sendSinglePayslipEmail(ps.Id);
        Test.stopTest();

        System.assert(singleRes.success, 'Wrapper method should forward to service correctly');
    }

    @isTest
    static void testHoldSalaryEmailBlocking() {
        Monthly_Payslip__c ps = [
            SELECT Id 
            FROM Monthly_Payslip__c 
            WHERE Employee__r.Email != null 
            LIMIT 1
        ];
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        // Put salary on hold
        ps.Is_Salary_Held__c = true;
        ps.Hold_Reason__c = 'Pending Asset Clearance';
        ps.Release_Status__c = 'Held';
        update ps;

        Test.startTest();
        // 1. Single email delivery should be blocked
        PayrollEmailDeliveryService.DeliveryResult singleRes = PayrollEmailDeliveryService.sendSinglePayslipEmail(ps.Id);
        System.assertEquals(false, singleRes.success, 'Email delivery must be blocked when salary is on hold');
        System.assert(singleRes.message.contains('hold') || singleRes.message.contains('Hold'), 'Error message should indicate salary is on hold');

        // 2. Batch email delivery should execute and skip held employee
        PayrollEmailDeliveryService.DeliveryResult batchRes = PayrollProcessingService.sendBatchPayslipEmails(pp.Id);
        System.assert(batchRes.success, 'Batch dispatch should succeed');
        Test.stopTest();
    }
}
