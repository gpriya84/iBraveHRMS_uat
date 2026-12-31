@isTest
public class PayrollReportingServiceTest {

    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];
        Profile adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        User adminUser = new User(
            Alias = 'repadm',
            Email = 'repadmin' + DateTime.now().getTime() + '@qbay.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'ReportAdmin',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = adminProfile.Id,
            UserRoleId = r.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'repadmin' + DateTime.now().getTime() + '@qbay.com'
        );
        insert adminUser;

        System.runAs(adminUser) {
            Account acc = new Account(Name = 'Qbay Reporting Emp', OwnerId = adminUser.Id);
            insert acc;

            Contact con = new Contact(
                FirstName = 'Test',
                LastName = 'Reporter',
                AccountId = acc.Id,
                Email = 'reporter' + DateTime.now().getTime() + '@qbay.com',
                Employee_Id__c = 'Q-REP-01',
                User_Department__c = 'Salesforce',
                PAN_Number__c = 'ABCDE1234F',
                UAN_Number__c = '100998877665',
                ESIC_Number__c = '3100112233',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime'
            );
            insert con;

            Payroll_Period__c aprPeriod = new Payroll_Period__c(
                Name = 'April 2026', Month__c = 'April', Year__c = 2026, Status__c = 'Paid'
            );
            Payroll_Period__c mayPeriod = new Payroll_Period__c(
                Name = 'May 2026', Month__c = 'May', Year__c = 2026, Status__c = 'Under Review'
            );
            insert new List<Payroll_Period__c>{ aprPeriod, mayPeriod };

            Monthly_Payslip__c psApr = new Monthly_Payslip__c(
                Employee__c = con.Id,
                Payroll_Period__c = aprPeriod.Id,
                Total_Days_in_Month__c = 30,
                Worked_Days__c = 30,
                LOP_Days__c = 0,
                Basic_Pay__c = 15000,
                HRA__c = 6000,
                Conveyance_Allowance__c = 2000,
                Bucket_Allowance__c = 2000,
                Actual_Gross_Salary__c = 25000,
                EPF_Employee__c = 1800,
                ESI_Employee__c = 150,
                ESI_Employer_Contribution__c = 650,
                Professional_Tax__c = 208.33,
                TDS__c = 500,
                Loan_Advance__c = 0,
                Hold_Salary__c = 0,
                Held_Salary_Release__c = 0,
                Total_Deductions__c = 2508.33,
                Net_Payable__c = 22491.67,
                CTC__c = 26800,
                Release_Status__c = 'Paid'
            );
            Monthly_Payslip__c psMay = new Monthly_Payslip__c(
                Employee__c = con.Id,
                Payroll_Period__c = mayPeriod.Id,
                Total_Days_in_Month__c = 31,
                Worked_Days__c = 30,
                LOP_Days__c = 1,
                Basic_Pay__c = 14516.13,
                HRA__c = 5806.45,
                Conveyance_Allowance__c = 1935.48,
                Bucket_Allowance__c = 1935.48,
                Actual_Gross_Salary__c = 24193.54,
                EPF_Employee__c = 1741.94,
                ESI_Employee__c = 150,
                ESI_Employer_Contribution__c = 650,
                Professional_Tax__c = 208.33,
                TDS__c = 500,
                Loan_Advance__c = 0,
                Hold_Salary__c = 0,
                Held_Salary_Release__c = 0,
                Total_Deductions__c = 2450.27,
                Net_Payable__c = 21743.27,
                CTC__c = 25935.48,
                Release_Status__c = 'Under Review'
            );
            insert new List<Monthly_Payslip__c>{ psApr, psMay };
        }
    }

    @isTest
    static void testConsolidatedPayrollRegisterAllAndPaidOnly() {
        Test.startTest();
        // 1. All processed periods (April + May 2026)
        PayrollProcessingService.BankDisbursementPayload allPayload =
            PayrollReportingService.generateConsolidatedPayrollRegister(4, 2026, 5, 2026, false, 'Apr_2026_to_May_2026');
        System.assertNotEquals(null, allPayload);
        System.assertEquals(2, allPayload.recordCount, 'Should include both April and May payslips');
        System.assertEquals((22491.67 + 21743.27).setScale(2), allPayload.totalAmount);

        String html = EncodingUtil.base64Decode(allPayload.fileContentBase64).toString();
        System.assert(html.contains('<Worksheet ss:Name="Consolidated Summary">'), 'Sheet 1 must be Consolidated Summary');
        System.assert(html.contains('<Worksheet ss:Name="Monthly Ledger">'), 'Sheet 2 must be Monthly Ledger');
        System.assert(html.indexOf('MONTH-BY-MONTH PAYROLL LEDGER BREAKDOWN') > html.indexOf('<Worksheet ss:Name="Monthly Ledger">'), 'Month-by-month ledger must reside on Sheet 2');
        System.assert(html.contains('CONSOLIDATED PAYROLL SUMMARY REPORT'));
        System.assert(html.contains('MONTH-BY-MONTH PAYROLL LEDGER BREAKDOWN'));
        System.assert(html.contains('Test Reporter'));

        // 2. Paid & Released only (excludes May Under Review)
        PayrollProcessingService.BankDisbursementPayload paidPayload =
            PayrollReportingService.generateConsolidatedPayrollRegister(4, 2026, 5, 2026, true, 'Paid_Only');
        System.assertEquals(1, paidPayload.recordCount, 'Paid-only filter should exclude Under Review period');
        System.assertEquals(22491.67, paidPayload.totalAmount);

        // 3. Invalid date range throws exception
        Boolean threw = false;
        try {
            PayrollReportingService.generateConsolidatedPayrollRegister(6, 2026, 4, 2026, false, 'Bad');
        } catch (AuraHandledException ex) {
            threw = true;
        }
        System.assert(threw, 'Invalid date range must throw AuraHandledException');
        Test.stopTest();
    }

    @isTest
    static void testStatutoryComplianceExports() {
        Payroll_Period__c mayPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'May' LIMIT 1];

        Test.startTest();
        // 1. EPFO PF ECR 2.0 (.txt)
        PayrollProcessingService.BankDisbursementPayload ecrTxt =
            PayrollReportingService.generateStatutoryComplianceReport(mayPeriod.Id, 'PF_ECR_TXT');
        System.assert(ecrTxt.fileName.endsWith('.txt'));
        System.assertEquals(1, ecrTxt.recordCount);
        String txtContent = EncodingUtil.base64Decode(ecrTxt.fileContentBase64).toString();
        System.assert(txtContent.contains('#~#'), 'ECR file must use #~# delimiter');
        System.assert(txtContent.contains('100998877665'), 'ECR file must contain employee UAN');

        // 2. PF Verification Excel
        PayrollProcessingService.BankDisbursementPayload pfXls =
            PayrollReportingService.generateStatutoryComplianceReport(mayPeriod.Id, 'PF_ECR_XLS');
        String pfHtml = EncodingUtil.base64Decode(pfXls.fileContentBase64).toString();
        System.assert(pfHtml.contains('EPFO PROVIDENT FUND'));

        // 3. ESIC Contribution Excel
        PayrollProcessingService.BankDisbursementPayload esicXls =
            PayrollReportingService.generateStatutoryComplianceReport(mayPeriod.Id, 'ESIC_XLS');
        System.assertEquals(1, esicXls.recordCount);
        System.assertEquals(800, esicXls.totalAmount, 'ESIC total should be 150 + 650 = 800');

        // 4. PT Schedule Excel
        PayrollProcessingService.BankDisbursementPayload ptXls =
            PayrollReportingService.generateStatutoryComplianceReport(mayPeriod.Id, 'PT_XLS');
        System.assertEquals(208.33, ptXls.totalAmount);

        // 5. TDS Schedule Excel (cumulative YTD across Apr + May = 500 + 500 = 1000)
        PayrollProcessingService.BankDisbursementPayload tdsXls =
            PayrollReportingService.generateStatutoryComplianceReport(mayPeriod.Id, 'TDS_XLS');
        String tdsHtml = EncodingUtil.base64Decode(tdsXls.fileContentBase64).toString();
        System.assert(tdsHtml.contains('1000.00'), 'TDS schedule must compute YTD cumulative 1000.00 across Apr and May');

        Test.stopTest();
    }

    @isTest
    static void testConsolidatedStatutoryComplianceExports() {
        Test.startTest();
        // 1. Consolidated PF Excel (Apr + May)
        PayrollProcessingService.BankDisbursementPayload pfCons =
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, false, 'PF_ECR_XLS', 'Apr_to_May');
        String pfHtml = EncodingUtil.base64Decode(pfCons.fileContentBase64).toString();
        System.assert(pfCons.fileName.startsWith('PF_Consolidated_'));
        System.assertEquals(1, pfCons.recordCount, 'Aggregates 1 row per employee');
        System.assert(pfHtml.contains('EPFO PROVIDENT FUND (PF) CONSOLIDATED SUMMARY SHEET'));

        // 2. Consolidated ESIC Excel (Apr 800 + May 800 = 1600)
        PayrollProcessingService.BankDisbursementPayload esicCons =
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, false, 'ESIC_XLS', 'Apr_to_May');
        System.assertEquals(1600, esicCons.totalAmount, 'ESIC consolidated total across Apr+May must be 1600');

        // 3. Consolidated PT Excel (All = 416.66, Paid Only = 208.33)
        PayrollProcessingService.BankDisbursementPayload ptAll =
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, false, 'PT_XLS', 'Apr_to_May');
        System.assertEquals(416.66, ptAll.totalAmount);
        PayrollProcessingService.BankDisbursementPayload ptPaidOnly =
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, true, 'PT_XLS', 'Apr_Paid');
        System.assertEquals(208.33, ptPaidOnly.totalAmount);

        // 4. Consolidated TDS Excel (Apr 500 + May 500 = 1000)
        PayrollProcessingService.BankDisbursementPayload tdsCons =
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, false, 'TDS_XLS', 'Apr_to_May');
        System.assertEquals(1000, tdsCons.totalAmount);

        // 5. PF_ECR_TXT blocked in consolidated mode
        Boolean threw = false;
        try {
            PayrollReportingService.generateConsolidatedStatutoryComplianceReport(4, 2026, 5, 2026, false, 'PF_ECR_TXT', 'Apr_to_May');
        } catch (AuraHandledException ex) {
            threw = true;
        }
        System.assert(threw, 'PF_ECR_TXT must throw AuraHandledException in consolidated range mode');
        Test.stopTest();
    }

    @isTest
    static void testEpsOptOutEcrZeroContribution() {
        Contact con = [SELECT Id FROM Contact WHERE Employee_Id__c = 'Q-REP-01' LIMIT 1];
        con.EPS_Opt_Out__c = true;
        update con;

        Payroll_Period__c aprPeriod = [SELECT Id FROM Payroll_Period__c WHERE Month__c = 'April' LIMIT 1];

        Test.startTest();
        PayrollProcessingService.BankDisbursementPayload ecrTxt =
            PayrollReportingService.generateStatutoryComplianceReport(aprPeriod.Id, 'PF_ECR_TXT');
        String txtContent = EncodingUtil.base64Decode(ecrTxt.fileContentBase64).toString();
        // UAN#~#Name#~#Gross(25000)#~#EPF(15000)#~#EPS(0)#~#EDLI(15000)#~#EE(1800)#~#EPS(0)#~#Diff(1800)#~#NCP(0)#~#0
        System.assert(txtContent.contains('#~#15000#~#0#~#15000#~#1800#~#0#~#1800#~#'), 'EPS opted-out ECR line must report 0 EPS wages, 0 EPS contrib, and full diff to EPF');

        PayrollProcessingService.BankDisbursementPayload pfXls =
            PayrollReportingService.generateStatutoryComplianceReport(aprPeriod.Id, 'PF_ECR_XLS');
        String pfHtml = EncodingUtil.base64Decode(pfXls.fileContentBase64).toString();
        System.assert(pfHtml.contains('EPS Exempt (12% EPF)'), 'PF verification sheet must label EPS Exempt rows');
        Test.stopTest();
    }
}
