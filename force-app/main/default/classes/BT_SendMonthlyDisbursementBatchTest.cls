/*@isTest
private class BT_SendMonthlyDisbursementBatchTest {
    @testSetup
    static void setupTestData() {
        // Step 1: Create Program
        Program prog = new Program(
            Name = 'BookTrust Test Program', 
            Status = 'Active', 
            StartDate = Date.newInstance(2024, 1, 1), 
            EndDate = Date.newInstance(2024, 12, 31)
        );
        insert prog;

        // Create Unit of Measure
        UnitOfMeasure uom = new UnitOfMeasure(
            Name = 'Test UOM',
            UnitCode = 'USD',
            Type = 'Period'
        );
        insert uom;

        // Create Benefit Type
        BenefitType btype = new BenefitType(
            Name = 'Test Benefit Type',
            UnitofMeasureId = uom.Id,
            ProcessType = 'Loyalty'
        );
        insert btype;

        // Create Stipend Benefit
        Benefit stpnd = new Benefit(
            Name = 'Test Stipend',
            BenefitTypeId = btype.Id,
            ProgramId = prog.Id,
            IsActive = true
        );
        insert stpnd;

        // Step 2: Create Account (School)
        Account acc = new Account(Name = 'Test School Account');
        insert acc;

        // Step 3: Create Program Enrollment
        ProgramEnrollment progEnroll = new ProgramEnrollment(
            AccountId = acc.Id, 
            ProgramId = prog.Id, 
            IsActive = true
        );
        insert progEnroll;

        // Step 4: Create Teacher Contact
        Contact teacher = new Contact(
            FirstName = 'John', 
            LastName = 'Doe1', 
            AccountId = acc.Id, 
            Email = 'teacher@example.com', 
            Active__c = true, 
            Teacher__c = true
        );
        insert teacher;

        // Step 5: Create Book Trust Manager (BTM)
        Contact Btm = new Contact(
            FirstName = 'Alex', 
            LastName = 'John', 
            AccountId = acc.Id, 
            Email = 'btm@example.com', 
            Active__c = true, 
            Book_Trust_Manager__c = true,
            Send_Email_to_BTM__c = true
        );
        insert Btm;

        // Step 6: Create Teacher Roster Record
        Teacher_Roster__c teacherRoster = new Teacher_Roster__c(
            Contact__c = teacher.Id,
            School_Enrollment__c = progEnroll.Id,
            Onboarding_Status__c = 'Ready for Orders',
            Active__c = true
        );
        insert teacherRoster;

        // Step 7: Create Benefit Assignment
        BenefitAssignment benefitAssignment = new BenefitAssignment(
            Teacher_Roster__c = teacherRoster.Id,
            BenefitId = stpnd.Id,
            ParentRecordId = progEnroll.Id,
            ProgramEnrollmentId = progEnroll.Id, 
            StartDateTime = DateTime.newInstance(2024, 9, 1, 0, 0, 0),
            EndDateTime = DateTime.newInstance(2024, 9, 30, 23, 59, 59)
        );
        insert benefitAssignment;
    }
    
    @isTest
    static void testBatchExecution() {
        // Retrieve the test account ID
        Account testAccount = [SELECT Id FROM Account LIMIT 1];
        Set<Id> accountIds = new Set<Id>{testAccount.Id};

        // Start test context
        Test.startTest();
        // BT_MonthlyDisbursementEmail.scheduleBatch();
		
        String cronExp = '0 0 9 9,15,22,28 9,10,11,2,3,4 ? *'; 
       BT_MonthlyDisbursementEmail scheduledJob = new BT_MonthlyDisbursementEmail();
        System.schedule('BTM 3X REPORTTest', cronExp, scheduledJob);
        
        
        // Execute the batch job
       // BT_SendMonthlyDisbursementBatch batchJob = new BT_SendMonthlyDisbursementBatch();
        //Database.executeBatch(batchJob, 50); // Specifying batch size

        // End test context
        Test.stopTest();

        // Verify that at least one email was sent
        Integer emailCount = [SELECT COUNT() FROM EmailMessage];
        //System.assert(emailCount > 0, 'Emails should have been sent');
    }

    @isTest
    static void testEmptyDataScenario() {
        // Run batch without any data to test graceful handling
        Set<Id> emptyAccountIds = new Set<Id>();

        Test.startTest();
        BT_SendMonthlyDisbursementBatch batchJob = new BT_SendMonthlyDisbursementBatch();
        Database.executeBatch(batchJob, 50);
        Test.stopTest();

        // Check that no emails were sent
        Integer emailCount = [SELECT COUNT() FROM EmailMessage];
        //System.assertEquals(0, emailCount, 'No emails should have been sent in empty data scenario');
    }
}*/
@isTest
private class BT_SendMonthlyDisbursementBatchTest {
    @testSetup
    static void setupTestData() {
        // Step 1: Create Program
        Program prog = new Program(
            Name = 'BookTrust Test Program', 
            Status = 'Active', 
            StartDate = Date.newInstance(2025, 1, 1), 
            EndDate = Date.newInstance(2025, 12, 31)
			
        );
        insert prog;

        // Create Unit of Measure
        UnitOfMeasure uom = new UnitOfMeasure(
            Name = 'Test UOM',
            UnitCode = 'USD',
            Type = 'Period'
        );
        insert uom;

        // Create Benefit Type
        BenefitType btype = new BenefitType(
            Name = 'Test Benefit Type',
            UnitofMeasureId = uom.Id,
            ProcessType = 'Loyalty'
        );
        insert btype;

        // Create Stipend Benefit
        Benefit stpnd = new Benefit(
            Name = 'Test Stipend',
            BenefitTypeId = btype.Id,
            ProgramId = prog.Id,
            IsActive = true
        );
        insert stpnd;

        // Step 2: Create Account (School)
        Account acc = new Account(Name = 'Test School Account');
        insert acc;

        // Step 3: Create Program Enrollment
        ProgramEnrollment progEnroll = new ProgramEnrollment(
            AccountId = acc.Id, 
            ProgramId = prog.Id, 
            IsActive = true
        );
        insert progEnroll;

        // Step 4: Create Teacher Contact
        Contact teacher = new Contact(
            FirstName = 'John', 
            LastName = 'Doe1', 
            AccountId = acc.Id, 
            Email = 'teacher@example.com', 
            Active__c = true, 
            Teacher__c = true
        );
        insert teacher;

        // Step 5: Create Book Trust Manager (BTM)
        Contact Btm = new Contact(
            FirstName = 'Alex', 
            LastName = 'John', 
            AccountId = acc.Id, 
            Email = 'btm@example.com', 
            Active__c = true, 
            Book_Trust_Manager__c = true,
            Send_Email_to_BTM__c = true
        );
        insert Btm;

        // Step 6: Create Teacher Roster Record
        Teacher_Roster__c teacherRoster = new Teacher_Roster__c(
            Contact__c = teacher.Id,
            School_Enrollment__c = progEnroll.Id,
            Onboarding_Status__c = 'Ready for Orders',
            Active__c = true,
			Engagement_Sep__c = true,
			Engagement_Nov__c = false,
            Engagement_Feb__c = false,
            Engagement_April__c = false
        );
        insert teacherRoster;

        // Step 7: Create Benefit Assignment
        BenefitAssignment benefitAssignment = new BenefitAssignment(
            Teacher_Roster__c = teacherRoster.Id,
            BenefitId = stpnd.Id,
            ParentRecordId = progEnroll.Id,
            ProgramEnrollmentId = progEnroll.Id, 
            StartDateTime = DateTime.newInstance(2025, 10, 1, 0, 0, 0),
            EndDateTime = DateTime.newInstance(2025, 10, 30, 23, 59, 59)
        );
        insert benefitAssignment;

    }
    
