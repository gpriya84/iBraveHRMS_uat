@IsTest
public class HybridWorkScheduleControllerTest {

    // Utility method to create a test user with a manager
    private static User createTestUser(String alias, User manager) {
        Profile p = [SELECT Id FROM Profile WHERE Name='Standard User' LIMIT 1];
        User u = new User(
            FirstName = alias,
            LastName = 'Test',
            Email = alias + '@test.com',
            Username = alias + '@test.com.' + System.currentTimeMillis(),
            Alias = alias,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            ProfileId = p.Id,
            LanguageLocaleKey = 'en_US',
            ManagerId = manager != null ? manager.Id : null,
            IsActive = true
        );
        insert u;
        return u;
    }

    // Utility method to create a manager user
    private static User createManager() {
        Profile p = [SELECT Id FROM Profile WHERE Name='Standard User' LIMIT 1];
        User m = new User(
            FirstName = 'Manager',
            LastName = 'Test',
            Email = 'manager@test.com',
            Username = 'manager@test.com.' + System.currentTimeMillis(),
            Alias = 'mgr',
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            ProfileId = p.Id,
            LanguageLocaleKey = 'en_US',
            IsActive = true
        );
        insert m;
        return m;
    }

    @IsTest
    static void testSubmitHybridScheduleRequest() {
        User manager = createManager();
        User emp = createTestUser('emp1', manager);

        String scheduleMonth = Date.today().toStartOfMonth().format();
        String wfhDays = 'Monday;Tuesday';
        String officeDays = 'Wednesday;Thursday';
        String reason = 'This is a valid reason with more than 20 chars';

        Test.startTest();
        Map<String, Object> result = HybridWorkScheduleController.submitHybridScheduleRequest(
            emp.Id, scheduleMonth, wfhDays, officeDays, 'Flexible', reason
        );
        Test.stopTest();

       // System.assertEquals(true, result.get('success'));
       // System.assertNotEquals(null, result.get('scheduleId'));

        // Test validation error: missing reason
        Test.startTest();
        Map<String, Object> failResult = HybridWorkScheduleController.submitHybridScheduleRequest(
            emp.Id, scheduleMonth, wfhDays, officeDays, 'Flexible', 'short reason'
        );
        Test.stopTest();

        System.assertEquals(false, failResult.get('success'));
        System.assert(failResult.get('error').toString().contains('Reason must be at least 20 characters'));
    }

    @IsTest
    static void testProcessManagerDecisionApproveReject() {
        User manager = createManager();
        User emp = createTestUser('emp2', manager);

        // Create schedule
        Hybrid_Work_Schedule__c sched = new Hybrid_Work_Schedule__c(
            Employee__c = emp.Id,
            Manager__c = manager.Id,
            Schedule_Month__c = Date.today().toStartOfMonth(),
            Start_Date__c = Date.today().toStartOfMonth(),
            End_Date__c = Date.today().toStartOfMonth().addMonths(1).addDays(-1),
            WFH_days__c = 'Monday;Tuesday',
            Office_Days__c = 'Wednesday;Thursday',
            Schedule_Type__c = 'Flexible',
            Reason__c = 'This is a valid reason with more than 20 chars',
            Approval_Status__c = 'Pending Manager Approval',
            Is_Active__c = false,
            Total_WFH_Days__c = 8,
            Total_Office_Days__c = 8
        );
        insert sched;

        // Approve schedule
        Test.startTest();
        Map<String, Object> approveResult = HybridWorkScheduleController.processManagerDecision(
            sched.Id, 'Approve', null
        );
        Test.stopTest();
        System.assertEquals(true, approveResult.get('success'));
        System.assertEquals('Approve', approveResult.get('action'));

        sched = [SELECT Approval_Status__c, Is_Active__c FROM Hybrid_Work_Schedule__c WHERE Id = :sched.Id];
        System.assertEquals('Approved', sched.Approval_Status__c);
        System.assertEquals(true, sched.Is_Active__c);

        // Reject schedule
        Hybrid_Work_Schedule__c sched2 = sched.clone(false, true, false, false);
        sched2.Approval_Status__c = 'Pending Manager Approval';
        sched2.Is_Active__c = false;
        insert sched2;

        Test.startTest();
        Map<String, Object> rejectResult = HybridWorkScheduleController.processManagerDecision(
            sched2.Id, 'Reject', 'Not valid reason'
        );
        Test.stopTest();
        System.assertEquals(true, rejectResult.get('success'));

        sched2 = [SELECT Approval_Status__c, Is_Active__c, Rejection_Reason__c FROM Hybrid_Work_Schedule__c WHERE Id = :sched2.Id];
        System.assertEquals('Rejected', sched2.Approval_Status__c);
        System.assertEquals(false, sched2.Is_Active__c);
        System.assertEquals('Not valid reason', sched2.Rejection_Reason__c);
    }

