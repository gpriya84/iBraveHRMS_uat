/**
 * @description Handles comp off eligibility checks and record creation
 * Called from EmployeeAttendanceTrigger
 */
public without sharing class CompOffEligibilityController {

    /**
     * Main entry point called from trigger (after insert)
     * Checks if each attendance record qualifies for comp off
     */
    public static void processAttendanceForCompOff(List<Employee_Attendance__c> newRecords) {
        
        // Collect all dates we need to check
        Set<Date> datesToCheck = new Set<Date>();
        for (Employee_Attendance__c att : newRecords) {
            if (att.Date__c != null && att.Check_In_Time__c != null) {
                datesToCheck.add(att.Date__c);
            }
        }
        
        if (datesToCheck.isEmpty()) return;
        
        // Query holidays for those dates
        Map<Date, Holiday__c> holidayMap = new Map<Date, Holiday__c>();
        for (Holiday__c h : [
            SELECT Id, Name, Holiday_Date__c
            FROM Holiday__c
            WHERE Holiday_Date__c IN :datesToCheck
            AND Is_Active__c = true
        ]) {
            holidayMap.put(h.Holiday_Date__c, h);
        }
        
        // Check for existing CompOff records to avoid duplicates
        Set<String> existingKeys = new Set<String>(); // employeeId + date
        for (CompOff_Request__c existing : [
            SELECT Employee__c, Worked_Date__c
            FROM CompOff_Request__c
            WHERE Worked_Date__c IN :datesToCheck
        ]) {
            existingKeys.add(existing.Employee__c + '_' + existing.Worked_Date__c);
        }
        
        // Build CompOff records to insert
        List<CompOff_Request__c> compOffToCreate = new List<CompOff_Request__c>();
        
        for (Employee_Attendance__c att : newRecords) {
            if (att.Date__c == null || att.Check_In_Time__c == null) continue;
            
            // Skip OD requests
            if (att.Is_OD_Request__c == true) continue;
            
            String key = att.Employee_Name__c + '_' + att.Date__c;
            if (existingKeys.contains(key)) continue;
            
            Boolean isHoliday   = holidayMap.containsKey(att.Date__c);
            Boolean isWeekend   = isWeekendDate(att.Date__c);
            
            if (!isHoliday && !isWeekend) continue;
            
            // Qualifies — build record
            CompOff_Request__c compOff = new CompOff_Request__c();
            compOff.Employee__c          = att.Employee_Name__c;
            compOff.Worked_Date__c       = att.Date__c;
            compOff.Status__c            = 'Eligible';
            compOff.Attendance_Record__c = att.Id;
            compOff.Day_Type__c          = isHoliday ? 'Holiday' : 'Weekend';
            compOff.Comp_Type__c         = 'Full Day';
            
            // Set expiry = 90 days from worked date
            compOff.Expiry_Date__c = att.Date__c.addDays(90);
            
            if (isHoliday) {
                compOff.Holiday_Name__c      = holidayMap.get(att.Date__c).Name;
                compOff.Holiday_Pay_Flag__c  = true;
            }
            
            compOffToCreate.add(compOff);
        }
        
        if (!compOffToCreate.isEmpty()) {
            insert compOffToCreate;
            System.debug('✅ Created ' + compOffToCreate.size() + ' CompOff_Request__c records');
        }
    }
    
    /**
     * Helper: check if a date falls on Saturday or Sunday
     */
    private static Boolean isWeekendDate(Date d) {
        // Datetime.newInstance gives us day-of-week via format
        Datetime dt = Datetime.newInstance(d.year(), d.month(), d.day(), 12, 0, 0);
        String dow = dt.format('EEEE'); // 'Saturday', 'Sunday', etc.
        return (dow == 'Saturday' || dow == 'Sunday');
    }
}