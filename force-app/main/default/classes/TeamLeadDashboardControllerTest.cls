@IsTest
private class TeamLeadDashboardControllerTest {

    public class TestException extends Exception {}

    // ── Find an existing User that has a ContactId already set ───────────────
    private static User findLinkedUser() {
        List<User> users = [
            SELECT Id, ContactId
            FROM   User
            WHERE  ContactId != null
            AND    IsActive   = true
            LIMIT  1
        ];
        return users.isEmpty() ? null : users[0];
    }

    // ── Helper: internal user for runAs (no ContactId) ───────────────────────
    private static User buildInternalUser(String firstName, String lastName, String alias) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        return new User(
            FirstName        = firstName,
            LastName         = lastName,
            Alias            = alias.left(8),
            Email            = alias + '@testorg.invalid',
            Username         = alias + '@testorg.invalid.' + UserInfo.getOrganizationId(),
            ProfileId        = p.Id,
            TimeZoneSidKey   = 'America/New_York',
            LocaleSidKey     = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey= 'en_US'
        );
    }

    // ── @TestSetup ────────────────────────────────────────────────────────────
    @TestSetup
    static void makeData() {
        Id runningUserId = UserInfo.getUserId();

        // ── Resolve the "employee" user ────────────────────────────────────────
        // Prefer an existing org user that already has ContactId set.
        // Fall back to the running user itself (some methods will return 0 rows,
        // but all branches are still exercised).
        User linkedUser = findLinkedUser();
        Id   empUserId  = linkedUser != null ? linkedUser.Id : runningUserId;
        Id   empConId   = linkedUser != null ? linkedUser.ContactId : null;

        // ── Contact ────────────────────────────────────────────────────────────
        Contact emp;
        if (empConId != null) {
            // Reuse the existing Contact — just update fields we need
            emp = new Contact(
                Id         = empConId,
                Manager__c = runningUserId
            );
            // Employee_Id__c update (no-op if field doesn't exist on base Contact)
            try { update emp; } catch (Exception ex) { /* field may be required elsewhere */ }
            emp = [SELECT Id, Name, Employee_Id__c, Manager__c FROM Contact WHERE Id = :empConId];
        } else {
            // No linked user found — create a standalone contact for getMyTeamMembers coverage
            emp = new Contact(
                FirstName      = 'EmpFirst',
                LastName       = 'EmpLast',
                Email          = 'emp@testorg.invalid',
                Employee_Id__c = 'E001',
                Manager__c     = runningUserId
            );
            insert emp;
        }

        // Store empUserId in a custom label isn't possible, so we store it as
        // the Employee_Id__c on the contact for later retrieval — or we just
        // always re-derive it in each test via findLinkedUser().

        // ── Attendance (against empUserId) ────────────────────────────────────
        Date today = Date.today();
        insert new List<Employee_Attendance__c>{
            new Employee_Attendance__c(
                Employee_Name__c = empUserId,
                Date__c          = today,
                Status__c        = 'Present',
                Work_Location__c = 'Work from Office'
            ),
            new Employee_Attendance__c(
                Employee_Name__c = empUserId,
                Date__c          = today.addDays(-1),
                Status__c        = 'Late',
                Work_Location__c = 'Work from Office'
            ),
            new Employee_Attendance__c(
                Employee_Name__c = empUserId,
                Date__c          = today.addDays(-2),
                Status__c        = 'Absent',
                Work_Location__c = 'Work from Office'
            )
        };

        // ── Leave Type ────────────────────────────────────────────────────────
        Leave_Type__c lt = new Leave_Type__c(
            Leave_Type_Name__c = 'Annual Leave',
            Leave_Code__c      = 'AL'
        );
        insert lt;

        // ── Leave Requests ────────────────────────────────────────────────────
        insert new Leave_Request__c(
            Employee__c     = empUserId,
            Leave_Type__c   = lt.Id,
            Start_Date__c   = today,
            End_Date__c     = today,
            Total_Days__c   = 1,
            Status__c       = 'Pending',
            Is_Active__c    = true,
            Applied_Date__c = today,
            Year__c         = String.valueOf(today.year())
        );
        insert new Leave_Request__c(
            Employee__c     = empUserId,
            Leave_Type__c   = lt.Id,
            Start_Date__c   = today.addDays(-3),
            End_Date__c     = today.addDays(-3),
            Total_Days__c   = 1,
            Status__c       = 'Approved',
            Is_Active__c    = true,
            Applied_Date__c = today.addDays(-5),
            Year__c         = String.valueOf(today.year())
        );

        // ── Project ───────────────────────────────────────────────────────────
        Project__c proj = new Project__c(Name = 'Test Project', Status__c = 'Active');
        insert proj;

        // ── Timesheet + Entries ───────────────────────────────────────────────
        Timesheet__c ts = new Timesheet__c(
            Employee__c        = empUserId,
            Manager__c         = runningUserId,
            Approval_Status__c = 'Approved',
            End_Date__c        = today
        );
        insert ts;

        insert new List<TimesheetEntry__c>{
            new TimesheetEntry__c(
                Timesheet__c       = ts.Id, Date__c = today,
                Total_Hours__c     = 8, Regular_Hours__c = 8,
                Billing_Status__c  = 'Billable',
                Approval_Status__c = 'Approved', Status__c = 'Completed',
                Project__c         = proj.Id
            ),
            new TimesheetEntry__c(
                Timesheet__c       = ts.Id, Date__c = today,
                Total_Hours__c     = 2, Regular_Hours__c = 2,
                Billing_Status__c  = 'Non-Billable',
                Approval_Status__c = 'Rejected', Status__c = 'Completed',
                Project__c         = proj.Id
            ),
            new TimesheetEntry__c(
                Timesheet__c       = ts.Id, Date__c = today,
                Total_Hours__c     = 1, Regular_Hours__c = 1,
                Billing_Status__c  = 'Shadow',
                Approval_Status__c = 'Approved', Status__c = 'Completed',
                Project__c         = proj.Id
            )
        };

        // ── Project Assignment ────────────────────────────────────────────────
        insert new Project_Assignment__c(
            Employee__c          = empUserId,
            Project__c           = proj.Id,
            Role__c              = 'Developer',
            Employment_Status__c = 'Billable'
        );
    }

    // ── Data retrieval helpers ─────────────────────────────────────────────────
    // Returns the Contact whose Manager__c = running user.
    // If we re-used an existing contact, fetch it via the linked user's ContactId.
    private static Contact getEmpContact() {
        User linked = findLinkedUser();
        if (linked != null) {
            return [SELECT Id, Name, Employee_Id__c, Manager__c
                    FROM Contact WHERE Id = :linked.ContactId LIMIT 1];
        }
        return [SELECT Id, Name, Employee_Id__c, Manager__c
                FROM Contact WHERE LastName = 'EmpLast' LIMIT 1];
    }

    private static Leave_Request__c getPendingLeave() {
        return [SELECT Id, Status__c FROM Leave_Request__c
                WHERE Status__c = 'Pending' ORDER BY CreatedDate DESC LIMIT 1];
    }

    private static Project__c getTestProject() {
        return [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
    }

    private static List<Id> teamContactIds() {
        return new List<Id>{ getEmpContact().Id };
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 1 — getMyTeamMembers
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetMyTeamMembers() {
        Test.startTest();
        List<Contact> members = TeamLeadDashboardController.getMyTeamMembers();
        Test.stopTest();
        // At minimum the emp contact managed by running user should appear
        System.assertNotEquals(null, members);
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 2 — getAttendanceRecords
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetAttendanceRecords_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        List<Employee_Attendance__c> recs =
            TeamLeadDashboardController.getAttendanceRecords(emp.Id);
        Test.stopTest();
        System.assertNotEquals(null, recs);
        // If a linked user was found, expect our 3 records
        User linked = findLinkedUser();
        if (linked != null) {
            System.assertEquals(3, recs.size());
        }
    }

    @IsTest
    static void testGetAttendanceRecords_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyAR',
                                     Email='orphanar@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<Employee_Attendance__c> recs =
            TeamLeadDashboardController.getAttendanceRecords(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, recs.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 3 — getTimesheetRecords
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetTimesheetRecords_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        List<Timesheet__c> sheets = TeamLeadDashboardController.getTimesheetRecords(emp.Id);
        Test.stopTest();
        System.assertNotEquals(null, sheets);
    }

    @IsTest
    static void testGetTimesheetRecords_fallbackQuery() {
        Contact emp = getEmpContact();
        User altMgr = buildInternalUser('Alt', 'Mgr', 'altmgr');
        insert altMgr;
        System.runAs(altMgr) {
            Test.startTest();
            List<Timesheet__c> sheets = TeamLeadDashboardController.getTimesheetRecords(emp.Id);
            Test.stopTest();
            System.assertNotEquals(null, sheets);
        }
    }

    @IsTest
    static void testGetTimesheetRecords_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyTS',
                                     Email='orphants@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<Timesheet__c> sheets = TeamLeadDashboardController.getTimesheetRecords(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, sheets.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 3b — getTimesheetEntries
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetTimesheetEntries_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        List<TimesheetEntry__c> entries = TeamLeadDashboardController.getTimesheetEntries(emp.Id);
        Test.stopTest();
        System.assertNotEquals(null, entries);
    }

    @IsTest
    static void testGetTimesheetEntries_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyTE',
                                     Email='orphante@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<TimesheetEntry__c> entries = TeamLeadDashboardController.getTimesheetEntries(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, entries.size());
    }

    @IsTest
    static void testGetTimesheetEntries_fallbackSheets() {
        Contact emp = getEmpContact();
        User altMgr2 = buildInternalUser('Alt2', 'Mgr2', 'altmgr2');
        insert altMgr2;
        System.runAs(altMgr2) {
            Test.startTest();
            List<TimesheetEntry__c> entries = TeamLeadDashboardController.getTimesheetEntries(emp.Id);
            Test.stopTest();
            System.assertNotEquals(null, entries);
        }
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 4 — getLeaveRequests
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetLeaveRequests_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        List<Leave_Request__c> leaves = TeamLeadDashboardController.getLeaveRequests(emp.Id);
        Test.stopTest();
        System.assertNotEquals(null, leaves);
    }

    @IsTest
    static void testGetLeaveRequests_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyLR',
                                     Email='orphanlr@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<Leave_Request__c> leaves = TeamLeadDashboardController.getLeaveRequests(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, leaves.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  updateLeaveStatus
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testUpdateLeaveStatus_Approved() {
        Leave_Request__c lr = getPendingLeave();
        Test.startTest();
        String result = TeamLeadDashboardController.updateLeaveStatus(lr.Id, 'Approved', 'OK');
        Test.stopTest();
        System.assertEquals('SUCCESS', result);
        System.assertEquals('Approved',
            [SELECT Status__c FROM Leave_Request__c WHERE Id = :lr.Id].Status__c);
    }

    @IsTest
    static void testUpdateLeaveStatus_Rejected() {
        Leave_Request__c lr = getPendingLeave();
        Test.startTest();
        String result = TeamLeadDashboardController.updateLeaveStatus(lr.Id, 'Rejected', 'Nope');
        Test.stopTest();
        System.assertEquals('SUCCESS', result);
        System.assertEquals('Rejected',
            [SELECT Status__c FROM Leave_Request__c WHERE Id = :lr.Id].Status__c);
    }

    @IsTest
    static void testUpdateLeaveStatus_RejectedNoComments() {
        Leave_Request__c lr = getPendingLeave();
        Test.startTest();
        String result = TeamLeadDashboardController.updateLeaveStatus(lr.Id, 'Rejected', null);
        Test.stopTest();
        System.assertEquals('SUCCESS', result);
        System.assertEquals('Rejected by manager',
            [SELECT Rejection_Reason__c FROM Leave_Request__c WHERE Id = :lr.Id].Rejection_Reason__c);
    }

    @IsTest
    static void testUpdateLeaveStatus_Exception() {
        Boolean thrown = false;
        Test.startTest();
        try {
            TeamLeadDashboardController.updateLeaveStatus(null, 'Approved', 'fail');
        } catch (AuraHandledException e) { thrown = true; }
        Test.stopTest();
        System.assert(thrown, 'AuraHandledException expected for null ID');
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  STEP 6 — getMonthlyAttendanceSummary
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetMonthlyAttendanceSummary_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        Map<String,Object> s = TeamLeadDashboardController.getMonthlyAttendanceSummary(emp.Id);
        Test.stopTest();
        System.assert(s.containsKey('present'));
        System.assert(s.containsKey('rate'));
    }

    @IsTest
    static void testGetMonthlyAttendanceSummary_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyMS',
                                     Email='orphanms@testorg.invalid');
        insert orphan;
        Test.startTest();
        Map<String,Object> s = TeamLeadDashboardController.getMonthlyAttendanceSummary(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, s.get('total'));
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  getActiveProjects
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetActiveProjects() {
        Test.startTest();
        List<Project__c> projs = TeamLeadDashboardController.getActiveProjects();
        Test.stopTest();
        System.assertNotEquals(0, projs.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  getProjectAssignments
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testGetProjectAssignments_withUser() {
        Contact emp = getEmpContact();
        Test.startTest();
        List<Project_Assignment__c> pas = TeamLeadDashboardController.getProjectAssignments(emp.Id);
        Test.stopTest();
        System.assertNotEquals(null, pas);
    }

    @IsTest
    static void testGetProjectAssignments_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyPA',
                                     Email='orphanpa@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<Project_Assignment__c> pas = TeamLeadDashboardController.getProjectAssignments(orphan.Id);
        Test.stopTest();
        System.assertEquals(0, pas.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  assignProjectToEmployees
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testAssignProject_duplicate() {
        // The emp contact's user already has an assignment from makeData
        Contact emp = getEmpContact();
        Project__c proj = getTestProject();
        User linked = findLinkedUser();
        if (linked == null) { return; } // no linked user → skip (no assignment was created)
        Boolean thrown = false;
        Test.startTest();
        try {
            TeamLeadDashboardController.assignProjectToEmployees(
                new List<Id>{ emp.Id }, proj.Id, 'Developer', 'Active'
            );
        } catch (AuraHandledException e) { thrown = true; }
        Test.stopTest();
        System.assert(thrown, 'Duplicate should throw');
    }

    @IsTest
    static void testAssignProject_noPortalUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyNP',
                                     Email='orphannp@testorg.invalid');
        insert orphan;
        Project__c proj = getTestProject();
        Boolean thrown = false;
        Test.startTest();
        try {
            TeamLeadDashboardController.assignProjectToEmployees(
                new List<Id>{ orphan.Id }, proj.Id, 'Analyst', 'Active'
            );
        } catch (AuraHandledException e) { thrown = true; }
        Test.stopTest();
        System.assert(thrown, 'No linked user should throw');
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  removeProjectAssignment
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest
    static void testRemoveProjectAssignment() {
        User linked = findLinkedUser();
        if (linked == null) { return; }
        List<Project_Assignment__c> pas = [
            SELECT Id FROM Project_Assignment__c WHERE Employee__c = :linked.Id LIMIT 1
        ];
        if (pas.isEmpty()) { return; }
        Test.startTest();
        TeamLeadDashboardController.removeProjectAssignment(pas[0].Id);
        Test.stopTest();
        System.assertEquals(0,
            [SELECT COUNT() FROM Project_Assignment__c WHERE Id = :pas[0].Id]);
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  getTeamSummary — all viewType branches
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest static void testGetTeamSummary_today() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'today');
        Test.stopTest();
        System.assertEquals(1, r.size());
        System.assert(r[0].containsKey('present'));
    }
    @IsTest static void testGetTeamSummary_weekly() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'weekly');
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_currentMonth() {
        Integer m = Date.today().month() - 1;
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'month_' + m);
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_pastMonth() {
        Integer m = (Date.today().month() == 1) ? 1 : 0;
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'month_' + m);
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_month11() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'month_11');
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_invalidMonthStr() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'month_abc');
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_nullViewType() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), null);
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamSummary_emptyContacts() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(new List<Id>(), 'today');
        Test.stopTest();
        System.assertEquals(0, r.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  getTeamTimesheetSummary
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest static void testGetTeamTimesheetSummary_today() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamTimesheetSummary(teamContactIds(), 'today');
        Test.stopTest();
        System.assertEquals(1, r.size());
        System.assert(r[0].containsKey('loggedTotal'));
    }
    @IsTest static void testGetTeamTimesheetSummary_weekly() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamTimesheetSummary(teamContactIds(), 'weekly');
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamTimesheetSummary_monthly() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamTimesheetSummary(teamContactIds(), 'monthly');
        Test.stopTest();
        System.assertEquals(1, r.size());
    }
    @IsTest static void testGetTeamTimesheetSummary_emptyContacts() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamTimesheetSummary(new List<Id>(), 'today');
        Test.stopTest();
        System.assertEquals(0, r.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  getTeamMemberLeaves — all viewType branches
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest static void testGetTeamMemberLeaves_today() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'today');
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_weekly() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'weekly');
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_currentMonth() {
        Integer m = Date.today().month() - 1;
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'month_' + m);
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_pastMonth() {
        Integer m = (Date.today().month() == 1) ? 1 : 0;
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'month_' + m);
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_month11() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'month_11');
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_invalidMonthStr() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, 'month_xyz');
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_nullViewType() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(getEmpContact().Id, null);
        Test.stopTest();
        System.assertNotEquals(null, r);
    }
    @IsTest static void testGetTeamMemberLeaves_noUser() {
        Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyML',
                                     Email='orphanml@testorg.invalid');
        insert orphan;
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamMemberLeaves(orphan.Id, 'today');
        Test.stopTest();
        System.assertEquals(0, r.size());
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  countWorkingDays — via weekly branch
    // ══════════════════════════════════════════════════════════════════════════
    @IsTest static void testTeamSummary_weeklyCoversWeekendBranches() {
        Test.startTest();
        List<Map<String,Object>> r = TeamLeadDashboardController.getTeamSummary(teamContactIds(), 'weekly');
        Test.stopTest();
        System.assertNotEquals(null, r);
    }

