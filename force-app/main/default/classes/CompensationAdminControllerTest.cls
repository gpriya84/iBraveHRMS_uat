@isTest
private class CompensationAdminControllerTest {

    @testSetup
    static void setupTestData() {
        // Create Employee Contact
        Contact c = new Contact(
            FirstName = 'Test',
            LastName = 'Employee',
            Employee_Id__c = 'QB-TEST-01',
            Email = 'test.employee@example.com',
            User_Department__c = 'Salesforce',
            User_Designation__c = 'Software Engineer',
            Work_Location__c = 'Chennai',
            Professional_Tax_State__c = 'Tamil Nadu',
            Tax_Regime__c = 'New Regime',
            Date_of_Joining__c = Date.today().addYears(-2)
        );
        insert c;

        // Create Initial Offer Salary (using writeable fields)
        Salary_Details__c s = new Salary_Details__c(
            Contact__c = c.Id,
            Gross_Salary__c = 600000,
            Basic_Percentage__c = 60,
            HRA_percentage__c = 50,
            Bucket_Allowance_Percentage__c = 10,
            Salary_Version__c = 'Offer',
            Is_Active__c = true,
            Effective_From_Date__c = Date.today().addYears(-1),
            Reason_for_Revision__c = 'Initial Offer'
        );
        insert s;
    }

    @isTest
    static void testGetEmployeeDirectoryAndWorkspace() {
        Test.startTest();
        List<CompensationAdminController.EmployeeSummary> directory = CompensationAdminController.getEmployeeDirectory();
        System.assertNotEquals(0, directory.size(), 'Directory should not be empty');

        Id contactId = directory[0].contactId;
        CompensationAdminController.EmployeeWorkspacePayload payload = CompensationAdminController.getEmployeeSalaryWorkspace(contactId);
        Test.stopTest();

        System.assertNotEquals(null, payload.employee, 'Employee info should be loaded');
        System.assertNotEquals(null, payload.currentSalary, 'Current active salary should be loaded');
        System.assertEquals(600000, payload.currentSalary.annualGross, 'Annual gross should match');
    }

    @isTest
    static void testSaveSalaryRevision() {
        Contact c = [SELECT Id FROM Contact WHERE Employee_Id__c = 'QB-TEST-01' LIMIT 1];
        Salary_Details__c initialSalary = [SELECT Id, Is_Active__c FROM Salary_Details__c WHERE Contact__c = :c.Id LIMIT 1];
        System.assertEquals(true, initialSalary.Is_Active__c, 'Initial salary must be active');

        Map<String, Object> revData = new Map<String, Object>();
        revData.put('contactId', c.Id);
        revData.put('annualGross', 720000);
        revData.put('basicMonthly', 36000);
        revData.put('basicPct', 60);
        revData.put('isBasicManual', false);
        revData.put('hraMonthly', 18000);
        revData.put('hraPct', 50);
        revData.put('isHraManual', false);
        revData.put('bucketMonthly', 6000);
        revData.put('otherMonthly', 0);
        revData.put('variableAnnual', 0);
        revData.put('healthAnnual', 12000);
        revData.put('isGratuity', true);
        revData.put('effectiveFromDate', String.valueOf(Date.today()));
        revData.put('cadence', 'Yearly Appraisal');
        revData.put('reason', 'Annual Performance Increment');
        revData.put('taxRegime', 'New Regime');
        revData.put('activateImmediately', false); // Test Draft Pending Approval

        Test.startTest();
        Map<String, Object> response = CompensationAdminController.saveSalaryRevision(JSON.serialize(revData));
        System.assertEquals(true, response.get('success'), 'Save revision should succeed');
        Id newSalaryId = (Id) response.get('newSalaryId');

        // Prior record should still be active because revision is pending approval
        Salary_Details__c oldRecord = [SELECT Id, Is_Active__c FROM Salary_Details__c WHERE Id = :initialSalary.Id];
        System.assertEquals(true, oldRecord.Is_Active__c, 'Prior record should remain active before approval');

        // Approve and activate
        Map<String, Object> approveRes = CompensationAdminController.approveAndActivateSalaryRevision(newSalaryId);
        System.assertEquals(true, approveRes.get('success'), 'Approval should succeed');

        // Send appraisal letter email
        Map<String, Object> emailRes = CompensationAdminController.sendAppraisalLetterEmail(newSalaryId);
        System.assertEquals(true, emailRes.get('success'), 'Email send should succeed');
        Test.stopTest();

        // Verify old record deactivated
        Salary_Details__c archivedRecord = [SELECT Id, Is_Active__c, Effective_To_Date__c FROM Salary_Details__c WHERE Id = :initialSalary.Id];
        System.assertEquals(false, archivedRecord.Is_Active__c, 'Prior record should now be deactivated');

        // Verify New Record is Active and marked Revision
        Salary_Details__c newRecord = [SELECT Id, Is_Active__c, Salary_Version__c, Gross_Salary__c FROM Salary_Details__c WHERE Id = :newSalaryId];
        System.assertEquals(true, newRecord.Is_Active__c, 'New record should be active');
        System.assertEquals('Revision', newRecord.Salary_Version__c, 'Salary Version should be Revision');
        System.assertEquals(720000, newRecord.Gross_Salary__c, 'Gross salary should be 720000');

        // Test Editing existing revision
        revData.put('salaryId', newSalaryId);
        revData.put('annualGross', 750000);
        revData.put('activateImmediately', true);
        Map<String, Object> updateRes = CompensationAdminController.saveSalaryRevision(JSON.serialize(revData));
        System.assertEquals(true, updateRes.get('success'), 'Update should succeed');
        System.assertEquals(true, updateRes.get('isUpdate'), 'Should be identified as update');
    }

