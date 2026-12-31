@isTest
private class TaxDeclarationControllerTest {

    @testSetup
    static void setupTestData() {
        // Create test contact
        Contact con = new Contact(
            FirstName = 'Test',
            LastName = 'Employee',
            Employee_Id__c = 'EMP-TAX-01',
            User_Department__c = 'Salesforce',
            User_Designation__c = 'Software Engineer',
            Tax_Regime__c = 'Old Regime',
            Professional_Tax_State__c = 'Tamil Nadu',
            Date_of_Joining__c = Date.today().addYears(-1)
        );
        insert con;

        // Create active salary detail
        Salary_Details__c sd = new Salary_Details__c(
            Contact__c = con.Id,
            Gross_Salary__c = 1200000,
            Annual_CTC__c = 1200000,
            Basic_Percentage__c = 50,
            HRA_percentage__c = 25,
            Is_Active__c = true,
            Status__c = 'Active'
        );
        insert sd;

        // Create test tax declaration
        Tax_Declaration__c td = new Tax_Declaration__c(
            Employee__c = UserInfo.getUserId(),
            Financial_Year__c = '2026-27',
            Status__c = 'Submitted',
            Tax_Regime__c = 'Old Regime',
            ELSS__c = 50000,
            PPF__c = 50000,
            LIC__c = 25000,
            Section_80C_Total__c = 125000,
            Mediclaim_Self__c = 20000,
            Mediclaim_Parents__c = 30000,
            Section_80D_Total__c = 50000,
            NPS_80CCD_1B__c = 50000,
            Rent_Paid_Annual__c = 180000,
            Home_Loan_Interest__c = 150000
        );
        insert td;

        // Create ContentVersion and link to declaration
        ContentVersion cv = new ContentVersion(
            Title = 'LIC_Receipt_2026',
            PathOnClient = 'LIC_Receipt.pdf',
            VersionData = Blob.valueOf('Sample PDF Content'),
            IsMajorVersion = true
        );
        insert cv;

        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1].ContentDocumentId;

