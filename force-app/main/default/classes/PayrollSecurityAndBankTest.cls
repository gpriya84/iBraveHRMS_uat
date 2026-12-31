@isTest
public class PayrollSecurityAndBankTest {

    @testSetup
    static void setup() {
        UserRole r = [SELECT Id FROM UserRole WHERE PortalType = 'None' LIMIT 1];
        Profile adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        String stamp = String.valueOf(DateTime.now().getTime());

        User adminUser = new User(
            Alias = 'secadm',
            Email = 'secadmin' + stamp + '@qbay.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'SecAdmin',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = adminProfile.Id,
            UserRoleId = r.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            UserName = 'secadmin' + stamp + '@qbay.com'
        );
        insert adminUser;

        System.runAs(adminUser) {
            Account acc = new Account(Name = 'Qbay Security Test Account', OwnerId = adminUser.Id);
            insert acc;

            Contact emp1 = new Contact(
                FirstName = 'Riya',
                LastName = 'Sharma',
                AccountId = acc.Id,
                Email = 'riya' + stamp + '@qbay.com',
                Birthdate = Date.newInstance(1999, 7, 15),
                Employee_Id__c = 'QB-101',
                User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime',
                Date_of_joining__c = Date.newInstance(2024, 1, 10)
            );
            Contact emp2 = new Contact(
                FirstName = 'Vikram',
                LastName = 'Nair',
                AccountId = acc.Id,
                Email = 'vikram' + stamp + '@qbay.com',
                Birthdate = Date.newInstance(1997, 3, 20),
                Employee_Id__c = 'QB-102',
                User_Department__c = 'Salesforce',
                Employee_Category__c = 'On-Role(Team Member)',
                Professional_Tax_State__c = 'Tamil Nadu',
                Tax_Regime__c = 'New Regime',
                Date_of_joining__c = Date.newInstance(2023, 5, 1)
            );
            insert new List<Contact>{ emp1, emp2 };

            Profile communityProfile = [
                SELECT Id FROM Profile
                WHERE Name LIKE 'Customer Community%login%' OR Name LIKE 'Customer Community%Login%'
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
            User commUser = new User(
                Alias = 'riya1',
                Email = emp1.Email,
                EmailEncodingKey = 'UTF-8',
                FirstName = 'Riya',
                LastName = 'Sharma',
                LanguageLocaleKey = 'en_US',
                LocaleSidKey = 'en_US',
                ProfileId = communityProfile.Id,
                TimeZoneSidKey = 'Asia/Kolkata',
                UserName = 'riya' + stamp + '@qbay.com',
                ContactId = emp1.Id
            );
            insert commUser;

            insert new List<Salary_Details__c>{
                new Salary_Details__c(Contact__c = emp1.Id, Gross_Salary__c = 600000, Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true),
                new Salary_Details__c(Contact__c = emp2.Id, Gross_Salary__c = 720000, Basic_Percentage__c = 40, HRA_percentage__c = 20, Is_Active__c = true)
            };

            insert new Bank_Details__c(
                Contact__c = emp1.Id,
                Bank_Name__c = 'State Bank of India',
                Branch_Name__c = 'Guindy',
                Account_Holder_Name__c = 'Riya Sharma',
                Account_Number__c = '301122337890',
                IFSC_Code__c = 'SBIN0001234',
                Account_Type__c = 'Savings',
                Primary_Account__c = true,
                Status__c = 'Active',
                Remarks__c = 'Initial Onboarding Fresher Account'
            );

            List<Employee_Attendance__c> atts = new List<Employee_Attendance__c>();
            for (Integer i = 1; i <= 20; i++) {
                atts.add(new Employee_Attendance__c(
                    Employee_Name__c = commUser.Id,
                    Date__c = Date.newInstance(2026, 10, i),
                    Status__c = 'Present'
                ));
            }
            insert atts;

            insert new Payroll_Period__c(
                Name = 'October 2026',
                Month__c = 'October',
                Year__c = 2026,
                Status__c = 'Draft'
            );
        }
    }

    @isTest
    static void testNonAdminBlockedFromPrivilegedEndpointsAndDirectPdfs() {
        User commUser = [SELECT Id, ContactId FROM User WHERE Alias = 'riya1' LIMIT 1];
        Contact emp2 = [SELECT Id FROM Contact WHERE Employee_Id__c = 'QB-102' LIMIT 1];
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        PayrollProcessingService.runPayroll(pp.Id);
        PayrollProcessingService.releasePayrollPeriod(pp.Id);

        Monthly_Payslip__c myPs = [
            SELECT Id FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :pp.Id AND Employee__c = :commUser.ContactId LIMIT 1
        ];
        Monthly_Payslip__c peerPs = new Monthly_Payslip__c(
            Payroll_Period__c = pp.Id,
            Employee__c = emp2.Id,
            Release_Status__c = 'Released',
            Net_Payable__c = 45000
        );
        insert peerPs;

        Payroll_FnF_Settlement__c peerFnf = new Payroll_FnF_Settlement__c(
            Employee__c = emp2.Id,
            Status__c = 'Paid',
            Net_Settlement_Amount__c = 20000
        );
        insert peerFnf;

        Salary_Details__c peerSal = [SELECT Id FROM Salary_Details__c WHERE Contact__c = :emp2.Id LIMIT 1];

        Test.startTest();
        System.runAs(commUser) {
            Boolean blockedRun = false;
            try { PayrollProcessingService.runPayroll(pp.Id); } catch (AuraHandledException ex) { blockedRun = true; }
            System.assert(blockedRun, 'Non-admin must be blocked from runPayroll');

            Boolean blockedLegacyPayslips = false;
            try { PayrollProcessingService.getMyPayslips(); } catch (AuraHandledException ex) { blockedLegacyPayslips = true; }
            System.assert(blockedLegacyPayslips, 'Legacy unencrypted getMyPayslips must be blocked for non-admin');

            Boolean blockedRawPdf = false;
            try { PayrollProcessingService.getPayslipPDFBase64(myPs.Id); } catch (AuraHandledException ex) { blockedRawPdf = true; }
            System.assert(blockedRawPdf, 'Direct raw getPayslipPDFBase64 must be blocked for employees');

            Boolean blockedFnF = false;
            try { PayrollFnFService.getFnFWorkspace(); } catch (AuraHandledException ex) { blockedFnF = true; }
            System.assert(blockedFnF, 'Non-admin must be blocked from FnF workspace');

            Boolean blockedLoans = false;
            try { LoanManagementController.getAdminLoanWorkspace(); } catch (AuraHandledException ex) { blockedLoans = true; }
            System.assert(blockedLoans, 'Non-admin must be blocked from Admin Loans workspace');

            Boolean blockedComp = false;
            try { CompensationAdminController.getEmployeeDirectory(); } catch (AuraHandledException ex) { blockedComp = true; }
            System.assert(blockedComp, 'Non-admin must be blocked from Compensation directory');

            Boolean blockedStat = false;
            try { StatutoryConfigAdminController.getConfiguration('2026-27'); } catch (AuraHandledException ex) { blockedStat = true; }
            System.assert(blockedStat, 'Non-admin must be blocked from Statutory configuration');

            Boolean blockedTaxAdmin = false;
            try { TaxDeclarationController.getDeclarationsForAdmin('2026-27', 'All', ''); } catch (AuraHandledException ex) { blockedTaxAdmin = true; }
            System.assert(blockedTaxAdmin, 'Non-admin must be blocked from Admin Tax Declaration queue');

            Boolean blockedBankAdmin = false;
            try { BankDetailsPortalController.getAdminBankWorkspace('ALL', ''); } catch (AuraHandledException ex) { blockedBankAdmin = true; }
            System.assert(blockedBankAdmin, 'Non-admin must be blocked from Admin Bank Approval workspace');

            // Direct Visualforce controller checks
            ApexPages.currentPage().getParameters().put('id', peerPs.Id);
            MonthlyPayslipPDFController peerPdfCtrl = new MonthlyPayslipPDFController(new ApexPages.StandardController(peerPs));
            System.assertEquals(false, peerPdfCtrl.hasAccess, 'Employee must not access peer payslip PDF controller');
            System.assertEquals(null, peerPdfCtrl.payslip);

            ApexPages.currentPage().getParameters().put('id', myPs.Id);
            MonthlyPayslipPDFController ownPdfCtrl = new MonthlyPayslipPDFController(new ApexPages.StandardController(myPs));
            System.assertEquals(true, ownPdfCtrl.hasAccess, 'Employee should access own released payslip PDF');

            ApexPages.currentPage().getParameters().put('id', peerFnf.Id);
            FnFSettlementPDFController fnfCtrl = new FnFSettlementPDFController();
            System.assertEquals(false, fnfCtrl.hasAccess, 'Employee must not access peer F&F PDF');
            System.assertEquals(null, fnfCtrl.settlement);

            ApexPages.currentPage().getParameters().put('id', peerSal.Id);
            AppraisalLetterController appCtrl = new AppraisalLetterController();
            System.assertEquals(true, appCtrl.hasError, 'Employee must not access peer salary revision letter');
            System.assertEquals(null, appCtrl.salaryDetails);
        }
        Test.stopTest();
    }

    @isTest
    static void testEmployeeBankUpdateToCorporateHdfcAndApproval() {
        User commUser = [SELECT Id, ContactId FROM User WHERE Alias = 'riya1' LIMIT 1];
        Payroll_Period__c pp = [SELECT Id FROM Payroll_Period__c LIMIT 1];

        Id pendingId;
        Test.startTest();
        System.runAs(commUser) {
            BankDetailsPortalController.EmployeeBankWorkspace ws = BankDetailsPortalController.getMyBankWorkspace();
            System.assertNotEquals(null, ws.activeAccount, 'Should load initial active onboarding bank account');
            System.assertEquals('XXXX7890', ws.activeAccount.maskedAccountNumber, 'Employee portal must mask account number');

            pendingId = BankDetailsPortalController.submitBankChangeRequest(
                'HDFC Bank',
                'OMR Branch',
                'Riya Sharma',
                '50100999881234',
                'HDFC0009999',
                'Salary',
                'Corporate HDFC salary account opened',
                null,
                'HDFC_Welcome_Kit.pdf',
                EncodingUtil.base64Encode(Blob.valueOf('Sample Cancelled Cheque'))
            );

            // Prevent duplicate pending submission
            Boolean dupBlocked = false;
            try {
                BankDetailsPortalController.submitBankChangeRequest(
                    'HDFC Bank', 'OMR', 'Riya Sharma', '50100999881234', 'HDFC0009999', 'Salary', 'Dup', null, null, null
                );
            } catch (AuraHandledException ex) {
                dupBlocked = true;
            }
            System.assert(dupBlocked, 'Duplicate pending bank request must be blocked');
        }

        // Admin rejects first, leaving old SBI account intact
        BankDetailsPortalController.AdminBankWorkspace adminWs = BankDetailsPortalController.getAdminBankWorkspace('Pending Verification', 'Riya');
        System.assertEquals(1, adminWs.pendingCount);
        System.assertEquals('50100999881234', adminWs.records[0].accountNumber, 'Admin sees full account number');

        BankDetailsPortalController.rejectBankRequest(pendingId, 'Cancelled cheque image missing');
        Bank_Details__c rejectedRec = [SELECT Status__c, Primary_Account__c FROM Bank_Details__c WHERE Id = :pendingId];
        System.assertEquals('Rejected', rejectedRec.Status__c);
        System.assertEquals(false, rejectedRec.Primary_Account__c);

        // Employee submits cleanly again (missing proof initially), then edits pending request to add missed proof!
        Id hdfcId;
        System.runAs(commUser) {
            hdfcId = BankDetailsPortalController.submitBankChangeRequest(
                'HDFC Bank',
                'OMR Branch',
                'Riya Sharma',
                '50100999881234',
                'HDFC0009999',
                'Salary',
                'HDFC welcome kit pending',
                null,
                null,
                null
            );

            // Edit pending request: leave account number blank (must preserve existing), update branch + attach proof
            BankDetailsPortalController.updateMyPendingBankRequest(
                hdfcId,
                'HDFC Bank',
                'T Nagar Branch',
                'Riya Sharma',
                '',
                'HDFC0009999',
                'Salary',
                'Added missed cancelled cheque proof',
                'Cancelled_Cheque.pdf',
                EncodingUtil.base64Encode(Blob.valueOf('Proof Content'))
            );
        }

        Bank_Details__c editedHdfc = [SELECT Branch_Name__c, Account_Number__c, Remarks__c FROM Bank_Details__c WHERE Id = :hdfcId];
        System.assertEquals('T Nagar Branch', editedHdfc.Branch_Name__c, 'Pending edit should update branch');
        System.assertEquals('50100999881234', editedHdfc.Account_Number__c, 'Blank account number must preserve existing number');
        List<ContentDocumentLink> hdfcLinks = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :hdfcId];
        System.assertEquals(1, hdfcLinks.size(), 'Missed proof file must be attached');

        // Verify in-app proof preview works for owner employee & HR Admin
        System.runAs(commUser) {
            BankDetailsPortalController.ProofFileContent ownerPrev = BankDetailsPortalController.getBankProofPreview(hdfcId, hdfcLinks[0].ContentDocumentId);
            System.assertEquals(true, ownerPrev.isPdf, 'Uploaded proof should identify as PDF');
            System.assert(String.isNotBlank(ownerPrev.base64Data), 'Preview payload must contain file bytes');
        }
        BankDetailsPortalController.ProofFileContent adminPrev = BankDetailsPortalController.getBankProofPreview(hdfcId, hdfcLinks[0].ContentDocumentId);
        System.assertEquals('application/pdf', adminPrev.mimeType, 'Admin preview should return correct MIME type');

        BankDetailsPortalController.approveAndActivateBankAccount(hdfcId, 'Verified HDFC salary account');

        // Verify employee is blocked from editing once approved/active
        System.runAs(commUser) {
            Boolean blockedEditActive = false;
            try {
                BankDetailsPortalController.updateMyPendingBankRequest(
                    hdfcId, 'HDFC Bank', 'Tamper Branch', 'Riya Sharma', '9999999999', 'HDFC0009999', 'Salary', 'Tamper', null, null
                );
            } catch (AuraHandledException ex) {
                blockedEditActive = true;
            }
            System.assert(blockedEditActive, 'Approved/Active bank record must be locked from employee edits');
        }

        Bank_Details__c oldSbi = [
            SELECT Status__c, Primary_Account__c
            FROM Bank_Details__c
            WHERE Contact__c = :commUser.ContactId AND Bank_Name__c = 'State Bank of India'
            LIMIT 1
        ];
        Bank_Details__c newHdfc = [
            SELECT Status__c, Primary_Account__c
            FROM Bank_Details__c
            WHERE Id = :hdfcId
            LIMIT 1
        ];
        System.assertEquals('Inactive', oldSbi.Status__c, 'Prior personal account must become Inactive');
        System.assertEquals(false, oldSbi.Primary_Account__c);
        System.assertEquals('Active', newHdfc.Status__c, 'Approved HDFC account must become Active');
        System.assertEquals(true, newHdfc.Primary_Account__c);

        // Verify Payroll & Bank Export picks up the newly approved HDFC account
        PayrollProcessingService.runPayroll(pp.Id);
        PayrollProcessingService.BankDisbursementPayload neft = PayrollProcessingService.generateBankDisbursementData(pp.Id, 'BANK_CSV');
        String csv = EncodingUtil.base64Decode(neft.fileContentBase64).toString();
        System.assert(csv.contains('50100999881234'), 'Bank disbursement CSV must pay into newly approved HDFC account');
        System.assert(!csv.contains('301122337890'), 'Old inactive personal account must not be used for disbursement');
        Test.stopTest();
    }

