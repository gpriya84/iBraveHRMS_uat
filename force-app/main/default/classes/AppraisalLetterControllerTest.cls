@isTest
private class AppraisalLetterControllerTest {

    @testSetup
    static void setupTestData() {
        Contact c = new Contact(
            FirstName = 'Priyadharshini',
            LastName = 'Gunasekaran',
            Employee_Id__c = 'QB-10122',
            User_Department__c = 'Salesforce',
            User_Designation__c = 'Software Engineer',
            Email = 'test.priya@example.com',
            Date_of_Joining__c = Date.today().addYears(-2)
        );
        insert c;

        Salary_Details__c s = new Salary_Details__c(
            Contact__c = c.Id,
            Gross_Salary__c = 542668,
            Basic_Percentage__c = 50,
            HRA_percentage__c = 50,
            Bucket_Allowance_Percentage__c = 20,
            Salary_Version__c = 'Revision',
            Is_Active__c = true,
            Effective_From_Date__c = Date.today(),
            Reason_for_Revision__c = 'Appraisal Promotion'
        );
        insert s;
    }

    @isTest
    static void testAppraisalLetterPDFController() {
        Salary_Details__c s = [SELECT Id FROM Salary_Details__c LIMIT 1];
        PageReference pageRef = Page.AppraisalLetterVF;
        pageRef.getParameters().put('id', s.Id);
        Test.setCurrentPage(pageRef);

        Test.startTest();
        AppraisalLetterController ctrl = new AppraisalLetterController();
        Test.stopTest();

        System.assertEquals(false, ctrl.hasError, 'Controller should not have errors');
        System.assertNotEquals(null, ctrl.contact, 'Contact should be populated');
        System.assertNotEquals(null, ctrl.salaryDetails, 'Salary details should be populated');
        System.assertNotEquals(null, ctrl.formattedCtcAnnual, 'CTC Annual should be formatted');
    }

    @isTest
    static void testMissingIdError() {
        PageReference pageRef = Page.AppraisalLetterVF;
        Test.setCurrentPage(pageRef);

        Test.startTest();
        AppraisalLetterController ctrl = new AppraisalLetterController();
        Test.stopTest();

        System.assertEquals(true, ctrl.hasError, 'Should report error when id is missing');
    }
}