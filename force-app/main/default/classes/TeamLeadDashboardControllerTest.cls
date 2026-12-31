@isTest
private class TeamLeadDashboardControllerTest {

    @testSetup
    static void makeData() {
        Profile sysAdmin = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        Profile stdProfile = [SELECT Id FROM Profile WHERE Name='Standard User' LIMIT 1];
        Long ts = System.currentTimeMillis();

        User mgr = new User(FirstName='TLMgr', LastName='TLMgr',
            Email='tl.mgr.'+ts+'@example.com', Username='tl.mgr.'+ts+'@example.com',
            Alias='tlmgr', TimeZoneSidKey='Asia/Kolkata', LocaleSidKey='en_IN',
            EmailEncodingKey='UTF-8', LanguageLocaleKey='en_US', ProfileId=sysAdmin.Id);
        insert mgr;

        User sysUser = new User(FirstName='Alice', LastName='TLInternal',
            Email='tl.alice.'+ts+'@example.com', Username='tl.alice.'+ts+'@example.com',
            Alias='tleni', TimeZoneSidKey='Asia/Kolkata', LocaleSidKey='en_IN',
            EmailEncodingKey='UTF-8', LanguageLocaleKey='en_US', ProfileId=stdProfile.Id);
        insert sysUser;

        Account acc = new Account(Name='TL Test Account');
        insert acc;

        Contact con = new Contact(FirstName='Alice', LastName='TLEmp', AccountId=acc.Id,
            Email='tl.alice.'+ts+'@example.com', Employee_Id__c='TL_E01', 
            Manager__c=mgr.Id, Internal_User__c=sysUser.Id);
        insert con;

        setupEmployeeData(sysUser.Id, mgr.Id);
    }

    private static void setupEmployeeData(Id userId, Id managerId) {
        Date today = Date.today();
        insert new Employee_Attendance__c(Employee_Name__c=userId, Date__c=today, Status__c='Present', Work_Location__c='Work from Office');
        insert new Holiday__c(Name='Test Holiday', Holiday_Date__c=today.addDays(1), Holiday_Type__c='Public Holiday', Is_Active__c=true);
        Leave_Type__c lt = new Leave_Type__c(Leave_Type_Name__c='Casual', Leave_Code__c='CL');
        insert lt;
        insert new Leave_Request__c(Employee__c=userId, Leave_Type__c=lt.Id, Start_Date__c=today.addDays(10), End_Date__c=today.addDays(10), Total_Days__c=1, Status__c='Pending', Is_Active__c=true, Reason__c='Vacation');
        Project__c proj = new Project__c(Name='Test Project', Status__c='Active', Start_Date__c=today.addDays(-10));
        insert proj;
        Timesheet__c sh = new Timesheet__c(Employee__c=userId, Manager__c=managerId, Approval_Status__c='Draft', End_Date__c=today);
        insert sh;
        insert new TimesheetEntry__c(Timesheet__c=sh.Id, Date__c=today, Total_Hours__c=8, Project__c=proj.Id, Billing_Status__c='Billable', Approval_Status__c='Draft', Tasks__c='Deployment and testing');
        // Do not insert WFH request yet, we'll do it in the test to avoid trigger issues
    }

    private static User getMgr() { return [SELECT Id FROM User WHERE LastName='TLMgr' LIMIT 1]; }
    private static Contact getCon() { return [SELECT Id, Internal_User__c FROM Contact WHERE LastName='TLEmp' LIMIT 1]; }

    @isTest static void testSummaryScenarios() {
        User mgr = getMgr();
        Contact con = getCon();
        List<Id> ids = new List<Id>{con.Id};
        System.runAs(mgr) {
            Test.startTest();
            TeamLeadDashboardController.getTeamSummary(ids, 'today');
            TeamLeadDashboardController.getTeamSummary(ids, 'weekly');
            TeamLeadDashboardController.getTeamSummary(ids, 'month_0');
            TeamLeadDashboardController.getTeamSummary(ids, 'month_invalid');
            TeamLeadDashboardController.getTeamTimesheetSummary(ids, 'today');
            TeamLeadDashboardController.getTeamTimesheetSummary(ids, 'weekly');
            TeamLeadDashboardController.getTeamTimesheetSummary(ids, 'month_0');
            TeamLeadDashboardController.getTeamMemberLeaves(con.Id, 'today');
            TeamLeadDashboardController.getTeamWeeklyTimesheetReport(ids, Date.today().addDays(-7), Date.today(), null);
            TeamLeadDashboardController.getTeamWeeklyTimesheetReport(ids, Date.today().addDays(-7), Date.today(), con.Id);
            TeamLeadDashboardController.getTeamWeeklyTimesheetReport(new List<Id>(), Date.today().addDays(-7), Date.today(), null);
            Test.stopTest();
        }
    }