        ContentDocumentLink cdl = new ContentDocumentLink(
            LinkedEntityId = td.Id,
            ContentDocumentId = docId,
            ShareType = 'V',
            Visibility = 'AllUsers'
        );
        insert cdl;
    }

    @isTest
    static void testAvailableFinancialYears() {
        Test.startTest();
        List<String> years = TaxDeclarationController.getAvailableFinancialYears();
        Test.stopTest();

        System.assertNotEquals(null, years, 'Financial years list should not be null');
        System.assert(years.size() > 0, 'Should return at least current financial year');
    }

    @isTest
    static void testGetAndSaveDeclaration() {
        Test.startTest();
        Tax_Declaration__c existing = TaxDeclarationController.getDeclaration('2026-27');
        System.assertNotEquals(null, existing, 'Should fetch existing declaration');
        System.assertEquals('Submitted', existing.Status__c);

        // Test fetching non-existing year creates draft
        Tax_Declaration__c draft = TaxDeclarationController.getDeclaration('2029-30');
        System.assertNotEquals(null, draft, 'Should return new draft declaration');
        System.assertEquals('Draft', draft.Status__c);

        // Test save declaration
        draft.ELSS__c = 40000;
        draft.Section_80C_Total__c = 40000;
        Id savedId = TaxDeclarationController.saveDeclaration(draft);
        System.assertNotEquals(null, savedId, 'Saved declaration ID should not be null');

        // Test alias methods
        Tax_Declaration__c aliasResult = TaxDeclarationController.saveTaxDeclaration(draft);
        System.assertNotEquals(null, aliasResult);

        Tax_Declaration__c myDecl = TaxDeclarationController.getMyTaxDeclaration('2029-30');
        System.assertNotEquals(null, myDecl);
        Test.stopTest();
    }

    @isTest
    static void testGetActiveSalaryDetails() {
        Test.startTest();
        Salary_Details__c sd = TaxDeclarationController.getActiveSalaryDetails();
        Test.stopTest();
        // Since test running user might not have Contact link, method should handle gracefully
        System.debug('Fetched Salary: ' + sd);
    }

    @isTest
    static void testGetProofs() {
        Tax_Declaration__c td = [SELECT Id FROM Tax_Declaration__c LIMIT 1];

        Test.startTest();
        List<ContentVersion> proofs = TaxDeclarationController.getProofs(td.Id);
        Test.stopTest();

        System.assertNotEquals(null, proofs);
        System.assertEquals(1, proofs.size(), 'Should return 1 attached proof');
    }

    @isTest
    static void testAdminOperations() {
        Tax_Declaration__c td = [SELECT Id FROM Tax_Declaration__c LIMIT 1];

        Test.startTest();
        // 1. Get Metrics
        TaxDeclarationController.DeclarationSummaryMetrics metrics = 
            TaxDeclarationController.getDeclarationSummaryMetrics('2026-27');
        System.assertNotEquals(null, metrics);
        System.assertEquals(1, metrics.totalCount);
        System.assertEquals(1, metrics.pendingCount);

        // 2. Query declarations for Admin
        List<TaxDeclarationController.AdminDeclarationWrapper> wrappers = 
            TaxDeclarationController.getDeclarationsForAdmin('2026-27', 'All', '');
        System.assertNotEquals(null, wrappers);
        System.assertEquals(1, wrappers.size());

        // Test with Status Filter and search by current user's name
        List<TaxDeclarationController.AdminDeclarationWrapper> pendingOnly = 
            TaxDeclarationController.getDeclarationsForAdmin('2026-27', 'Submitted', UserInfo.getName());
        System.assertEquals(1, pendingOnly.size());

        // 3. Get Declaration Details
        TaxDeclarationController.DeclarationDetailWrapper detail = 
            TaxDeclarationController.getDeclarationDetails(td.Id);
        System.assertNotEquals(null, detail);
        System.assertEquals(1, detail.proofs.size());

        // 4. Update Status to Approved
        Boolean updateResult = TaxDeclarationController.updateDeclarationStatus(
            td.Id, 'Approved', 'All receipts verified and approved.'
        );
        System.assertEquals(true, updateResult);

        Tax_Declaration__c updatedTd = [SELECT Status__c, Reviewer_Comments__c, Reviewed_By__c FROM Tax_Declaration__c WHERE Id = :td.Id];
        System.assertEquals('Approved', updatedTd.Status__c);
        System.assertEquals('All receipts verified and approved.', updatedTd.Reviewer_Comments__c);
        System.assertEquals(UserInfo.getUserId(), updatedTd.Reviewed_By__c);

        // 5. Update Status to Rejected
        Boolean rejectResult = TaxDeclarationController.updateDeclarationStatus(
            td.Id, 'Rejected', 'Missing rent agreement.'
        );
        System.assertEquals(true, rejectResult);

        Test.stopTest();
    }

    @isTest
    static void testPayrollCalculationFinancialYearUtilities() {
        Test.startTest();
        // April 2026 -> 2026-27
        String fyApr = PayrollCalculationService.getFinancialYear(Date.newInstance(2026, 4, 15));
        System.assertEquals('2026-27', fyApr);

        // December 2026 -> 2026-27
        String fyDec = PayrollCalculationService.getFinancialYear(Date.newInstance(2026, 12, 31));
        System.assertEquals('2026-27', fyDec);

        // January 2027 -> 2026-27
        String fyJan = PayrollCalculationService.getFinancialYear(Date.newInstance(2027, 1, 10));
        System.assertEquals('2026-27', fyJan);

        // March 2027 -> 2026-27
        String fyMar = PayrollCalculationService.getFinancialYear(Date.newInstance(2027, 3, 31));
        System.assertEquals('2026-27', fyMar);

        // May 2027 by Month String -> 2027-28
        String fyMay = PayrollCalculationService.getFinancialYear('May', 2027);
        System.assertEquals('2027-28', fyMay);

        // February 2028 by Month String -> 2027-28
        String fyFeb = PayrollCalculationService.getFinancialYear('February', 2028);
        System.assertEquals('2027-28', fyFeb);

        String currentFy = PayrollCalculationService.getCurrentFinancialYear();
        System.assertNotEquals(null, currentFy);

        List<String> availableYears = PayrollCalculationService.getAvailableFinancialYears();
        System.assert(availableYears.size() > 0);
        Test.stopTest();
    }

    @isTest
    static void testExceptionsAndNullHandling() {
        Test.startTest();
        // Null declaration details
        TaxDeclarationController.DeclarationDetailWrapper nullDetail = 
            TaxDeclarationController.getDeclarationDetails(null);
        System.assertEquals(null, nullDetail);

        // Null proofs
        List<ContentVersion> emptyProofs = TaxDeclarationController.getProofs(null);
        System.assertEquals(0, emptyProofs.size());

        // Update with invalid status throws exception
        try {
            TaxDeclarationController.updateDeclarationStatus(null, 'InvalidStatus', '');
        } catch (Exception e) {
            System.assert(e.getMessage() != null);
        }

        // Save null declaration throws exception
        try {
            TaxDeclarationController.saveDeclaration(null);
        } catch (Exception e) {
            System.assert(e.getMessage() != null);
        }
        Test.stopTest();
    }

    @isTest
    static void testCutoffPolicyAndAdminLockOverride() {
        Test.startTest();
        // Default cutoff for FY 2026-27 should be Jan 10, 2027
        TaxDeclarationController.CutoffPolicyWrapper defaultCp = TaxDeclarationController.getCutoffPolicy('2026-27');
        System.assertEquals(Date.newInstance(2027, 1, 10), defaultCp.cutoffDate);
        System.assertEquals(false, defaultCp.isCustomOverride);

        // HR adjusts cutoff date for FY 2026-27
        Date extendedDate = Date.newInstance(2027, 1, 25);
        TaxDeclarationController.CutoffPolicyWrapper updatedCp = TaxDeclarationController.updateProofCutoffDate('2026-27', extendedDate);
        System.assertEquals(extendedDate, updatedCp.cutoffDate);
        System.assertEquals(true, updatedCp.isCustomOverride);

        // Past FY 2024-25 cutoff (2025-01-10) blocks employee submission
        Tax_Declaration__c pastDec = new Tax_Declaration__c(
            Employee__c = UserInfo.getUserId(),
            Financial_Year__c = '2024-25',
            Status__c = 'Draft',
            Tax_Regime__c = 'Old Regime',
            LIC__c = 10000,
            Other_80C_Investments__c = 0
        );
        Boolean blocked = false;
        try {
            TaxDeclarationController.saveDeclaration(pastDec);
        } catch (AuraHandledException ex) {
            blocked = true;
        }
        System.assert(blocked, 'Employee save after cutoff must be blocked');

        // Admin grants override unlock -> allowed
        insert pastDec;
        Boolean unlocked = TaxDeclarationController.toggleEmployeeSubmissionUnlock(pastDec.Id, true);
        System.assertEquals(true, unlocked);
        pastDec.LIC__c = 15000;
        Id savedId = TaxDeclarationController.saveDeclaration(pastDec);
        System.assertEquals(pastDec.Id, savedId);
        Test.stopTest();
    }

    @isTest
    static void testCategorizedProofsDuplicateGuardAndAdminEdit() {
        Tax_Declaration__c td = [SELECT Id FROM Tax_Declaration__c WHERE Financial_Year__c = '2026-27' LIMIT 1];

        // Create two ContentVersions (one unique LIC proof, one duplicate LIC receipt name)
        ContentVersion cv1 = new ContentVersion(
            Title = 'LIC_Receipt', PathOnClient = 'LIC_Receipt.pdf', VersionData = Blob.valueOf('PDF1'), IsMajorVersion = true
        );
        ContentVersion cvDup = new ContentVersion(
            Title = 'LIC_Receipt', PathOnClient = 'LIC_Receipt.pdf', VersionData = Blob.valueOf('PDF2'), IsMajorVersion = true
        );
        insert new List<ContentVersion>{ cv1, cvDup };

        Map<Id, ContentVersion> cvMap = new Map<Id, ContentVersion>([
            SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id IN :new Set<Id>{ cv1.Id, cvDup.Id }
        ]);
        Id doc1 = cvMap.get(cv1.Id).ContentDocumentId;
        Id docDup = cvMap.get(cvDup.Id).ContentDocumentId;

        insert new List<ContentDocumentLink>{
            new ContentDocumentLink(LinkedEntityId = td.Id, ContentDocumentId = doc1, ShareType = 'V', Visibility = 'AllUsers'),
            new ContentDocumentLink(LinkedEntityId = td.Id, ContentDocumentId = docDup, ShareType = 'V', Visibility = 'AllUsers')
        };

        Test.startTest();
        TaxDeclarationController.EmployeeDeclarationContext ctx = TaxDeclarationController.getEmployeeDeclarationContext('2026-27');
        System.assertNotEquals(null, ctx.declaration);
        System.assertEquals(false, ctx.isLockedForEmployee);

        // First upload tags unique file and links to Contact; second upload of same filename under same category is blocked
        Map<String, Object> firstUpload = TaxDeclarationController.tagAndLinkProofs(td.Id, '80C_LIC', new List<Id>{ doc1 });
        System.assertEquals(0, Integer.valueOf(firstUpload.get('skippedDuplicates')));

        Map<String, Object> dupUpload = TaxDeclarationController.tagAndLinkProofs(td.Id, '80C_LIC', new List<Id>{ docDup });
        System.assertEquals(1, Integer.valueOf(dupUpload.get('skippedDuplicates')), 'Duplicate upload must be detected and removed');

        List<TaxDeclarationController.ProofFileWrapper> proofs = TaxDeclarationController.getCategorizedProofs(td.Id);
        Boolean foundLicCat = false;
        for (TaxDeclarationController.ProofFileWrapper p : proofs) {
            if (p.documentId == doc1 && p.category == '80C_LIC') foundLicCat = true;
        }
        System.assert(foundLicCat, 'Unique proof should remain tagged with 80C_LIC category');

        // Exercise detach & re-link reusable document flow cleanly
        List<TaxDeclarationController.ProofFileWrapper> afterRemove = TaxDeclarationController.removeProofLink(td.Id, doc1);
        List<TaxDeclarationController.ProofFileWrapper> afterRelink = TaxDeclarationController.linkExistingContactDocument(td.Id, doc1, '80C_LIC');
        System.assert(afterRelink.size() > afterRemove.size(), 'Relinking existing doc must restore proof link');

        // Admin edits mismatched amounts & approves
        Boolean approved = TaxDeclarationController.reviewAndApproveDeclaration(
            td.Id, 'Approved', 'Adjusted ELSS due to missing receipt.',
            20000, 50000, 25000, 0,
            20000, 15000,
            50000, 180000, 150000
        );
        System.assertEquals(true, approved);

        Tax_Declaration__c adjustedTd = [
            SELECT Status__c, Section_80C_Total__c, Section_80D_Total__c, Admin_Adjusted__c, Original_Claimed_Snapshot__c
            FROM Tax_Declaration__c WHERE Id = :td.Id
        ];
        System.assertEquals('Approved', adjustedTd.Status__c);
        System.assertEquals(95000, adjustedTd.Section_80C_Total__c);
        System.assertEquals(35000, adjustedTd.Section_80D_Total__c);
        System.assertEquals(true, adjustedTd.Admin_Adjusted__c);
        System.assert(adjustedTd.Original_Claimed_Snapshot__c.contains('Original Employee Claim'));
        Test.stopTest();
    }
}