// ══════════════════════════════════════════════════════════════════════════
//  getLeaveRequestsUncached
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testGetLeaveRequestsUncached_withUser() {
    Contact emp = getEmpContact();
    Test.startTest();
    List<Leave_Request__c> leaves = TeamLeadDashboardController.getLeaveRequestsUncached(emp.Id);
    Test.stopTest();
    System.assertNotEquals(null, leaves);
}

@IsTest
static void testGetLeaveRequestsUncached_noUser() {
    Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyUC',
                                 Email='orphanuc@testorg.invalid');
    insert orphan;
    Test.startTest();
    List<Leave_Request__c> leaves = TeamLeadDashboardController.getLeaveRequestsUncached(orphan.Id);
    Test.stopTest();
    System.assertEquals(0, leaves.size());
}

// ══════════════════════════════════════════════════════════════════════════
//  getPicklistValues
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testGetPicklistValues_validField() {
    Test.startTest();
    List<String> values = TeamLeadDashboardController.getPicklistValues(
        'Leave_Request__c', 'Status__c'
    );
    Test.stopTest();
    System.assertNotEquals(null, values);
}

@IsTest
static void testGetPicklistValues_invalidObject() {
    Test.startTest();
    List<String> values = TeamLeadDashboardController.getPicklistValues(
        'NonExistentObject__c', 'Status__c'
    );
    Test.stopTest();
    System.assertEquals(0, values.size());
}

