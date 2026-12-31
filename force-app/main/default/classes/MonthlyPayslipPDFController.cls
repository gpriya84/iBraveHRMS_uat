public without sharing class MonthlyPayslipPDFController {
    
    public Monthly_Payslip__c payslip { get; set; }
    public Boolean hasAccess { get; set; }
    public String amountInWords { get; set; }
    public String employeeName { get; set; }
    public String panNumber { get; set; }
    public String uanNumber { get; set; }
    public String esicNumber { get; set; }
    public String employeeId { get; set; }
    public String designation { get; set; }
    public String department { get; set; }
    public Boolean hasHoldSalary { get; set; }
    public Boolean hasHeldSalaryRelease { get; set; }
    public Boolean hasAdhocBonus { get; set; }
    public Boolean hasReimbursement { get; set; }
    public String adjustmentSummary { get; set; }

    public MonthlyPayslipPDFController(ApexPages.StandardController stdController) {
        this.hasAccess = false;
        this.hasHoldSalary = false;
        this.hasHeldSalaryRelease = false;
        this.hasAdhocBonus = false;
        this.hasReimbursement = false;
        this.adjustmentSummary = '';

        Id recordId = stdController != null ? stdController.getId() : null;
        if (recordId == null && ApexPages.currentPage() != null) {
            recordId = ApexPages.currentPage().getParameters().get('id');
        }
        
        if (recordId != null) {
            if (!PayrollSecurityUtil.canAccessPayslip(recordId)) {
                ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.ERROR, 'Access Denied: You are not authorized to view this payslip.'));
                return;
            }
            this.hasAccess = true;
            List<Monthly_Payslip__c> payslips = [
                SELECT Id, Name, Basic_Pay__c, HRA__c, Conveyance_Allowance__c, Bucket_Allowance__c, 
                       Other_Allowances__c, EPF_Employee__c, ESI_Employee__c, LWF__c, TDS__c, 
                       Professional_Tax__c, Loan_Advance__c, Variable_Pay_Earned__c, Actual_Gross_Salary__c, 
                       Total_Deductions__c, Net_Payable__c, Worked_Days__c,
                       Holiday_Pay__c, Comp_Off_Days_Paid__c, Arrears_Amount__c, Arrears_Remarks__c,
                       Hold_Salary__c, Is_Partial_Hold__c, Hold_Reason__c, Held_Salary_Release__c,
                       Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Adhoc_Adjustment_Remarks__c,
                       Settlement_Status__c, Released_Amount__c, Retained_Amount__c, Settlement_Remarks__c,
                       Employee__c,
                       Employee__r.FirstName, Employee__r.LastName, Employee__r.Name, Employee__r.Employee_Id__c, 
                       Employee__r.User_Designation__c, Employee__r.User_Department__c, Employee__r.PAN_Number__c, 
                       Employee__r.Date_of_Joining__c, Employee__r.ESIC_Number__c, Employee__r.UAN_Number__c,
                       Payroll_Period__r.Month__c, Payroll_Period__r.Year__c
                FROM Monthly_Payslip__c 
                WHERE Id = :recordId 
                LIMIT 1
            ];
            
            if (!payslips.isEmpty()) {
                this.payslip = payslips[0];
                
                // Directly query Contact to ensure PAN and UAN are guaranteed to be populated
                // and bypass any Visualforce object-level FLS restrictions in community portal
                if (this.payslip.Employee__c != null) {
                    List<Contact> conList = [
                        SELECT Id, FirstName, LastName, Name, Employee_Id__c, User_Designation__c,
                               User_Department__c, PAN_Number__c, Date_of_Joining__c, ESIC_Number__c, UAN_Number__c
                        FROM Contact
                        WHERE Id = :this.payslip.Employee__c
                        LIMIT 1
                    ];
                    if (!conList.isEmpty()) {
                        Contact c = conList[0];
                        this.employeeName = String.isNotBlank(c.Name) ? c.Name : ((c.FirstName != null ? c.FirstName + ' ' : '') + (c.LastName != null ? c.LastName : '')).trim();
                        this.panNumber = String.isNotBlank(c.PAN_Number__c) ? c.PAN_Number__c : '-';
                        this.uanNumber = String.isNotBlank(c.UAN_Number__c) ? c.UAN_Number__c : '-';
                        this.esicNumber = String.isNotBlank(c.ESIC_Number__c) ? c.ESIC_Number__c : '#N/A';
                        this.employeeId = c.Employee_Id__c;
                        this.designation = c.User_Designation__c;
                        this.department = c.User_Department__c;
                    }
                }
            } else {
                this.payslip = new Monthly_Payslip__c();
            }
        } else {
            this.payslip = new Monthly_Payslip__c();
        }
        
        // Relationship fallback if contact query was not executed
        if (this.payslip.Employee__r != null) {
            if (String.isBlank(this.employeeName)) {
                this.employeeName = String.isNotBlank(this.payslip.Employee__r.Name) ? this.payslip.Employee__r.Name : (this.payslip.Employee__r.FirstName + ' ' + this.payslip.Employee__r.LastName).trim();
            }
            if (String.isBlank(this.panNumber) || this.panNumber == '-') {
                this.panNumber = String.isNotBlank(this.payslip.Employee__r.PAN_Number__c) ? this.payslip.Employee__r.PAN_Number__c : '-';
            }
            if (String.isBlank(this.uanNumber) || this.uanNumber == '-') {
                this.uanNumber = String.isNotBlank(this.payslip.Employee__r.UAN_Number__c) ? this.payslip.Employee__r.UAN_Number__c : '-';
            }
            if (String.isBlank(this.employeeId)) {
                this.employeeId = this.payslip.Employee__r.Employee_Id__c;
            }
            if (String.isBlank(this.designation)) {
                this.designation = this.payslip.Employee__r.User_Designation__c;
            }
            if (String.isBlank(this.department)) {
                this.department = this.payslip.Employee__r.User_Department__c;
            }
            if (String.isBlank(this.esicNumber)) {
                this.esicNumber = String.isNotBlank(this.payslip.Employee__r.ESIC_Number__c) ? this.payslip.Employee__r.ESIC_Number__c : '#N/A';
            }
        }

        if (String.isBlank(this.panNumber)) this.panNumber = '-';
        if (String.isBlank(this.uanNumber)) this.uanNumber = '-';
        if (String.isBlank(this.esicNumber)) this.esicNumber = '#N/A';

        Decimal holdAmt = this.payslip.Hold_Salary__c != null ? this.payslip.Hold_Salary__c : 0;
        Decimal heldRelAmt = this.payslip.Held_Salary_Release__c != null ? this.payslip.Held_Salary_Release__c : 0;
        Decimal bonusAmt = this.payslip.Adhoc_Bonus_Amount__c != null ? this.payslip.Adhoc_Bonus_Amount__c : 0;
        Decimal reimbAmt = this.payslip.Reimbursement_Amount__c != null ? this.payslip.Reimbursement_Amount__c : 0;
        this.hasHoldSalary = holdAmt > 0;
        this.hasHeldSalaryRelease = heldRelAmt > 0;
        this.hasAdhocBonus = bonusAmt > 0;
        this.hasReimbursement = reimbAmt > 0;

        List<String> summaryParts = new List<String>();
        if (this.hasHoldSalary) {
            String holdNote = 'Salary Hold (₹' + holdAmt.setScale(2).toPlainString() + ')';
            if (String.isNotBlank(this.payslip.Hold_Reason__c)) {
                holdNote += ' - ' + this.payslip.Hold_Reason__c;
            }
            if (String.isNotBlank(this.payslip.Settlement_Status__c) && this.payslip.Settlement_Status__c != 'Pending Assessment') {
                Decimal rel = this.payslip.Released_Amount__c != null ? this.payslip.Released_Amount__c : 0;
                Decimal ret = this.payslip.Retained_Amount__c != null ? this.payslip.Retained_Amount__c : 0;
                holdNote += ' [' + this.payslip.Settlement_Status__c + ': Released ₹' + rel.setScale(2).toPlainString() + ', Retained ₹' + ret.setScale(2).toPlainString() + ']';
            }
            summaryParts.add(holdNote);
        }
        if (this.hasHeldSalaryRelease) {
            summaryParts.add('Held Salary Release Credit (+₹' + heldRelAmt.setScale(2).toPlainString() + ') from prior period settlement added directly to Net Payable.');
        }
        if (String.isNotBlank(this.payslip.Adhoc_Adjustment_Remarks__c)) {
            summaryParts.add('Adjustments: ' + this.payslip.Adhoc_Adjustment_Remarks__c);
        }
        this.adjustmentSummary = String.join(summaryParts, ' | ');
        
        if (this.payslip.Net_Payable__c != null) {
            this.amountInWords = convertNumberToWords(this.payslip.Net_Payable__c.setScale(0, RoundingMode.HALF_UP));
        } else {
            this.amountInWords = '';
        }
    }
    
    private String convertNumberToWords(Decimal num) {
        if (num == null || num == 0) return 'Zero Only';
        
        Long numberVal = num.longValue();
        String words = '';
        
        Long crore = numberVal / 10000000;
        numberVal = Math.mod(numberVal, 10000000);
        
        Long lakh = numberVal / 100000;
        numberVal = Math.mod(numberVal, 100000);
        
        Long thousand = numberVal / 1000;
        numberVal = Math.mod(numberVal, 1000);
        
        Long hundred = numberVal / 100;
        numberVal = Math.mod(numberVal, 100);
        
        if (crore > 0) {
            words += getBelowHundred(crore) + ' Crore ';
        }
        if (lakh > 0) {
            words += getBelowHundred(lakh) + ' Lakh ';
        }
        if (thousand > 0) {
            words += getBelowHundred(thousand) + ' Thousand ';
        }
        if (hundred > 0) {
            words += getBelowHundred(hundred) + ' Hundred ';
        }
        if (numberVal > 0) {
            if (words != '') words += ' ';
            words += getBelowHundred(numberVal);
        }
        
        return 'Rupees ' + words.trim() + ' Only';
    }
    
    private String getBelowHundred(Long num) {
        String[] ones = new String[]{'', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'};
        String[] tens = new String[]{'', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'};
        
        if (num < 20) {
            return ones[(Integer)num];
        } else {
            Integer tensDigit = (Integer)(num / 10);
            Integer onesDigit = (Integer)(Math.mod(num, 10));
            return tens[tensDigit] + (onesDigit > 0 ? ' ' + ones[onesDigit] : '');
        }
    }
}