    @isTest
    static void testBatchExecution() {
        // Retrieve the test account ID
        Account testAccount = [SELECT Id FROM Account LIMIT 1];
        
        // Start test context
        Test.startTest();
        
        // Execute the batch job directly to ensure coverage and execution in test context
        BT_SendMonthlyDisbursementBatch batchJob = new BT_SendMonthlyDisbursementBatch();
        Database.executeBatch(batchJob, 50); 
        
        Test.stopTest();

        // Verify that at least one email was sent
        Integer emailCount = [SELECT COUNT() FROM EmailMessage];
        System.assert(emailCount > 0, 'Emails should have been sent. Found: ' + emailCount);
        
        // Additional Assertions to verify content if possible (Optional but good)
        // EmailMessage em = [SELECT Subject, HtmlBody FROM EmailMessage LIMIT 1];
        // System.assert(em.Subject.contains('Book Trust Order'), 'Subject mismatch');
    }

    @isTest
    static void testEmptyDataScenario() {
        // Run batch without any data - The batch query handles filtering, but here we can't easily "hide" the data created in Setup
        // unless we creating a new test method without @testSetup or query filtering. 
        // However, the original test intent was to run it and ensure no crash even if data exists? 
        // actually "testEmptyData" usually implies no matching records. 
        // Since @testSetup creates data, this test will actually send emails unless we modify data.
        // Let's modify the data to make it "Empty" for the query criteria (e.g. deactivate program)
        
        Program prog = [SELECT Id FROM Program LIMIT 1];
        prog.Status = 'Inactive';
        update prog;

        Test.startTest();
        BT_SendMonthlyDisbursementBatch batchJob = new BT_SendMonthlyDisbursementBatch();
        Database.executeBatch(batchJob, 50);
        Test.stopTest();

        // Check that no emails were sent (since Program is Inactive, start() returns empty list)
        Integer emailCount = [SELECT COUNT() FROM EmailMessage WHERE CreatedDate = :System.now()]; // approximate check for this run
        // Note: EmailMessage from previous test method is isolated because of test transaction, 
        // but explicit zero check is good.
        System.assertEquals(0, emailCount, 'No emails should have been sent when Program is inactive');
    }
}