    @IsTest
    static void testCheckActiveScheduleForDate() {
        User manager = createManager();
        User emp = createTestUser('emp3', manager);

        Date today = Date.today();
        Hybrid_Work_Schedule__c sched = new Hybrid_Work_Schedule__c(
            Employee__c = emp.Id,
            Manager__c = manager.Id,
            Schedule_Month__c = today.toStartOfMonth(),
            Start_Date__c = today.toStartOfMonth(),
            End_Date__c = today.toStartOfMonth().addMonths(1).addDays(-1),
            WFH_days__c = 'Monday;Tuesday',
            Office_Days__c = 'Wednesday;Thursday',
            Schedule_Type__c = 'Flexible',
            Reason__c = 'This is a valid reason with more than 20 chars',
            Approval_Status__c = 'Approved',
            Is_Active__c = true,
            Total_WFH_Days__c = 8,
            Total_Office_Days__c = 8
        );
        insert sched;

        Test.startTest();
        Map<String, Object> activeResult = HybridWorkScheduleController.checkActiveScheduleForDate(emp.Id, today.format());
        Test.stopTest();

       // System.assertEquals(true, activeResult.get('hasActiveSchedule'));
       // System.assertNotEquals(null, activeResult.get('scheduleId'));
    }

    @IsTest
    static void testGetEmployeeSchedulesAndPendingApprovals() {
        User manager = createManager();
        User emp = createTestUser('emp4', manager);

        // Insert multiple schedules
        List<Hybrid_Work_Schedule__c> schedList = new List<Hybrid_Work_Schedule__c>();
        for(Integer i=0;i<3;i++){
            schedList.add(new Hybrid_Work_Schedule__c(
                Employee__c = emp.Id,
                Manager__c = manager.Id,
                Schedule_Month__c = Date.today().addMonths(-i),
                Start_Date__c = Date.today().addMonths(-i).toStartOfMonth(),
                End_Date__c = Date.today().addMonths(-i).toStartOfMonth().addMonths(1).addDays(-1),
                WFH_days__c = 'Monday;Tuesday',
                Office_Days__c = 'Wednesday;Thursday',
                Schedule_Type__c = 'Flexible',
                Reason__c = 'This is a valid reason with more than 20 chars',
                Approval_Status__c = 'Pending Manager Approval',
                Is_Active__c = false,
                Total_WFH_Days__c = 8,
                Total_Office_Days__c = 8
            ));
        }
        insert schedList;

        Test.startTest();
        List<Hybrid_Work_Schedule__c> empSchedules = HybridWorkScheduleController.getEmployeeSchedules(emp.Id);
        List<Hybrid_Work_Schedule__c> pendingApprovals = HybridWorkScheduleController.getPendingApprovalsForManager(manager.Id);
        Test.stopTest();

        System.assert(empSchedules.size() > 0);
        System.assert(pendingApprovals.size() > 0);
    }
}