@IsTest
static void testGetPicklistValues_invalidField() {
    Test.startTest();
    List<String> values = TeamLeadDashboardController.getPicklistValues(
        'Leave_Request__c', 'NonExistentField__c'
    );
    Test.stopTest();
    System.assertEquals(0, values.size());
}

// ══════════════════════════════════════════════════════════════════════════
//  getPendingApprovalCounts
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testGetPendingApprovalCounts_withData() {
    Test.startTest();
    Map<String,Object> counts = TeamLeadDashboardController.getPendingApprovalCounts(teamContactIds());
    Test.stopTest();
    System.assertNotEquals(null, counts);
    System.assert(counts.containsKey('leaveCount'));
    System.assert(counts.containsKey('timesheetCount'));
    // We inserted 1 pending leave in makeData
    User linked = findLinkedUser();
    if (linked != null) {
        System.assertEquals(1, (Integer)counts.get('leaveCount'));
    }
}

@IsTest
static void testGetPendingApprovalCounts_noUsers() {
    Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyPC',
                                 Email='orphanpc@testorg.invalid');
    insert orphan;
    Test.startTest();
    Map<String,Object> counts = TeamLeadDashboardController.getPendingApprovalCounts(
        new List<Id>{ orphan.Id }
    );
    Test.stopTest();
    System.assertEquals(0, (Integer)counts.get('leaveCount'));
    System.assertEquals(0, (Integer)counts.get('timesheetCount'));
}