    @isTest
    static void testOptionAEmailSummaryHasNoPdfAttachment() {
        Monthly_Payslip__c ps = new Monthly_Payslip__c(
            Actual_Gross_Salary__c = 50000,
            Total_Deductions__c = 4000,
            Net_Payable__c = 46000
        );
        Contact emp = new Contact(FirstName = 'Riya', LastName = 'Sharma', Email = 'riya@qbay.com');
        Payroll_Period__c pp = new Payroll_Period__c(Month__c = 'October', Year__c = 2026);
        ps.Employee__r = emp;
        ps.Payroll_Period__r = pp;

        Messaging.SingleEmailMessage mail = PayrollEmailDeliveryService.buildSingleEmail(ps, 'riya@qbay.com', null);
        System.assert(mail.getFileAttachments() == null || mail.getFileAttachments().isEmpty(), 'Option A summary email must not attach unencrypted PDF');
        System.assert(mail.getHtmlBody().contains('My Payslips'), 'Email should direct employee to protected Portal My Payslips');
        System.assertEquals('XXXX7890', PayrollSecurityUtil.maskAccountNumber('301122337890'));
    }

    @isTest
    static void testInvalidIfscBlockedByValidationRule() {
        Contact emp2 = [SELECT Id FROM Contact WHERE Employee_Id__c = 'QB-102' LIMIT 1];

        Test.startTest();
        // 1. Short malformed IFSC (like Sathish S's "HD456FC7") must be rejected
        Boolean shortBlocked = false;
        try {
            insert new Bank_Details__c(
                Contact__c = emp2.Id,
                Account_Number__c = '111122223333',
                IFSC_Code__c = 'HD456FC7',
                Status__c = 'Pending Verification'
            );
        } catch (DmlException ex) {
            shortBlocked = ex.getMessage().containsIgnoreCase('IFSC');
        }
        System.assert(shortBlocked, 'Short malformed IFSC must be rejected by Valid_IFSC_Format rule');

        // 2. IFSC containing internal whitespace must be rejected
        Boolean spaceBlocked = false;
        try {
            insert new Bank_Details__c(
                Contact__c = emp2.Id,
                Account_Number__c = '111122223333',
                IFSC_Code__c = 'HDFC0001 1590',
                Status__c = 'Pending Verification'
            );
        } catch (DmlException ex) {
            spaceBlocked = ex.getMessage().containsIgnoreCase('IFSC');
        }
        System.assert(spaceBlocked, 'Whitespace-corrupted IFSC must be rejected by Valid_IFSC_Format rule');

        // 3. Valid lowercase IFSC and blank IFSC should pass
        Bank_Details__c validLower = new Bank_Details__c(
            Contact__c = emp2.Id,
            Account_Number__c = '111122223333',
            IFSC_Code__c = 'icic0001234',
            Status__c = 'Pending Verification'
        );
        Bank_Details__c blankIfsc = new Bank_Details__c(
            Contact__c = emp2.Id,
            Account_Number__c = '444455556666',
            Status__c = 'Pending Verification'
        );
        insert new List<Bank_Details__c>{ validLower, blankIfsc };
        Test.stopTest();

        System.assertNotEquals(null, validLower.Id, 'Valid 11-char IFSC (lowercase) must be accepted');
        System.assertNotEquals(null, blankIfsc.Id, 'Blank IFSC must remain allowed until populated');
    }
}