    @isTest
    static void testPromotionWithAppraisalAndApproval() {
        Contact emp = [SELECT Id, Title, User_Designation__c FROM Contact WHERE Email = 'test.employee@example.com' LIMIT 1];

        Map<String, Object> revData = new Map<String, Object>();
        revData.put('contactId', emp.Id);
        revData.put('annualGross', 850000);
        revData.put('basicMonthly', 42500);
        revData.put('basicPct', 60);
        revData.put('isBasicManual', false);
        revData.put('hraMonthly', 21250);
        revData.put('hraPct', 50);
        revData.put('isHraManual', false);
        revData.put('bucketMonthly', 7083.33);
        revData.put('otherMonthly', 0);
        revData.put('variableAnnual', 0);
        revData.put('healthAnnual', 12000);
        revData.put('isGratuity', true);
        revData.put('effectiveFromDate', String.valueOf(Date.today()));
        revData.put('cadence', 'Promotion');
        revData.put('reason', 'Promoted to Tech Lead');
        revData.put('taxRegime', 'New Regime');
        revData.put('appraisalType', 'Promotion with Appraisal');
        revData.put('newDesignation', 'Tech Lead');
        revData.put('currentDesignation', 'Software Engineer');
        revData.put('activateImmediately', false);

        Test.startTest();
        List<Map<String, String>> desigOpts = CompensationAdminController.getDesignationOptions();
        System.assertNotEquals(0, desigOpts.size(), 'Designations should be loaded');

        Map<String, Object> response = CompensationAdminController.saveSalaryRevision(JSON.serialize(revData));
        System.assertEquals(true, response.get('success'), 'Promotion save should succeed');
        Id promoSalaryId = (Id) response.get('newSalaryId');

        Salary_Details__c saved = [SELECT Id, Appraisal_Type__c, New_Designation__c FROM Salary_Details__c WHERE Id = :promoSalaryId];
        System.assertEquals('Promotion with Appraisal', saved.Appraisal_Type__c);
        System.assertEquals('Tech Lead', saved.New_Designation__c);

        // Approve Promotion
        Map<String, Object> approveRes = CompensationAdminController.approveAndActivateSalaryRevision(promoSalaryId);
        System.assertEquals(true, approveRes.get('success'));

        // Send Letter Email
        Map<String, Object> emailRes = CompensationAdminController.sendAppraisalLetterEmail(promoSalaryId);
        System.assertEquals(true, emailRes.get('success'));
        Test.stopTest();

        // Verify Contact Designation auto-updated
        Contact updatedEmp = [SELECT Id, Title, User_Designation__c FROM Contact WHERE Id = :emp.Id];
        System.assertEquals('Tech Lead', updatedEmp.User_Designation__c, 'Employee designation should be updated to Tech Lead');
        System.assertEquals('Tech Lead', updatedEmp.Title, 'Employee title should be updated to Tech Lead');
    }

    @isTest
    static void testEpsPreferenceToggle() {
        Contact emp = [SELECT Id FROM Contact WHERE Email = 'test.employee@example.com' LIMIT 1];

        Test.startTest();
        Boolean updated = CompensationAdminController.updateEmployeeEpsPreference(emp.Id, true, false);
        System.assertEquals(true, updated);

        CompensationAdminController.EmployeeWorkspacePayload ws = CompensationAdminController.getEmployeeSalaryWorkspace(emp.Id);
        System.assertEquals(true, ws.employee.epsOptOut);
        System.assertEquals(true, ws.employee.epsExcluded);
        System.assertEquals('Explicit EPS Opt-Out', ws.employee.epsStatusLabel);
        Test.stopTest();
    }
}