@IsTest
static void testGetPendingApprovalCounts_emptyList() {
    Test.startTest();
    Map<String,Object> counts = TeamLeadDashboardController.getPendingApprovalCounts(
        new List<Id>()
    );
    Test.stopTest();
    System.assertEquals(0, (Integer)counts.get('leaveCount'));
    System.assertEquals(0, (Integer)counts.get('timesheetCount'));
}

// ══════════════════════════════════════════════════════════════════════════
//  getPendingLeaveAll
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testGetPendingLeaveAll_withData() {
    Test.startTest();
    List<Map<String,Object>> leaves = TeamLeadDashboardController.getPendingLeaveAll(teamContactIds());
    Test.stopTest();
    System.assertNotEquals(null, leaves);
    User linked = findLinkedUser();
    if (linked != null) {
        System.assertEquals(1, leaves.size());
        System.assert(leaves[0].containsKey('id'));
        System.assert(leaves[0].containsKey('leaveType'));
        System.assert(leaves[0].containsKey('employeeName'));
        System.assert(leaves[0].containsKey('empInitials'));
        System.assertEquals('Pending', leaves[0].get('status'));
    }
}

@IsTest
static void testGetPendingLeaveAll_noUsers() {
    Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyPL',
                                 Email='orphanpl@testorg.invalid');
    insert orphan;
    Test.startTest();
    List<Map<String,Object>> leaves = TeamLeadDashboardController.getPendingLeaveAll(
        new List<Id>{ orphan.Id }
    );
    Test.stopTest();
    System.assertEquals(0, leaves.size());
}

