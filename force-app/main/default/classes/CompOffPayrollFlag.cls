/**
 * @description Flags payroll when HR approves a holiday comp off
 */
public without sharing class CompOffPayrollFlag {

    public static void flagForPayroll(Id compOffId) {
        try {
            CompOff_Request__c rec = [
                SELECT Id, Employee__c, Worked_Date__c, Holiday_Name__c,
                       Approved_By__c
                FROM CompOff_Request__c
                WHERE Id = :compOffId LIMIT 1
            ];

            // Set the flag (ensure Holiday_Pay_Flag__c = true on the record)
            rec.Holiday_Pay_Flag__c = true;
            update rec;

            System.debug('✅ Payroll flagged for comp off: ' + compOffId
                + ' | Employee: ' + rec.Employee__c
                + ' | Holiday: '  + rec.Holiday_Name__c
                + ' | Date: '     + rec.Worked_Date__c);

            // TODO: Add email notification / custom notification to payroll team here

        } catch (Exception e) {
            System.debug('❌ Error in CompOffPayrollFlag: ' + e.getMessage());
        }
    }
}