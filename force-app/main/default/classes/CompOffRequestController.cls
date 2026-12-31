/**
 * @description Controller for comp off request operations
 * Used by compOffNotificationBanner and leaveManagement LWCs
 */
public without sharing class CompOffRequestController {

    /**
     * Get eligible comp off records for the current user (for the banner)
     */
    @AuraEnabled(cacheable=false)
    public static List<CompOff_Request__c> getEligibleCompOffRequests(Id employeeId) {
        return [
            SELECT Id, Name, Worked_Date__c, Holiday_Name__c,
                   Day_Type__c, Comp_Type__c, Status__c,
                   Expiry_Date__c, Holiday_Pay_Flag__c, Reason__c,Manager_Comments__c
            
            FROM CompOff_Request__c
            WHERE Employee__c = :employeeId
            AND Status__c = 'Eligible'
            AND Expiry_Date__c >= TODAY
            ORDER BY Worked_Date__c DESC
        ];
    }

    /**
     * Get comp off balance summary for leaveBalance LWC card
     */
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getCompOffBalanceSummary(Id employeeId) {
        Map<String, Object> result = new Map<String, Object>();
        try {
            List<AggregateResult> rows = [
                SELECT Status__c status, COUNT(Id) cnt
                FROM CompOff_Request__c
                WHERE Employee__c = :employeeId
                AND Expiry_Date__c >= TODAY
                GROUP BY Status__c
            ];

            Integer available = 0;
            Integer pending   = 0;
            Integer expiring  = 0; // expiring in next 7 days

            Map<String, Integer> statusMap = new Map<String, Integer>();
            for (AggregateResult ar : rows) {
                statusMap.put((String)ar.get('status'), (Integer)ar.get('cnt'));
            }

            available = statusMap.containsKey('Approved') ? statusMap.get('Approved') : 0;
            pending   = statusMap.containsKey('Pending')  ? statusMap.get('Pending')  : 0;
            pending  += statusMap.containsKey('Eligible') ? statusMap.get('Eligible') : 0;

            // Count expiring within 7 days
            Date sevenDaysOut = Date.today().addDays(7);
            expiring = [
                SELECT COUNT()
                FROM CompOff_Request__c
                WHERE Employee__c = :employeeId
                AND Status__c     = 'Approved'
                AND Expiry_Date__c >= TODAY
                AND Expiry_Date__c <= :sevenDaysOut
            ];

            result.put('available', available);
            result.put('pending',   pending);
            result.put('expiring',  expiring);
            result.put('success',   true);

        } catch (Exception e) {
            result.put('success', false);
            result.put('error',   e.getMessage());
        }
        return result;
    }

    /**
     * Employee submits a comp off request (Eligible → Pending)
     */
    @AuraEnabled
    public static Map<String, Object> submitCompOffRequest(Id compOffId, String compType, String notes) {
        Map<String, Object> result = new Map<String, Object>();
        try {
            CompOff_Request__c rec = [
                SELECT Id, Status__c, Employee__c
                FROM CompOff_Request__c
                WHERE Id = :compOffId
                LIMIT 1
            ];

            if (rec.Status__c != 'Eligible') {
                result.put('success', false);
                result.put('error', 'This request is no longer in Eligible status.');
                return result;
            }

            rec.Status__c  = 'Pending';
            rec.Comp_Type__c = compType;
            if (String.isNotBlank(notes)) rec.Manager_Comments__c = notes;
            update rec;

            result.put('success', true);
            result.put('message', 'Comp off request submitted for approval.');
        } catch (Exception e) {
            result.put('success', false);
            result.put('error',   e.getMessage());
        }
        return result;
    }

    /**
     * HR / Manager approves a comp off request (Pending → Approved)
     */
    @AuraEnabled
    public static Map<String, Object> approveCompOffRequest(Id compOffId, String notes) {
        Map<String, Object> result = new Map<String, Object>();
        try {
            CompOff_Request__c rec = [
                SELECT Id, Status__c, Holiday_Pay_Flag__c
                FROM CompOff_Request__c
                WHERE Id = :compOffId LIMIT 1
            ];

            rec.Status__c      = 'Approved';
            rec.Approved_By__c = UserInfo.getUserId();
            if (String.isNotBlank(notes)) rec.Manager_Comments__c = notes;
            update rec;

            // If holiday pay flag, trigger payroll notification (stub)
            if (rec.Holiday_Pay_Flag__c) {
                CompOffPayrollFlag.flagForPayroll(compOffId);
            }

            result.put('success', true);
            result.put('message', 'Comp off approved successfully.');
        } catch (Exception e) {
            result.put('success', false);
            result.put('error',   e.getMessage());
        }
        return result;
    }

    /**
     * HR / Manager rejects a comp off request (Pending → Rejected)
     */
    @AuraEnabled
    public static Map<String, Object> rejectCompOffRequest(Id compOffId, String notes) {
        Map<String, Object> result = new Map<String, Object>();
        try {
            CompOff_Request__c rec = [
                SELECT Id, Status__c
                FROM CompOff_Request__c
                WHERE Id = :compOffId LIMIT 1
            ];
            rec.Status__c = 'Rejected';
            if (String.isNotBlank(notes)) rec.Manager_Comments__c = notes;
            update rec;

            result.put('success', true);
            result.put('message', 'Comp off request rejected.');
        } catch (Exception e) {
            result.put('success', false);
            result.put('error',   e.getMessage());
        }
        return result;
    }

    /**
     * Get all comp off requests for myLeaveRequests LWC
     */
    @AuraEnabled(cacheable=false)
    public static List<CompOff_Request__c> getAllCompOffRequests(Id employeeId) {
        return [
            SELECT Id, Name, Worked_Date__c, Holiday_Name__c,
                   Day_Type__c, Comp_Type__c, Status__c,
                   Expiry_Date__c, Holiday_Pay_Flag__c,
                   Approved_By__r.Name,Reason__c,
                   Attendance_Record__c,
                   CreatedDate
            FROM CompOff_Request__c
            WHERE Employee__c = :employeeId
            ORDER BY Worked_Date__c DESC
            LIMIT 100
        ];
    }
}