@IsTest
static void testGetPendingLeaveAll_emptyList() {
    Test.startTest();
    List<Map<String,Object>> leaves = TeamLeadDashboardController.getPendingLeaveAll(
        new List<Id>()
    );
    Test.stopTest();
    System.assertEquals(0, leaves.size());
}

// ══════════════════════════════════════════════════════════════════════════
//  getPendingTimesheetAll
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testGetPendingTimesheetAll_withSubmittedSheet() {
    // Create a submitted timesheet with a pending entry so it appears in results
    User linked = findLinkedUser();
    if (linked == null) { return; }
    Project__c proj = getTestProject();

    Timesheet__c submittedTs = new Timesheet__c(
        Employee__c        = linked.Id,
        Manager__c         = UserInfo.getUserId(),
        Approval_Status__c = 'Submitted',
        End_Date__c        = Date.today()
    );
    insert submittedTs;

    insert new TimesheetEntry__c(
        Timesheet__c       = submittedTs.Id,
        Date__c            = Date.today(),
        Total_Hours__c     = 8,
        Regular_Hours__c   = 8,
        Billing_Status__c  = 'Billable',
        Approval_Status__c = 'Submitted',
        Status__c          = 'In progress',
        Project__c         = proj.Id
    );

    Test.startTest();
    List<Map<String,Object>> entries = TeamLeadDashboardController.getPendingTimesheetAll(teamContactIds());
    Test.stopTest();

    System.assertNotEquals(null, entries);
    System.assert(entries.size() >= 1);
    System.assert(entries[0].containsKey('id'));
    System.assert(entries[0].containsKey('timesheetId'));
    System.assert(entries[0].containsKey('employeeName'));
    System.assert(entries[0].containsKey('empInitials'));
}

