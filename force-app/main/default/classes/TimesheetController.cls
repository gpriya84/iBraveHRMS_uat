public without sharing class TimesheetController {

    private static final Set<String> LOCKED_APPROVAL_STATUSES = new Set<String>{
        'Submitted',
        'WH Entry - Requested',
        'Approved',
        'WH Entry - Approved'
    };

    private static void validateEntryMutable(TimesheetEntry__c te, String actionLabel) {
        if (te != null && LOCKED_APPROVAL_STATUSES.contains(te.Approval_Status__c)) {
            throw newAuraException(
                'Cannot ' + actionLabel + ' a timesheet entry with status "' + te.Approval_Status__c +
                '". Only Draft or Rejected entries can be modified.'
            );
        }
    }

    public static AuraHandledException newAuraException(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    /* =====================================================================================
       1.  GET PROJECTS ASSIGNED TO LOGGED-IN USER
    ===================================================================================== */
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getProjects() {

        List<Project_Assignment__c> assignments = [
            SELECT Project__c, Project__r.Name, Employment_Status__c
            FROM Project_Assignment__c
            WHERE Employee__c = :UserInfo.getUserId()
                  AND Project__c != null
        ];

        Map<Id, String> employmentMap = new Map<Id, String>();
        Set<Id> projectIds = new Set<Id>();

        for (Project_Assignment__c pa : assignments) {
            employmentMap.put(pa.Project__c, pa.Employment_Status__c);
            projectIds.add(pa.Project__c);
        }

        List<Map<String, String>> projectList = new List<Map<String, String>>();

        if (!projectIds.isEmpty()) {
            for (Project__c p : [
                SELECT Id, Name
                FROM Project__c
                WHERE Id IN :projectIds AND Status__c = 'Active'
            ]) {
                Map<String, String> opt = new Map<String, String>();
                opt.put('label', p.Name);
                opt.put('value', p.Id);
                opt.put('employmentStatus', employmentMap.get(p.Id));
                projectList.add(opt);
            }
        }

        return projectList;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getAllActiveProjects() {
        List<Map<String, String>> projectList = new List<Map<String, String>>();
        for (Project__c p : [
            SELECT Id, Name
            FROM Project__c
            WHERE Status__c = 'Active'
            ORDER BY Name ASC
        ]) {
            Map<String, String> opt = new Map<String, String>();
            opt.put('label', p.Name);
            opt.put('value', p.Id);
            projectList.add(opt);
        }
        return projectList;
    }

    /* =====================================================================================
       2.  GET ALL TIMESHEET ENTRIES FOR LOGGED-IN USER
    ===================================================================================== */
    @AuraEnabled(cacheable=true)
    public static List<TimesheetEntry__c> getEntries() {
        return [
            SELECT Id, Date__c, Project__c, Project__r.Name,
                   Related_Project__c, Related_Project__r.Name,
                   Start_Time__c, End_Time__c, Tasks__c,
                   Regular_Hours__c, Overtime_Hours__c, Total_Hours__c,
                   Status__c, Billing_Status__c,
                   Approval_Status__c, Timesheet__c, Timesheet__r.Employee__c
            FROM TimesheetEntry__c
            WHERE Timesheet__r.Employee__c = :UserInfo.getUserId()
            ORDER BY Date__c DESC
        ];
    }

    /* =====================================================================================
       3.  GET CURRENT WEEK TOTAL HOURS FOR LOGGED-IN USER
           Called by navigation.js to populate the "Hours This Week" metric card.
    ===================================================================================== */
    @AuraEnabled(cacheable=true)
    public static Decimal getCurrentWeekTotalHours() {
        Date today     = Date.today();
        Date weekStart = today.toStartOfWeek();      // Monday of current week
        Date weekEnd   = weekStart.addDays(6);       // Sunday

        AggregateResult[] agg = [
            SELECT SUM(Total_Hours__c) totalHrs
            FROM TimesheetEntry__c
            WHERE Date__c                       >= :weekStart
            AND   Date__c                       <= :weekEnd
            AND   Timesheet__r.Employee__c       = :UserInfo.getUserId()
        ];

        Object raw = agg[0].get('totalHrs');
        return raw != null ? (Decimal) raw : 0;
    }

@AuraEnabled(cacheable=true)
public static List<String> getStatusPicklistValues() {
    Schema.DescribeFieldResult fieldResult = TimesheetEntry__c.Status__c.getDescribe();
    List<Schema.PicklistEntry> ple = fieldResult.getPicklistValues();

    List<String> statuses = new List<String>();
    for (Schema.PicklistEntry pe : ple) {
        statuses.add(pe.getValue());
    }
    return statuses;
}
private static Id getManagerForUser(Id userId) {

    User u = [
        SELECT Id, ManagerId
        FROM User
        WHERE Id = :userId
        LIMIT 1
    ];

    // Directly use User.ManagerId
    Id mgr = u.ManagerId;

    // Fallback (optional but recommended)
    if (mgr == null) {
        if (Test.isRunningTest()) {
            mgr = [SELECT Id FROM User WHERE IsActive = true LIMIT 1].Id;
        } else {
            // Default HR Manager user ID
            mgr = '005e1000000ypJAAQ'; 
        }
    }

    System.debug('FINAL MANAGER SELECTED = ' + mgr);
    return mgr;
}

Public static Timesheet__c getOrCreateWeeklyTimesheet(Date entryDate, Id userId) {

    Integer weekNumber = getWeekNumber(entryDate);
    Integer year = entryDate.year();

    // Check if Timesheet exists
    List<Timesheet__c> sheets = [
        SELECT Id, Manager__c
        FROM Timesheet__c
        WHERE Employee__c = :userId
          AND Week_Number__c = :weekNumber
          AND Week_Year__c = :year
        LIMIT 1
    ];
    // ⭐ FIX: UPDATE MANAGER IF NULL
    // -------------------------
    if (!sheets.isEmpty()) {

        Timesheet__c existing = sheets[0];

        if (existing.Manager__c == null) {
            existing.Manager__c = getManagerForUser(userId);
            update existing;
        }

        return existing;
    }
   
    // -----------------------------
    // Create Timesheet
    // -----------------------------
Id ManagerId = getManagerForUser(userId);
    Timesheet__c ts = new Timesheet__c(
        //Name       = 'TS-' + weekNumber + '-' + year,
        Employee__c = userId,
        Manager__c  = ManagerId,
        Week_Number__c = weekNumber,
        Week_Year__c   = year,
        Approval_Status__c = 'Draft'
    );
System.debug('Assigning Manager__c to: ' + ManagerId);
    insert ts;
    return ts;
}


    /* =====================================================================================
       4. CREATE SINGLE TIMESHEET ENTRY
    ===================================================================================== */
    @AuraEnabled
    public static Id createTimesheetEntry(Map<String, Object> fields) {

        Date entryDate = Date.valueOf((String)fields.get('Date__c'));
        Timesheet__c ts = getOrCreateWeeklyTimesheet(entryDate, UserInfo.getUserId());

        TimesheetEntry__c te = new TimesheetEntry__c();
        te.Timesheet__c = ts.Id;

        for (String key : fields.keySet()) {
            Object val = fields.get(key);

            if (val == null) continue;

            if (key == 'Date__c') {
                te.Date__c = entryDate;
            }
            else if (key == 'Start_Time__c' || key == 'End_Time__c') {
                String t = (String)val;
                if (t != null && t.contains(':')) {
                    List<String> parts = t.split(':');
                    te.put(key, Time.newInstance(Integer.valueOf(parts[0]), Integer.valueOf(parts[1]), 0, 0));
                } else {
                    te.put(key, null);
                }
            }
            else if (key != 'Id' && key != 'Timesheet__c') {
                te.put(key, val);
            }
        }

        Set<Date> holidayDates = getActiveHolidayDates(entryDate, entryDate);
        Boolean isWH = isWeekendOrHolidayDate(entryDate, holidayDates);
        if (isWH) {
            te.Approval_Status__c = 'WH Entry - Requested';
            te.Approval_Token_WH__c = generateWHToken();
            te.Token_Expiry_WH__c = DateTime.now().addDays(100);
        } else if (te.Approval_Status__c == null) {
            te.Approval_Status__c = 'Draft';
        }

        // Enforce Approved/Pending Full-Day & Half-Day (max 5 hrs) leave restrictions server-side
        validateLeaveRestrictions(UserInfo.getUserId(), new List<TimesheetEntry__c>{ te }, null);

        // Billing Status Auto Lookup
        if (te.Billing_Status__c == null && te.Project__c != null) {
            List<Project_Assignment__c> pa = [
                SELECT Employment_Status__c
                FROM Project_Assignment__c
                WHERE Employee__c = :UserInfo.getUserId()
                AND Project__c = :te.Project__c
                LIMIT 1
            ];
            if (!pa.isEmpty()) {
                te.Billing_Status__c = pa[0].Employment_Status__c;
            }
        }

        insert te;
        if (isWH) {
            TimesheetApprovalService.sendBatchWHEntryApprovalEmail(new List<Id>{ te.Id });
        }
        return te.Id;
    }

// Fetch allowed picklist values (cache on static if needed)
public static Set<String> getValidBillingStatuses() {
    Set<String> valid = new Set<String>();
    for (Schema.PicklistEntry pe : TimesheetEntry__c.Billing_Status__c.getDescribe().getPicklistValues()) {
        valid.add(pe.getValue());
    }
    return valid;
}
    @AuraEnabled
    public static List<Id> createMultipleTimesheetEntries(List<Map<String, Object>> rows) {
        return createMultipleTimesheetEntriesWithUser(rows, UserInfo.getUserId());
    }

    public static List<Id> createMultipleTimesheetEntriesWithUser(List<Map<String, Object>> rows, Id userId) {
        try {
            if (rows == null || rows.isEmpty()) {
                throw newAuraException('No entries provided.');
            }
            System.debug('rows for user ' + userId + ': ' + rows);
            System.debug('rows'+rows);
            // Id userId = UserInfo.getUserId();

        // 1) Collect distinct week/year keys and project ids
        Set<Integer> years = new Set<Integer>();
        Set<Integer> weeks = new Set<Integer>();
        Set<Id> projectIds = new Set<Id>();
        Map<String, Date> keyToSampleDate = new Map<String, Date>();
        Set<String> keys = new Set<String>();

        for (Map<String, Object> r : rows) {
            if (!r.containsKey('Date__c') || r.get('Date__c') == null) {
                throw newAuraException('Each row must include Date__c.');
            }
            Date entryDate;
            try {
                entryDate = Date.valueOf((String) r.get('Date__c'));
            } catch (Exception ex) {
                throw newAuraException('Invalid date format in one of the rows: ' + r.get('Date__c'));
            }

            Integer wk = getWeekNumber(entryDate);
            Integer yr = entryDate.year();
            weeks.add(wk);
            years.add(yr);

            String key = String.valueOf(wk) + '#' + String.valueOf(yr);
            keys.add(key);
            // remember a sample date for this key (used if needed)
            if (!keyToSampleDate.containsKey(key)) keyToSampleDate.put(key, entryDate);

            if (r.containsKey('Project__c') && r.get('Project__c') != null) {
                projectIds.add((Id) r.get('Project__c'));
            }
        }

        // 2) Query existing Timesheet__c for this user for these years (filter then match)
        Map<String, Timesheet__c> timesheetByKey = new Map<String, Timesheet__c>();

        if (!years.isEmpty()) {
            List<Timesheet__c> existingSheets = [
                SELECT Id, Week_Number__c, Week_Year__c
                FROM Timesheet__c
                WHERE Employee__c = :userId
                AND Week_Year__c IN :years
                // we didn't filter by weekNumbers in SOQL because cross-year combinations may vary;
            ];

            for (Timesheet__c s : existingSheets) {
                String k = String.valueOf(s.Week_Number__c) + '#' + String.valueOf(s.Week_Year__c);
                if (keys.contains(k)) timesheetByKey.put(k, s);
            }
        }

        // 3) Create missing Timesheet__c records in bulk
        List<Timesheet__c> toInsertSheets = new List<Timesheet__c>();

        for (String key : keys) {
            if (!timesheetByKey.containsKey(key)) {
                List<String> parts = key.split('#');
                Integer wk = Integer.valueOf(parts[0]);
                Integer yr = Integer.valueOf(parts[1]);
Id ManagerId = getManagerForUser(userId);

                // Fetch manager once (we will fetch it after preparing the list)
                Timesheet__c ts = new Timesheet__c(
                    Employee__c = userId, Manager__c  = ManagerId,
                    Week_Number__c = wk,
                    Week_Year__c = yr,
                    Approval_Status__c = 'Draft'
                );
                toInsertSheets.add(ts);
            }
        }

        if (!toInsertSheets.isEmpty()) {
            
            insert toInsertSheets;

            // add to map
            for (Timesheet__c s : toInsertSheets) {
                String k = String.valueOf(s.Week_Number__c) + '#' + String.valueOf(s.Week_Year__c);
                timesheetByKey.put(k, s);
            }
        }

        // 4) Query Project Assignments in bulk to populate Billing_Status__c
        Map<Id, Project_Assignment__c> paByProject = new Map<Id, Project_Assignment__c>();
        if (!projectIds.isEmpty()) {
            for (Project_Assignment__c pa : [
                SELECT Project__c, Employment_Status__c
                FROM Project_Assignment__c
                WHERE Employee__c = :userId
                  AND Project__c IN :projectIds
            ]) {
                paByProject.put(pa.Project__c, pa);
            }
        }

        // 5) Build TimesheetEntry__c records (auto-tag Weekend / Holiday entries as WH Entry - Requested)
        Date minEntryDt = null;
        Date maxEntryDt = null;
        for (Map<String, Object> r : rows) {
            Date ed = Date.valueOf((String) r.get('Date__c'));
            if (minEntryDt == null || ed < minEntryDt) minEntryDt = ed;
            if (maxEntryDt == null || ed > maxEntryDt) maxEntryDt = ed;
        }
        Set<Date> batchHolidayDates = (minEntryDt != null && maxEntryDt != null)
            ? getActiveHolidayDates(minEntryDt, maxEntryDt)
            : new Set<Date>();
        String sharedWhToken = generateWHToken();
        Datetime sharedWhExpiry = DateTime.now().addDays(100);

        List<TimesheetEntry__c> toInsertEntries = new List<TimesheetEntry__c>();

        for (Map<String, Object> r : rows) {
            Date entryDate = Date.valueOf((String) r.get('Date__c'));
            Integer wk = getWeekNumber(entryDate);
            Integer yr = entryDate.year();
            String key = String.valueOf(wk) + '#' + String.valueOf(yr);

            Timesheet__c parent = timesheetByKey.get(key);
            if (parent == null) {
                throw newAuraException('Internal error: missing timesheet for week ' + wk + ' year ' + yr);
            }

            TimesheetEntry__c te = new TimesheetEntry__c();
            te.Timesheet__c = parent.Id;
            te.Date__c = entryDate;

            // map other fields
            for (String keyName : r.keySet()) {
                if (r.get(keyName) == null) continue;
                if (keyName == 'Date__c' || keyName == 'Id' || keyName == 'Timesheet__c') continue;

                if (keyName == 'Start_Time__c' || keyName == 'End_Time__c') {
                    String t = (String) r.get(keyName);
                    List<String> parts = t.split(':');
                    if (parts.size() >= 2) {
                        te.put(keyName, Time.newInstance(Integer.valueOf(parts[0]), Integer.valueOf(parts[1]), 0, 0));
                    }
                } else {
                    te.put(keyName, r.get(keyName));
                }
            }

            Boolean isWHRow = isWeekendOrHolidayDate(entryDate, batchHolidayDates);
            if (isWHRow) {
                te.Approval_Status__c = 'WH Entry - Requested';
                te.Approval_Token_WH__c = sharedWhToken;
                te.Token_Expiry_WH__c = sharedWhExpiry;
            } else if (te.Approval_Status__c == null) {
                te.Approval_Status__c = 'Draft';
            }

            // Billing Status Auto Lookup
            if (te.Billing_Status__c == null && te.Project__c != null && paByProject.containsKey(te.Project__c)) {
                te.Billing_Status__c = paByProject.get(te.Project__c).Employment_Status__c;
            }

            Set<String> validStatuses = getValidBillingStatuses();
            if (te.Billing_Status__c != null && !validStatuses.contains(te.Billing_Status__c)) {
                te.Billing_Status__c = null; // or set a fallback/default
            }
          
            toInsertEntries.add(te);
        }

        if (toInsertEntries.isEmpty()) {
            throw newAuraException('No valid entries to insert.');
        }

        // Enforce Approved/Pending Full-Day & Half-Day (max 5 hrs) leave restrictions server-side (bulk across batch)
        validateLeaveRestrictions(userId, toInsertEntries, null);

        // 6) Insert entries in bulk
        insert toInsertEntries;

        // 7) Send batch Weekend/Holiday pre-approval email if any WH entries were created
        List<Id> whEntryIds = new List<Id>();
        List<Id> ids = new List<Id>();
        for (TimesheetEntry__c t : toInsertEntries) {
            ids.add(t.Id);
            if (t.Approval_Status__c == 'WH Entry - Requested') {
                whEntryIds.add(t.Id);
            }
        }
        if (!whEntryIds.isEmpty()) {
            TimesheetApprovalService.sendBatchWHEntryApprovalEmail(whEntryIds);
        }

        return ids;
    } catch (AuraHandledException e) {
        throw e;
    } catch (Exception e) {
        throw newAuraException('Failed to create timesheet entries: ' + e.getMessage());
    }
}

    /* =====================================================================================
       5. UPDATE TIMESHEET ENTRY
    ===================================================================================== */
    @AuraEnabled
    public static Id updateTimesheetEntry(Map<String, Object> fields) {
		System.debug('fields'+fields);
      Id entryId = (Id) fields.get('Id');

TimesheetEntry__c te = [
    SELECT Id, Date__c, Project__c, Approval_Status__c, Billing_Status__c, Status__c,
           Total_Hours__c, Regular_Hours__c, Start_Time__c, End_Time__c, Timesheet__r.Employee__c
    FROM TimesheetEntry__c
    WHERE Id = :entryId
];
        validateEntryMutable(te, 'edit');


        for (String key : fields.keySet()) {
            if (key == 'Id' || key == 'Timesheet__c' || key == 'Approval_Status__c') continue;

            if (key == 'Date__c') {
                te.Date__c = Date.valueOf((String)fields.get(key));
            }
            else if (key == 'Start_Time__c' || key == 'End_Time__c') {
                String t = (String)fields.get(key);
                if (t != null && t.contains(':')) {
                    List<String> parts = t.split(':');
                    te.put(key, Time.newInstance(Integer.valueOf(parts[0]), Integer.valueOf(parts[1]), 0, 0));
                } else {
                    te.put(key, null);
                }
            }
            else {
                te.put(key, fields.get(key));
            }
        }

        // Enforce Approved/Pending Full-Day & Half-Day (max 5 hrs) leave restrictions server-side (exclude current entry)
        Id empId = (te.Timesheet__r != null && te.Timesheet__r.Employee__c != null)
            ? te.Timesheet__r.Employee__c
            : UserInfo.getUserId();
        validateLeaveRestrictions(empId, new List<TimesheetEntry__c>{ te }, new Set<Id>{ te.Id });

        update te;
        return te.Id;
    }


    /* =====================================================================================
       6. DELETE ENTRY
    ===================================================================================== */
    @AuraEnabled
    public static Id deleteTimesheetEntry(Id entryId) {
        if (entryId == null) {
            throw newAuraException('Entry Id is required.');
        }
        List<TimesheetEntry__c> rows = [
            SELECT Id, Approval_Status__c
            FROM TimesheetEntry__c
            WHERE Id = :entryId
            LIMIT 1
        ];
        if (rows.isEmpty()) {
            throw newAuraException('Timesheet entry not found.');
        }
        validateEntryMutable(rows[0], 'delete');
        delete rows[0];
        return entryId;
    }


    /* =====================================================================================
       7. GET WEEKLY ENTRIES (Mon–Sun so weekend entries are visible & submittable)
    ===================================================================================== */
    @AuraEnabled(cacheable=true)
    public static List<TimesheetEntry__c> getEntriesForWeek(Integer weekNumber, Integer year) {

        Date weekStart = getWeekStartDate(weekNumber, year);
        Date weekEnd = weekStart.addDays(6);

        return [
            SELECT Id, Date__c, Project__c, Project__r.Name,
                   Related_Project__c, Related_Project__r.Name,
                   Start_Time__c, End_Time__c, Tasks__c,
                   Regular_Hours__c, Overtime_Hours__c, Total_Hours__c,
                   Billing_Status__c, Approval_Status__c,Status__c,
                   Timesheet__c
            FROM TimesheetEntry__c
            WHERE Timesheet__r.Employee__c = :UserInfo.getUserId()
              AND Date__c >= :weekStart
              AND Date__c <= :weekEnd
            ORDER BY Date__c
        ];
    }


    /* =====================================================================================
       8. ISO WEEK START DATE (MONDAY)
    ===================================================================================== */
    public static Date getWeekStartDate(Integer weekNumber, Integer year) {

        Date jan4 = Date.newInstance(year, 1, 4);
        DateTime jan4DT = DateTime.newInstance(year, 1, 4, 0, 0, 0);

        Integer dowJan4 = Integer.valueOf(jan4DT.format('u')); // 1 = Monday
        Date week1Monday = jan4.addDays(1 - dowJan4);

        return week1Monday.addDays((weekNumber - 1) * 7);
    }


    /* =====================================================================================
       9. GET WEEK NUMBER FROM DATE (ISO)
    ===================================================================================== */
    public static Integer getWeekNumber(Date d) {

        DateTime dt = DateTime.newInstance(d.year(), d.month(), d.day(), 0, 0, 0);
        Integer dowToday = Integer.valueOf(dt.format('u'));

        Date mondayThisWeek = d.addDays(1 - dowToday);

        Date jan4 = Date.newInstance(d.year(), 1, 4);
        DateTime jan4DT = DateTime.newInstance(d.year(), 1, 4, 0, 0, 0);

        Integer dowJan4 = Integer.valueOf(jan4DT.format('u'));
        Date week1Monday = jan4.addDays(1 - dowJan4);

        Integer diff = week1Monday.daysBetween(mondayThisWeek);

        return (diff / 7) + 1;
    }


    /* =====================================================================================
       10. EXPECTED WEEKLY HOURS (Holidays + Leave)
    ===================================================================================== */
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getWeeklyHoursStatus(Integer weekNumber, Integer year) {

        Id userId = UserInfo.getUserId();
        Date weekStart = getWeekStartDate(weekNumber, year);
        Date weekEnd = weekStart.addDays(4);

        Decimal expectedHours = getExpectedWeeklyHours(userId, weekNumber, year);
        Decimal actualHours = 0;

        for (TimesheetEntry__c e : [
            SELECT Total_Hours__c
            FROM TimesheetEntry__c
            WHERE Timesheet__r.Employee__c = :userId
            AND Date__c >= :weekStart
            AND Date__c <= :weekEnd
        ]) {
            actualHours += (e.Total_Hours__c != null ? e.Total_Hours__c : 0);
        }

        Map<String, Object> result = new Map<String, Object>();
        result.put('expectedHours', expectedHours);
        result.put('actualHours', actualHours);
        result.put('pendingHours', expectedHours - actualHours);
        result.put('isComplete', actualHours >= expectedHours);

        return result;
    }


    /* =====================================================================================
       11. EXPECTED HOURS WITH HOLIDAYS + LEAVE
    ===================================================================================== */
    public static Decimal getExpectedWeeklyHours(Id userId, Integer weekNumber, Integer year) {

        Date weekStart = getWeekStartDate(weekNumber, year);
        Date weekEnd = weekStart.addDays(4);

        Decimal expected = 40; // Mon–Fri, 8 hours each

        // Holidays
        Integer holidayCount = [
            SELECT COUNT()
            FROM Holiday__c
            WHERE Is_Active__c = true
              AND Holiday_Date__c >= :weekStart
              AND Holiday_Date__c <= :weekEnd
        ];
        expected -= (holidayCount * 8);

        // Leave
        List<Leave_Request__c> leaves = [
            SELECT Start_Date__c, End_Date__c, Is_Half_Day__c
            FROM Leave_Request__c
            WHERE Employee__c = :userId
              AND Status__c = 'Approved'
              AND End_Date__c >= :weekStart
              AND Start_Date__c <= :weekEnd
        ];

        for (Leave_Request__c lv : leaves) {

            Date s = lv.Start_Date__c < weekStart ? weekStart : lv.Start_Date__c;
            Date e = lv.End_Date__c > weekEnd   ? weekEnd   : lv.End_Date__c;

            if (lv.Is_Half_Day__c) {
                expected -= 4;
            }
            else {
                expected -= ((e.daysBetween(s) + 1) * 8);
            }
        }

        return (expected < 0 ? 0 : expected);
    }
// ------- Submit Weekly Entries for Approval -------
    @AuraEnabled
 
public static Map<String, Object> submitWeeklyEntriesForApprovalold(Integer weekNumber, Integer year) {
        
 try {
            // Get all entries for the specified week
            List<TimesheetEntry__c> weekEntries = getEntriesForWeek(weekNumber, year);
            
            if (weekEntries.isEmpty()) {
                throw newAuraException('No timesheet entries found for the selected week.');
            }

            // Separate entries by submission status
            List<TimesheetEntry__c> toSubmit = new List<TimesheetEntry__c>();
            
            for (TimesheetEntry__c entry : weekEntries) {
                if (entry.Approval_Status__c != 'Submitted' && entry.Approval_Status__c != 'Approved') {
                    toSubmit.add(entry);
                }
            }

            if (toSubmit.isEmpty()) {
                throw newAuraException('All entries are already submitted or approved.');
            }

            // Update all entries to Submitted status
            for (TimesheetEntry__c entry : toSubmit) {
                entry.Approval_Status__c = 'Submitted';
				entry.Submitted_Date__c = DateTime.now();
            }
            update toSubmit;

            // Submit each entry for approval process (if configured)
            List<Id> submittedIds = new List<Id>();
            List<String> errors = new List<String>();
            
           
			// Get the weekly timesheet record for this user/week

Timesheet__c sheet = [SELECT Id, Approval_Status__c,Manager__c FROM Timesheet__c
    WHERE Employee__c = :UserInfo.getUserId()
      AND Week_Number__c = :weekNumber
      AND Week_Year__c = :year
    LIMIT 1
];
// Set parent status to "Submitted"
sheet.Approval_Status__c = 'Submitted';
update sheet;
 
  // Build response
            Map<String, Object> response = new Map<String, Object>();
            response.put('success', true);
            response.put('statusUpdated', toSubmit.size());
            response.put('approvalSubmitted', submittedIds.size());
            
            String message = toSubmit.size() + ' entries marked as Submitted';
            if (submittedIds.size() > 0) {
                message += ' (' + submittedIds.size() + ' submitted to approval process)';
            }
            response.put('message', message);
            
            return response;

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw newAuraException(e.getMessage());
        }

    }
    
@AuraEnabled
public static Map<String, Object> submitWeeklyEntriesForApproval(Integer weekNumber, Integer year) {
    try {
        // Call the new approval service that handles email notifications
        return TimesheetApprovalService.sendApprovalRequestToManager(weekNumber, year);
    } catch (AuraHandledException e) {
        throw e;
    } catch (Exception e) {
        throw newAuraException(e.getMessage());
    }
}
// ------- Check Weekly Submission Status -------
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> checkWeeklySubmissionStatus(Integer weekNumber, Integer year) {
        List<TimesheetEntry__c> entries = getEntriesForWeek(weekNumber, year);
        
        Boolean allSubmitted = true;
        Boolean anySubmitted = false;
        Boolean canSubmit = false;

        if (entries.isEmpty()) {
            canSubmit = false;
        } else {
            for (TimesheetEntry__c entry : entries) {
                String st = entry.Approval_Status__c;
                if (st == 'Submitted' || st == 'Approved' || st == 'WH Entry - Approved' || st == 'WH Entry - Requested') {
                    anySubmitted = true;
                }
                
                // Can submit if there is at least one Draft or Rejected entry (including stuck weekend drafts)
                if (st == 'Draft' || st == 'Rejected' || st == null) {
                    canSubmit = true;
                }
                
                if (st != 'Submitted' && st != 'Approved' && st != 'WH Entry - Approved') {
                    allSubmitted = false;
                }
            }
        }

        Map<String, Object> status = new Map<String, Object>();
        status.put('hasEntries', !entries.isEmpty());
        status.put('canSubmit', canSubmit);
        status.put('allSubmitted', allSubmitted);    
        status.put('entryCount', entries.size());

        return status;
    }   
@AuraEnabled(cacheable=false)
public static Map<String, Object> getMonthlyBillingBreakdown() {
    Id userId = UserInfo.getUserId();
    Date today = Date.today();
    
    // 1. Current Month Period
    Date curMonthStart = Date.newInstance(today.year(), today.month(), 1);
    
    // 2. Last Month Period
    Date lastMonthStart = curMonthStart.addMonths(-1);
    Date lastMonthEnd   = curMonthStart.addDays(-1);

    // Get Month Names
    String curMonthName = Datetime.newInstance(curMonthStart, Time.newInstance(0, 0, 0, 0)).format('MMMM');
    String lastMonthName = Datetime.newInstance(lastMonthStart, Time.newInstance(0, 0, 0, 0)).format('MMMM');

    // --- Helper for calculating productivity for a range ---
    Map<String, Object> currentStats = calculateStatsForPeriod(userId, curMonthStart, today, true);
    Map<String, Object> lastMonthStats = calculateStatsForPeriod(userId, lastMonthStart, lastMonthEnd, false);

    Map<String, Object> result = new Map<String, Object>();
    
    // Map Current Month Data
    result.put('currentMonthName', curMonthName);
    result.put('productivityPct', currentStats.get('productivityPct'));
    result.put('billablePct', currentStats.get('billablePct'));
    result.put('nonBillablePct', currentStats.get('nonBillablePct'));
    result.put('shadowPct', currentStats.get('shadowPct'));
    result.put('totalHours', currentStats.get('totalHours'));
    
    // Map Last Month Data
    result.put('lastMonthName', lastMonthName);
    result.put('lastMonthProductivityPct', lastMonthStats.get('productivityPct'));
    result.put('lastMonthBillablePct', lastMonthStats.get('billablePct'));
    result.put('lastMonthNonBillablePct', lastMonthStats.get('nonBillablePct'));
    result.put('lastMonthShadowPct', lastMonthStats.get('shadowPct'));
    result.put('lastMonthPendingHours', lastMonthStats.get('pendingHours'));
    result.put('lastMonthTotalHours', lastMonthStats.get('totalHours'));

    return result;
}

private static Map<String, Object> calculateStatsForPeriod(Id userId, Date start, Date endD, Boolean isCurrentMonth) {
    // Collect all entries for the period
    List<TimesheetEntry__c> entries = [
        SELECT Total_Hours__c, Billing_Status__c, Approval_Status__c
        FROM TimesheetEntry__c
        WHERE Timesheet__r.Employee__c = :userId
        AND Date__c >= :start
        AND Date__c <= :endD
    ];

    Decimal billableApproved = 0;
    Decimal nonBillableApproved = 0;
    Decimal shadowApproved = 0;
    Decimal pendingSubmitted = 0;
    Decimal totalLogged = 0;

    for (TimesheetEntry__c te : entries) {
        Decimal hrs = te.Total_Hours__c != null ? te.Total_Hours__c : 0;
        totalLogged += hrs;

        if (te.Approval_Status__c == 'Approved') {
            if (te.Billing_Status__c == 'Billable') billableApproved += hrs;
            else if (te.Billing_Status__c == 'Non-Billable') nonBillableApproved += hrs;
            else if (te.Billing_Status__c == 'Shadow') shadowApproved += hrs;
        } else if (te.Approval_Status__c == 'Submitted') {
            pendingSubmitted += hrs;
        }
    }

    Decimal totalApproved = billableApproved + nonBillableApproved + shadowApproved;

    // --- Target Hours Calculation (remains same) ---
    Integer totalWeekdays = 0;
    for (Date d = start; d <= endD; d = d.addDays(1)) {
        Integer dayNum = Integer.valueOf(Datetime.newInstance(d, Time.newInstance(0, 0, 0, 0)).format('u'));
        if (dayNum >= 1 && dayNum <= 5) totalWeekdays++;
    }

    List<Holiday__c> holidays = [SELECT Holiday_Date__c FROM Holiday__c 
                                WHERE Holiday_Date__c >= :start AND Holiday_Date__c <= :endD];
    for (Holiday__c h : holidays) {
        Integer dayNum = Integer.valueOf(Datetime.newInstance(h.Holiday_Date__c, Time.newInstance(0, 0, 0, 0)).format('u'));
        if (dayNum >= 1 && dayNum <= 5) totalWeekdays--;
    }

    List<Leave_Request__c> leaves = [SELECT Start_Date__c, End_Date__c, Is_Half_Day__c 
                                    FROM Leave_Request__c 
                                    WHERE Employee__c = :userId AND Status__c IN ('Approved', 'Pending')
                                    AND ((Start_Date__c >= :start AND Start_Date__c <= :endD)
                                         OR (End_Date__c >= :start AND End_Date__c <= :endD))];
    Decimal leaveWeekdayDays = 0;
    for (Leave_Request__c lr : leaves) {
        Date s = lr.Start_Date__c < start ? start : lr.Start_Date__c;
        Date e = lr.End_Date__c > endD ? endD : lr.End_Date__c;
        for (Date d = s; d <= e; d = d.addDays(1)) {
            Integer dayNum = Integer.valueOf(Datetime.newInstance(d, Time.newInstance(0, 0, 0, 0)).format('u'));
            if (dayNum >= 1 && dayNum <= 5) leaveWeekdayDays += (lr.Is_Half_Day__c == true ? 0.5 : 1.0);
        }
    }

    Decimal targetHours = (totalWeekdays - leaveWeekdayDays) * 8.0;
    // Productivity % is now based ONLY on totalApproved
    Decimal productivityPct = (targetHours > 0) ? (totalApproved / targetHours * 100).setScale(1) : 0;

    Map<String, Object> stats = new Map<String, Object>();
    stats.put('productivityPct', productivityPct);
    stats.put('totalHours', totalLogged);
    stats.put('pendingHours', pendingSubmitted);
    
    if (totalApproved > 0) {
        stats.put('billablePct', (billableApproved / totalApproved * 100).setScale(1));
        stats.put('nonBillablePct', (nonBillableApproved / totalApproved * 100).setScale(1));
        stats.put('shadowPct', (shadowApproved / totalApproved * 100).setScale(1));
    } else {
        stats.put('billablePct', 0);
        stats.put('nonBillablePct', 0);
        stats.put('shadowPct', 0);
    }
    
    return stats;
}

    /* =====================================================================================
       Weekend / Holiday Helpers + Restricted Dates Validation (Restored for LWC)
    ===================================================================================== */
    public static Set<Date> getActiveHolidayDates(Date startDate, Date endDate) {
        Set<Date> dates = new Set<Date>();
        if (startDate == null || endDate == null) return dates;
        for (Holiday__c h : [
            SELECT Holiday_Date__c
            FROM Holiday__c
            WHERE Is_Active__c = true
              AND Holiday_Date__c >= :startDate
              AND Holiday_Date__c <= :endDate
        ]) {
            if (h.Holiday_Date__c != null) dates.add(h.Holiday_Date__c);
        }
        return dates;
    }

    public static Boolean isWeekendOrHolidayDate(Date d, Set<Date> holidayDates) {
        if (d == null) return false;
        Integer dayNum = Integer.valueOf(Datetime.newInstance(d, Time.newInstance(0, 0, 0, 0)).format('u'));
        return (dayNum == 6 || dayNum == 7 || (holidayDates != null && holidayDates.contains(d)));
    }

    public static String generateWHToken() {
        return EncodingUtil.convertToHex(Crypto.generateAesKey(128));
    }

    private static final Decimal MAX_HALF_DAY_HOURS = 5.0;

    private static Decimal getEntryEffectiveHours(TimesheetEntry__c te) {
        if (te == null) return 0;
        if (te.Total_Hours__c != null && te.Total_Hours__c > 0) {
            return te.Total_Hours__c;
        }
        if (te.Regular_Hours__c != null && te.Regular_Hours__c > 0) {
            return te.Regular_Hours__c;
        }
        if (te.Start_Time__c != null && te.End_Time__c != null) {
            Integer startMins = te.Start_Time__c.hour() * 60 + te.Start_Time__c.minute();
            Integer endMins = te.End_Time__c.hour() * 60 + te.End_Time__c.minute();
            if (endMins > startMins) {
                return (Decimal.valueOf(endMins - startMins) / 60).setScale(2);
            }
        }
        return 0;
    }

    private class DateLeaveSummary {
        Boolean isFullDay = false;
        Boolean isHalfDay = false;
        String status = '';
        String halfDayType = '';
        Set<String> halfTypes = new Set<String>();
    }

    private static Map<Date, DateLeaveSummary> buildLeaveSummaryByDate(Id userId, Date minDate, Date maxDate) {
        Map<Date, DateLeaveSummary> summaryByDate = new Map<Date, DateLeaveSummary>();
        if (userId == null || minDate == null || maxDate == null) return summaryByDate;

        for (Leave_Request__c lr : [
            SELECT Start_Date__c, End_Date__c, Status__c, Is_Half_Day__c, Half_Day_Type__c
            FROM Leave_Request__c
            WHERE Employee__c = :userId
              AND Status__c IN ('Approved', 'Pending')
              AND Start_Date__c <= :maxDate
              AND End_Date__c >= :minDate
        ]) {
            Date s = lr.Start_Date__c < minDate ? minDate : lr.Start_Date__c;
            Date e = lr.End_Date__c > maxDate ? maxDate : lr.End_Date__c;
            String st = String.isNotBlank(lr.Status__c) ? lr.Status__c : 'Pending';
            Boolean isHalf = (lr.Is_Half_Day__c == true);
            String halfType = String.isNotBlank(lr.Half_Day_Type__c) ? lr.Half_Day_Type__c : 'Half Day';

            for (Date d = s; d <= e; d = d.addDays(1)) {
                DateLeaveSummary info = summaryByDate.get(d);
                if (info == null) {
                    info = new DateLeaveSummary();
                    summaryByDate.put(d, info);
                }
                if (!isHalf) {
                    info.isFullDay = true;
                    // Prefer showing Approved status if both Approved and Pending exist
                    if (info.status != 'Approved') info.status = st;
                } else {
                    info.isHalfDay = true;
                    info.halfTypes.add(halfType);
                    if (info.status != 'Approved') info.status = st;
                    info.halfDayType = halfType;
                    // If both First Half & Second Half are taken on the same date, treat as Full Day
                    if (info.halfTypes.size() >= 2) {
                        info.isFullDay = true;
                    }
                }
            }
        }
        return summaryByDate;
    }

    private static void validateLeaveRestrictions(
        Id userId,
        List<TimesheetEntry__c> candidateEntries,
        Set<Id> excludeEntryIds
    ) {
        if (userId == null || candidateEntries == null || candidateEntries.isEmpty()) return;

        Date minDate = null;
        Date maxDate = null;
        Map<Date, Decimal> incomingHoursByDate = new Map<Date, Decimal>();

        for (TimesheetEntry__c te : candidateEntries) {
            if (te == null || te.Date__c == null) continue;
            if (minDate == null || te.Date__c < minDate) minDate = te.Date__c;
            if (maxDate == null || te.Date__c > maxDate) maxDate = te.Date__c;
            Decimal prev = incomingHoursByDate.containsKey(te.Date__c) ? incomingHoursByDate.get(te.Date__c) : 0;
            incomingHoursByDate.put(te.Date__c, prev + getEntryEffectiveHours(te));
        }
        if (minDate == null || maxDate == null) return;

        Map<Date, DateLeaveSummary> leaveMap = buildLeaveSummaryByDate(userId, minDate, maxDate);
        if (leaveMap.isEmpty()) return;

        // 1) Block Approved & Pending Full-Day leaves immediately
        Set<Date> halfDayDatesToCheck = new Set<Date>();
        for (Date d : incomingHoursByDate.keySet()) {
            DateLeaveSummary info = leaveMap.get(d);
            if (info == null) continue;
            if (info.isFullDay) {
                String stLabel = info.status.toLowerCase();
                throw newAuraException(
                    'Cannot log timesheet entry on ' + String.valueOf(d) +
                    ': you have a' + (stLabel == 'approved' ? 'n ' : ' ') + stLabel +
                    ' full-day leave on this date.'
                );
            } else if (info.isHalfDay) {
                halfDayDatesToCheck.add(d);
            }
        }

        if (halfDayDatesToCheck.isEmpty()) return;

        // 2) For Half-Day leaves (First Half / Second Half, Approved or Pending), cap total logged hours at 5 hrs/day
        Set<Id> excluded = excludeEntryIds != null ? excludeEntryIds : new Set<Id>();
        Map<Date, Decimal> existingHoursByDate = new Map<Date, Decimal>();
        for (TimesheetEntry__c ex : [
            SELECT Id, Date__c, Total_Hours__c, Regular_Hours__c, Start_Time__c, End_Time__c
            FROM TimesheetEntry__c
            WHERE Timesheet__r.Employee__c = :userId
              AND Date__c IN :halfDayDatesToCheck
              AND Id NOT IN :excluded
        ]) {
            Decimal prev = existingHoursByDate.containsKey(ex.Date__c) ? existingHoursByDate.get(ex.Date__c) : 0;
            existingHoursByDate.put(ex.Date__c, prev + getEntryEffectiveHours(ex));
        }

        for (Date d : halfDayDatesToCheck) {
            DateLeaveSummary info = leaveMap.get(d);
            Decimal existingHrs = existingHoursByDate.containsKey(d) ? existingHoursByDate.get(d) : 0;
            Decimal incomingHrs = incomingHoursByDate.get(d);
            Decimal totalForDay = (existingHrs + incomingHrs).setScale(2);
            if (totalForDay > MAX_HALF_DAY_HOURS) {
                String stLabel = info.status.toLowerCase();
                String article = (stLabel == 'approved') ? 'an ' : 'a ';
                throw newAuraException(
                    'Cannot log more than 5 hours on ' + String.valueOf(d) +
                    ' because you have ' + article + stLabel + ' half-day leave (' + info.halfDayType + '). ' +
                    'Already logged: ' + existingHrs.setScale(2) + ' hrs; requested: ' + incomingHrs.setScale(2) +
                    ' hrs (max 5 hrs allowed).'
                );
            }
        }
    }

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getRestrictedDatesForWeek(Integer weekNumber, Integer year) {
        Date weekStart = getWeekStartDate(weekNumber, year);
        Date weekEnd = weekStart.addDays(6);

        List<Date> holidayList = new List<Date>();
        for (Holiday__c h : [
            SELECT Holiday_Date__c FROM Holiday__c
            WHERE Is_Active__c = true AND Holiday_Date__c >= :weekStart AND Holiday_Date__c <= :weekEnd
        ]) {
            if (h.Holiday_Date__c != null) holidayList.add(h.Holiday_Date__c);
        }

        List<Date> leaveList = new List<Date>();
        List<Map<String, String>> halfDayLeaveList = new List<Map<String, String>>();
        Map<Date, DateLeaveSummary> leaveMap = buildLeaveSummaryByDate(UserInfo.getUserId(), weekStart, weekEnd);
        for (Date d : leaveMap.keySet()) {
            DateLeaveSummary info = leaveMap.get(d);
            if (info.isFullDay) {
                leaveList.add(d);
            } else if (info.isHalfDay) {
                halfDayLeaveList.add(new Map<String, String>{
                    'date' => String.valueOf(d),
                    'status' => info.status,
                    'halfDayType' => info.halfDayType
                });
            }
        }

        return new Map<String, Object>{
            'holidays' => holidayList,
            'leaves' => leaveList,
            'halfDayLeaves' => halfDayLeaveList
        };
    }

    @AuraEnabled(cacheable=false)
    public static String checkDate(String entryDate, Id projectId, Decimal hours) {
        if (String.isBlank(entryDate)) return '';
        Date d;
        try {
            d = Date.valueOf(entryDate);
        } catch (Exception ex) {
            return 'Invalid date format.';
        }
        if (d > Date.today()) {
            return 'Cannot log timesheet entries for future dates.';
        }
        Id uid = UserInfo.getUserId();
        Map<Date, DateLeaveSummary> leaveMap = buildLeaveSummaryByDate(uid, d, d);
        DateLeaveSummary info = leaveMap.get(d);
        if (info != null) {
            String stLabel = info.status.toLowerCase();
            String article = (stLabel == 'approved') ? 'an ' : 'a ';
            if (info.isFullDay) {
                return 'You have ' + article + stLabel + ' full-day leave on this date.';
            }
            if (info.isHalfDay && hours != null && hours > MAX_HALF_DAY_HOURS) {
                return 'You have ' + article + stLabel + ' half-day leave (' + info.halfDayType +
                       ') on this date. Maximum 5 hours allowed.';
            }
        }
        return '';
    }
}