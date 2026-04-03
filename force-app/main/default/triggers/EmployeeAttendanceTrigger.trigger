trigger EmployeeAttendanceTrigger on Employee_Attendance__c (before insert, before update) {
    for (Employee_Attendance__c record : Trigger.new) {
        // Only auto-calculate status if it's currently blank or being set for the first time
        if (String.isBlank(record.Status__c) && record.Check_In_Time__c != null) {
            // Get hour and minute in the context user's timezone
            String timeStr = record.Check_In_Time__c.format('HH:mm');
            List<String> parts = timeStr.split(':');
            Integer hour = Integer.valueOf(parts[0]);
            Integer minute = Integer.valueOf(parts[1]);
            
            // Late threshold: 10:00 AM
            if (hour > 10 || (hour == 10 && minute > 0)) {
                record.Status__c = 'Late';
            } else {
                record.Status__c = 'Present';
            }
        }
    }
}