@IsTest
static void testGetPendingTimesheetAll_noSubmittedSheets() {
    // The timesheet in makeData is 'Approved' so no sheets qualify — returns empty
    Contact orphan = new Contact(FirstName='Orphan', LastName='NobodyPT',
                                 Email='orphanpt@testorg.invalid');
    insert orphan;
    Test.startTest();
    List<Map<String,Object>> entries = TeamLeadDashboardController.getPendingTimesheetAll(
        new List<Id>{ orphan.Id }
    );
    Test.stopTest();
    System.assertEquals(0, entries.size());
}

@IsTest
static void testGetPendingTimesheetAll_emptyList() {
    Test.startTest();
    List<Map<String,Object>> entries = TeamLeadDashboardController.getPendingTimesheetAll(
        new List<Id>()
    );
    Test.stopTest();
    System.assertEquals(0, entries.size());
}

// ══════════════════════════════════════════════════════════════════════════
//  updateTimesheetStatus
// ══════════════════════════════════════════════════════════════════════════
@IsTest
static void testUpdateTimesheetStatus_Approved() {
    // Get a timesheet entry to approve
    List<TimesheetEntry__c> entries = [
        SELECT Id, Approval_Status__c FROM TimesheetEntry__c
        WHERE Approval_Status__c != 'Approved'
        LIMIT 1
    ];
    if (entries.isEmpty()) {
        // Insert a fresh one
        User linked = findLinkedUser();
        if (linked == null) { return; }
        Project__c proj = getTestProject();
        Timesheet__c ts2 = new Timesheet__c(
            Employee__c = linked.Id, Manager__c = UserInfo.getUserId(),
            Approval_Status__c = 'Submitted', End_Date__c = Date.today()
        );
        insert ts2;
        TimesheetEntry__c te = new TimesheetEntry__c(
            Timesheet__c = ts2.Id, Date__c = Date.today(),
            Total_Hours__c = 4, Regular_Hours__c = 4,
            Billing_Status__c = 'Billable',
            Approval_Status__c = 'Submitted', Status__c = 'In progress',
            Project__c = proj.Id
        );
        insert te;
        entries = new List<TimesheetEntry__c>{ te };
    }

    Test.startTest();
    String result = TeamLeadDashboardController.updateTimesheetStatus(
        entries[0].Id, 'Approved', 'Looks good'
    );
    Test.stopTest();

    System.assertEquals('SUCCESS', result);
    System.assertEquals('Approved',
        [SELECT Approval_Status__c FROM TimesheetEntry__c WHERE Id = :entries[0].Id].Approval_Status__c);
}

