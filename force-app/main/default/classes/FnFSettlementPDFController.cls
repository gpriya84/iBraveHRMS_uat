/**
 * @description Visualforce controller rendering Full & Final Exit Settlement Statement PDF.
 */
public without sharing class FnFSettlementPDFController {
    public Payroll_FnF_Settlement__c settlement { get; set; }
    public Boolean hasAccess { get; set; }
    public String generatedDate { get; set; }
    public Boolean isPayableToEmployee { get; set; }
    public Decimal absNetAmount { get; set; }

    public FnFSettlementPDFController() {
        hasAccess = false;
        Id recId = ApexPages.currentPage().getParameters().get('id');
        generatedDate = DateTime.now().format('dd MMM yyyy');
        if (recId != null) {
            if (!PayrollSecurityUtil.canAccessFnF(recId)) {
                ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.ERROR, 'Access Denied: You are not authorized to view this F&F settlement.'));
                return;
            }
            hasAccess = true;
            List<Payroll_FnF_Settlement__c> recs = [
                SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                       Employee__r.User_Department__c, Employee__r.User_Designation__c,
                       Employee__r.Date_of_joining__c, Employee__r.PAN_Number__c,
                       Held_Payslip__r.Name, Resignation_Date__c, Exit_Date__c,
                       Status__c, Daily_Rate_Basis__c, Held_Salary_Amount__c,
                       Notice_Required_Days__c, Notice_Served_Days__c, Notice_Waived_Days__c,
                       Notice_Shortfall_Days__c, Notice_Recovery_Amount__c,
                       EL_Available_Days__c, EL_Encash_Days__c, EL_Encashment_Amount__c,
                       Gratuity_Years__c, Gratuity_Amount__c, Other_Payables_Amount__c,
                       Loan_Recovery_Amount__c, Asset_Recovery_Amount__c, TDS_Amount__c,
                       Total_Earnings__c, Total_Recoveries__c, Net_Settlement_Amount__c,
                       Remarks__c, Approved_By__r.Name, Paid_Date__c
                FROM Payroll_FnF_Settlement__c
                WHERE Id = :recId
                LIMIT 1
            ];
            if (!recs.isEmpty()) {
                settlement = recs[0];
                Decimal net = settlement.Net_Settlement_Amount__c != null ? settlement.Net_Settlement_Amount__c : 0;
                isPayableToEmployee = net >= 0;
                absNetAmount = Math.abs(net).setScale(2);
            }
        }
        if (settlement == null) {
            settlement = new Payroll_FnF_Settlement__c();
            isPayableToEmployee = true;
            absNetAmount = 0;
        }
    }
}