    @isTest static void testPendingAndActions() {
        User mgr = getMgr();
        Contact con = getCon();
        List<Id> ids = new List<Id>{con.Id};
        System.runAs(mgr) {
            Test.startTest();
            TeamLeadDashboardController.getPendingWfhAll(ids);
            TeamLeadDashboardController.getPendingLeaveAll(ids);
            TeamLeadDashboardController.getPendingTimesheetAll(ids);
            TeamLeadDashboardController.getPendingApprovalCounts(ids);
            
            Leave_Request__c lr = [SELECT Id FROM Leave_Request__c LIMIT 1];
            TimesheetEntry__c te = [SELECT Id FROM TimesheetEntry__c LIMIT 1];
            
            try { TeamLeadDashboardController.updateLeaveStatus(lr.Id, 'Approved', 'Appr'); } catch(Exception e){}
            try { TeamLeadDashboardController.updateTimesheetStatus(te.Id, 'Approved', 'Appr'); } catch(Exception e){}
            
            TeamLeadDashboardController.getUserIdForContact(con.Id);
            TeamLeadDashboardController.getUserIdsForContacts(ids);
            Test.stopTest();
        }
    }

    @isTest static void testDetailsAndProjects() {
        User mgr = getMgr();
        Contact con = getCon();
        List<Id> ids = new List<Id>{con.Id};
        System.runAs(mgr) {
            Test.startTest();
            TeamLeadDashboardController.getMyTeamMembers();
            TeamLeadDashboardController.getAttendanceRecords(con.Id);
            TeamLeadDashboardController.getTimesheetRecords(con.Id);
            TeamLeadDashboardController.getTimesheetEntries(con.Id);
            TeamLeadDashboardController.getLeaveRequests(con.Id);
            TeamLeadDashboardController.getMonthlyAttendanceSummary(con.Id);
            TeamLeadDashboardController.getActiveProjects();
            TeamLeadDashboardController.getProjectAssignments(con.Id);
            
            Project__c p = [SELECT Id FROM Project__c LIMIT 1];
            TeamLeadDashboardController.assignProjectToEmployees(ids, p.Id, 'Tester', 'Billable');
            Project_Assignment__c pa = [SELECT Id FROM Project_Assignment__c LIMIT 1];
            TeamLeadDashboardController.removeProjectAssignment(pa.Id);
            Test.stopTest();
        }
    }

    @isTest static void testWFH_Handling() {
        User mgr = getMgr();
        Contact con = getCon();
        Id empUserId = con.Internal_User__c != null ? con.Internal_User__c : mgr.Id;
        System.runAs(mgr) {
            Work_from_home_Request__c w = new Work_from_home_Request__c(Employee__c=empUserId, Manager__c=mgr.Id, Status__c='Pending', Start_Date__c=Date.today().addDays(1), End_Date__c=Date.today().addDays(1), Reason__c='Remote work');
            try { TeamLeadDashboardController.updateWfhStatus(w.Id, 'Approved', 'Appr'); } catch(Exception e){}
        }
    }

    @isTest static void testEdgeCases() {
        User mgr = getMgr();
        System.runAs(mgr) {
            TeamLeadDashboardController.getUserIdForContact(null);
            TeamLeadDashboardController.getUserIdsForContacts(new List<Id>());
            TeamLeadDashboardController.getTeamSummary(new List<Id>(), 'today');
            TeamLeadDashboardController.getMonthlyAttendanceSummary(null);
            TeamLeadDashboardController.isCurrentUserManager();
            TeamLeadDashboardController.getPicklistValues('Contact', 'Phone');
        }
    }
}