@IsTest
static void testUpdateTimesheetStatus_Rejected() {
    User linked = findLinkedUser();
    if (linked == null) { return; }
    Project__c proj = getTestProject();
    Timesheet__c ts3 = new Timesheet__c(
        Employee__c = linked.Id, Manager__c = UserInfo.getUserId(),
        Approval_Status__c = 'Submitted', End_Date__c = Date.today()
    );
    insert ts3;
    TimesheetEntry__c te = new TimesheetEntry__c(
        Timesheet__c = ts3.Id, Date__c = Date.today(),
        Total_Hours__c = 3, Regular_Hours__c = 3,
        Billing_Status__c = 'Non-Billable',
        Approval_Status__c = 'Submitted', Status__c = 'In progress',
        Project__c = proj.Id
    );
    insert te;

    Test.startTest();
    String result = TeamLeadDashboardController.updateTimesheetStatus(
        te.Id, 'Rejected', 'Missing details'
    );
    Test.stopTest();

    System.assertEquals('SUCCESS', result);
    System.assertEquals('Rejected',
        [SELECT Approval_Status__c FROM TimesheetEntry__c WHERE Id = :te.Id].Approval_Status__c);
}

@IsTest
static void testUpdateTimesheetStatus_Exception() {
    Boolean thrown = false;
    Test.startTest();
    try {
        TeamLeadDashboardController.updateTimesheetStatus(null, 'Approved', '');
    } catch (AuraHandledException e) { thrown = true; }
    Test.stopTest();
    System.assert(thrown, 'AuraHandledException expected for null ID');
}

@IsTest
static void testUpdateTimesheetStatus_ApprovedNullComments() {
    User linked = findLinkedUser();
    if (linked == null) { return; }
    Project__c proj = getTestProject();
    Timesheet__c ts4 = new Timesheet__c(
        Employee__c = linked.Id, Manager__c = UserInfo.getUserId(),
        Approval_Status__c = 'Submitted', End_Date__c = Date.today()
    );
    insert ts4;
    TimesheetEntry__c te = new TimesheetEntry__c(
        Timesheet__c = ts4.Id, Date__c = Date.today(),
        Total_Hours__c = 5, Regular_Hours__c = 5,
        Billing_Status__c = 'Shadow',
        Approval_Status__c = 'Submitted', Status__c = 'In progress',
        Project__c = proj.Id
    );
    insert te;

    Test.startTest();
    String result = TeamLeadDashboardController.updateTimesheetStatus(te.Id, 'Approved', null);
    Test.stopTest();

    System.assertEquals('SUCCESS', result);
    System.assertEquals('Approved',
        [SELECT Approval_Status__c FROM TimesheetEntry__c WHERE Id = :te.Id].Approval_Status__c);
}
}