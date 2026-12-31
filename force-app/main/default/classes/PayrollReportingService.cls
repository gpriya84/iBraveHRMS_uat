/**
 * @description Service responsible for Consolidated Multi-Period Payroll Reporting
 * and Statutory Compliance Exports (PF ECR, ESIC, PT, TDS).
 * Built as an isolated reporting layer so core payroll calculation and email logic stay untouched.
 */
public WITHOUT SHARING class PayrollReportingService {

    /**
     * @description Comparable wrapper to sort Payroll_Period__c records chronologically (Year * 100 + Month).
     */
    private class PeriodChrono implements Comparable {
        public Payroll_Period__c period;
        public Integer serial;

        public PeriodChrono(Payroll_Period__c p) {
            this.period = p;
            Integer y = p.Year__c != null ? (Integer)p.Year__c : 0;
            Integer m = PayrollCalculationService.getMonthNumber(p.Month__c);
            this.serial = (y * 100) + m;
        }

        public Integer compareTo(Object otherObj) {
            PeriodChrono other = (PeriodChrono)otherObj;
            if (this.serial == other.serial) return 0;
            return this.serial > other.serial ? 1 : -1;
        }
    }

    /**
     * @description Aggregated per-employee summary across multiple payroll periods.
     */
    private class EmployeeConsolidatedRow {
        public Id contactId;
        public String empId = '';
        public String empName = '';
        public String dept = '';
        public String desig = '';
        public String pan = '';
        public String uan = '';
        public String esicNo = '';
        public Integer periodsCount = 0;
        public Decimal monthDays = 0;
        public Decimal workedDays = 0;
        public Decimal lopDays = 0;
        public Decimal basic = 0;
        public Decimal hra = 0;
        public Decimal conv = 0;
        public Decimal bucket = 0;
        public Decimal varPay = 0;
        public Decimal holidayPay = 0;
        public Decimal arrears = 0;
        public Decimal adhocBonus = 0;
        public Decimal actGross = 0;
        public Decimal pfEmployer = 0;
        public Decimal esiEmployer = 0;
        public Decimal pfEmployee = 0;
        public Decimal esiEmployee = 0;
        public Decimal pt = 0;
        public Decimal tds = 0;
        public Decimal loan = 0;
        public Decimal hold = 0;
        public Decimal totDed = 0;
        public Decimal heldRelease = 0;
        public Decimal reimbursement = 0;
        public Decimal netPay = 0;
        public Decimal ctc = 0;
    }

    /**
     * @description Generates a multi-month Consolidated Payroll Excel (.xls) containing:
     * 1) Employee-Wise Consolidated Totals across the selected Financial Year or Date Range
     * 2) Chronological Period-by-Period Ledger Breakdown
     */
    @AuraEnabled(cacheable=false)
    public static PayrollProcessingService.BankDisbursementPayload generateConsolidatedPayrollRegister(
        Integer fromMonth,
        Integer fromYear,
        Integer toMonth,
        Integer toYear,
        Boolean excludeDraftUnderReview,
        String rangeLabel
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        List<PeriodChrono> matchedPeriods = getMatchedPeriodsInRange(
            fromMonth, fromYear, toMonth, toYear, excludeDraftUnderReview
        );
        Map<Id, Integer> periodSerialMap = new Map<Id, Integer>();
        List<Id> periodIds = new List<Id>();
        List<String> periodNames = new List<String>();
        for (PeriodChrono pc : matchedPeriods) {
            periodIds.add(pc.period.Id);
            periodSerialMap.put(pc.period.Id, pc.serial);
            periodNames.add(pc.period.Name);
        }

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Name, Payroll_Period__c, Payroll_Period__r.Name, Payroll_Period__r.Month__c,
                   Payroll_Period__r.Year__c, Payroll_Period__r.Status__c,
                   Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.User_Department__c, Employee__r.User_Designation__c,
                   Employee__r.PAN_Number__c, Employee__r.UAN_Number__c, Employee__r.ESIC_Number__c,
                   Total_Days_in_Month__c, Worked_Days__c, LOP_Days__c,
                   Basic_Pay__c, HRA__c, Conveyance_Allowance__c, Bucket_Allowance__c,
                   Variable_Pay_Earned__c, Holiday_Pay__c, Arrears_Amount__c,
                   Adhoc_Bonus_Amount__c, Reimbursement_Amount__c, Actual_Gross_Salary__c,
                   EPF_Employee__c, ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c, LWF__c, Loan_Advance__c,
                   Hold_Salary__c, Is_Salary_Held__c, Held_Salary_Release__c,
                   Settlement_Status__c, Released_Amount__c, Retained_Amount__c,
                   Total_Deductions__c, Net_Payable__c, CTC__c, Release_Status__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c IN :periodIds
            ORDER BY Employee__r.Name ASC
        ];

        if (payslips.isEmpty()) {
            throw new AuraHandledException('No processed payslips found for the selected period range.');
        }

        Map<Id, EmployeeConsolidatedRow> empSummaryMap = new Map<Id, EmployeeConsolidatedRow>();
        List<Id> orderedEmpIds = new List<Id>();

        // Totals for Consolidated Summary
        Decimal totMonthDays = 0, totWorked = 0, totLop = 0;
        Decimal totBasic = 0, totHra = 0, totConv = 0, totBucket = 0, totVar = 0, totHol = 0, totArr = 0, totBonus = 0, totGross = 0;
        Decimal totPfEmpr = 0, totEsiEmpr = 0, totPfEmp = 0, totEsiEmp = 0, totPt = 0, totTds = 0, totLoan = 0, totHold = 0;
        Decimal totDed = 0, totHeldRel = 0, totReimb = 0, totNet = 0, totCtc = 0;

        // Bucket monthly slips chronologically by period serial for Section 2
        Map<Integer, List<Monthly_Payslip__c>> slipsBySerial = new Map<Integer, List<Monthly_Payslip__c>>();

        for (Monthly_Payslip__c ps : payslips) {
            Id empKey = ps.Employee__c;
            if (!empSummaryMap.containsKey(empKey)) {
                EmployeeConsolidatedRow row = new EmployeeConsolidatedRow();
                row.contactId = empKey;
                row.empId = ps.Employee__r != null && ps.Employee__r.Employee_Id__c != null ? ps.Employee__r.Employee_Id__c : '';
                row.empName = ps.Employee__r != null && ps.Employee__r.Name != null ? ps.Employee__r.Name : '';
                row.dept = ps.Employee__r != null && ps.Employee__r.User_Department__c != null ? ps.Employee__r.User_Department__c : '';
                row.desig = ps.Employee__r != null && ps.Employee__r.User_Designation__c != null ? ps.Employee__r.User_Designation__c : '';
                row.pan = ps.Employee__r != null && ps.Employee__r.PAN_Number__c != null ? ps.Employee__r.PAN_Number__c : '';
                row.uan = ps.Employee__r != null && ps.Employee__r.UAN_Number__c != null ? ps.Employee__r.UAN_Number__c : '';
                row.esicNo = ps.Employee__r != null && ps.Employee__r.ESIC_Number__c != null ? ps.Employee__r.ESIC_Number__c : '';
                empSummaryMap.put(empKey, row);
                orderedEmpIds.add(empKey);
            }

            EmployeeConsolidatedRow agg = empSummaryMap.get(empKey);
            Decimal mDays = val(ps.Total_Days_in_Month__c);
            Decimal wDays = val(ps.Worked_Days__c);
            Decimal lDays = ps.LOP_Days__c != null ? ps.LOP_Days__c : (mDays - wDays);
            Decimal basic = val(ps.Basic_Pay__c);
            Decimal hra = val(ps.HRA__c);
            Decimal conv = val(ps.Conveyance_Allowance__c);
            Decimal bucket = val(ps.Bucket_Allowance__c);
            Decimal varPay = val(ps.Variable_Pay_Earned__c);
            Decimal hol = val(ps.Holiday_Pay__c);
            Decimal arr = val(ps.Arrears_Amount__c);
            Decimal bonus = val(ps.Adhoc_Bonus_Amount__c);
            Decimal gross = val(ps.Actual_Gross_Salary__c);
            Decimal pfEmp = val(ps.EPF_Employee__c);
            Decimal pfEmpr = pfEmp;
            Decimal esiEmp = val(ps.ESI_Employee__c);
            Decimal esiEmpr = val(ps.ESI_Employer_Contribution__c);
            Decimal pt = val(ps.Professional_Tax__c);
            Decimal tds = val(ps.TDS__c);
            Decimal loan = val(ps.Loan_Advance__c);
            Decimal hold = val(ps.Hold_Salary__c);
            Decimal ded = ps.Total_Deductions__c != null ? ps.Total_Deductions__c : (pfEmp + esiEmp + pt + tds + loan + hold);
            Decimal heldRel = val(ps.Held_Salary_Release__c);
            Decimal reimb = val(ps.Reimbursement_Amount__c);
            Decimal net = ps.Net_Payable__c != null ? ps.Net_Payable__c : ((gross - ded) + heldRel + reimb);
            Decimal ctc = ps.CTC__c != null ? ps.CTC__c : (gross + pfEmpr + esiEmpr);

            agg.periodsCount++;
            agg.monthDays += mDays;
            agg.workedDays += wDays;
            agg.lopDays += lDays;
            agg.basic += basic;
            agg.hra += hra;
            agg.conv += conv;
            agg.bucket += bucket;
            agg.varPay += varPay;
            agg.holidayPay += hol;
            agg.arrears += arr;
            agg.adhocBonus += bonus;
            agg.actGross += gross;
            agg.pfEmployer += pfEmpr;
            agg.esiEmployer += esiEmpr;
            agg.pfEmployee += pfEmp;
            agg.esiEmployee += esiEmp;
            agg.pt += pt;
            agg.tds += tds;
            agg.loan += loan;
            agg.hold += hold;
            agg.totDed += ded;
            agg.heldRelease += heldRel;
            agg.reimbursement += reimb;
            agg.netPay += net;
            agg.ctc += ctc;

            totMonthDays += mDays; totWorked += wDays; totLop += lDays;
            totBasic += basic; totHra += hra; totConv += conv; totBucket += bucket;
            totVar += varPay; totHol += hol; totArr += arr; totBonus += bonus; totGross += gross;
            totPfEmpr += pfEmpr; totEsiEmpr += esiEmpr; totPfEmp += pfEmp; totEsiEmp += esiEmp;
            totPt += pt; totTds += tds; totLoan += loan; totHold += hold;
            totDed += ded; totHeldRel += heldRel; totReimb += reimb; totNet += net; totCtc += ctc;

            Integer ser = periodSerialMap.get(ps.Payroll_Period__c);
            if (!slipsBySerial.containsKey(ser)) {
                slipsBySerial.put(ser, new List<Monthly_Payslip__c>());
            }
            slipsBySerial.get(ser).add(ps);
        }

        String displayRange = String.isNotBlank(rangeLabel)
            ? rangeLabel
            : (periodNames[0] + ' to ' + periodNames[periodNames.size() - 1]);
        String generatedOn = Datetime.now().format('dd-MM-yyyy HH:mm:ss');
        String metaSummary = 'Period Range: ' + displayRange +
            ' | Periods Included: ' + periodIds.size() + ' (' + String.join(periodNames, ', ') + ')' +
            ' | Generated On: ' + generatedOn;

        List<String> xmlParts = new List<String>();
        xmlParts.add(buildSpreadsheetMlWorkbookStart());

        // ── Sheet 1: Consolidated Employee-Wise Summary (30 cols) ────────────────
        xmlParts.add('<Worksheet ss:Name="Consolidated Summary">\n<Table>\n');
        xmlParts.add(buildConsolidatedSummaryColumnWidths());
        xmlParts.add('<Row ss:Height="26"><Cell ss:MergeAcross="29" ss:StyleID="titleBar"><Data ss:Type="String">QUADROBAY TECHNOLOGIES - CONSOLIDATED PAYROLL SUMMARY REPORT</Data></Cell></Row>\n');
        xmlParts.add('<Row ss:Height="20"><Cell ss:MergeAcross="29" ss:StyleID="metaBar"><Data ss:Type="String">' + escapeXml(metaSummary) + '</Data></Cell></Row>\n');
        xmlParts.add('<Row ss:Height="8"></Row>\n');

        // Group Headers (6 + 4 + 9 + 7 + 4 = 30 cols)
        xmlParts.add('<Row ss:Height="22">\n' +
            '<Cell ss:MergeAcross="5" ss:StyleID="grpEmp"><Data ss:Type="String">EMPLOYEE MASTER DETAILS</Data></Cell>\n' +
            '<Cell ss:MergeAcross="3" ss:StyleID="grpAtt"><Data ss:Type="String">PERIODS &amp; ATTENDANCE</Data></Cell>\n' +
            '<Cell ss:MergeAcross="8" ss:StyleID="grpAct"><Data ss:Type="String">CONSOLIDATED EARNINGS [A]</Data></Cell>\n' +
            '<Cell ss:MergeAcross="6" ss:StyleID="grpDed"><Data ss:Type="String">CONSOLIDATED DEDUCTIONS [B]</Data></Cell>\n' +
            '<Cell ss:MergeAcross="3" ss:StyleID="grpNet"><Data ss:Type="String">RELEASES, REIMBURSEMENTS, NET PAY &amp; CTC</Data></Cell>\n' +
            '</Row>\n');

        // Column Headers
        xmlParts.add('<Row ss:Height="28">\n' +
            xmlHeaderCell('thEmp', 'Sr No') + xmlHeaderCell('thEmp', 'Emp ID') + xmlHeaderCell('thEmp', 'Employee Name') +
            xmlHeaderCell('thEmp', 'Department') + xmlHeaderCell('thEmp', 'PAN') + xmlHeaderCell('thEmp', 'PF UAN') +
            xmlHeaderCell('thAtt', 'Months') + xmlHeaderCell('thAtt', 'Total Days') + xmlHeaderCell('thAtt', 'Payable Days') + xmlHeaderCell('thAtt', 'LOP Days') +
            xmlHeaderCell('thAct', 'Basic Pay') + xmlHeaderCell('thAct', 'HRA') + xmlHeaderCell('thAct', 'Conveyance') +
            xmlHeaderCell('thAct', 'Bucket Allowance') + xmlHeaderCell('thAct', 'Variable Pay') + xmlHeaderCell('thAct', 'Holiday Pay') +
            xmlHeaderCell('thAct', 'Salary Arrears') + xmlHeaderCell('thAct', 'Bonus / Incentive') + xmlHeaderCell('thAct', 'Actual Gross [A]') +
            xmlHeaderCell('thDed', 'PF Employee') + xmlHeaderCell('thDed', 'ESI Employee') + xmlHeaderCell('thDed', 'Prof. Tax (PT)') +
            xmlHeaderCell('thDed', 'TDS (Tax)') + xmlHeaderCell('thDed', 'Loan EMI') + xmlHeaderCell('thDed', 'Hold Salary') + xmlHeaderCell('thDed', 'Total Deductions [B]') +
            xmlHeaderCell('thNet', 'Held Release (+)') + xmlHeaderCell('thNet', 'Reimbursement (+)') +
            xmlHeaderCell('thNet', 'Net Payable (A - B + Add)') + xmlHeaderCell('thNet', 'Total CTC') +
            '</Row>\n');

        Integer sr = 1;
        for (Id empId : orderedEmpIds) {
            EmployeeConsolidatedRow r = empSummaryMap.get(empId);
            String sfx = Math.mod(sr, 2) == 0 ? 'Even' : 'Odd';
            xmlParts.add('<Row ss:Height="20">\n' +
                xmlIntCell('cInt' + sfx, sr) +
                xmlStrCell('cStr' + sfx, r.empId) +
                xmlStrCell('cBoldLeft' + sfx, r.empName) +
                xmlStrCell('cLeft' + sfx, r.dept) +
                xmlStrCell('cStr' + sfx, r.pan) +
                xmlStrCell('cStr' + sfx, r.uan) +
                xmlIntCell('cInt' + sfx, r.periodsCount) +
                xmlIntCell('cInt' + sfx, r.monthDays.intValue()) +
                xmlIntCell('cInt' + sfx, r.workedDays.intValue()) +
                xmlIntCell('cInt' + sfx, r.lopDays.intValue()) +
                xmlNumCell('cNum' + sfx, r.basic) +
                xmlNumCell('cNum' + sfx, r.hra) +
                xmlNumCell('cNum' + sfx, r.conv) +
                xmlNumCell('cNum' + sfx, r.bucket) +
                xmlNumCell('cNum' + sfx, r.varPay) +
                xmlNumCell('cNum' + sfx, r.holidayPay) +
                xmlNumCell('cNum' + sfx, r.arrears) +
                xmlNumCell('cNum' + sfx, r.adhocBonus) +
                xmlNumCell('hlGross', r.actGross) +
                xmlNumCell('cNum' + sfx, r.pfEmployee) +
                xmlNumCell('cNum' + sfx, r.esiEmployee) +
                xmlNumCell('cNum' + sfx, r.pt) +
                xmlNumCell('cNum' + sfx, r.tds) +
                xmlNumCell('cNum' + sfx, r.loan) +
                xmlNumCell('cNum' + sfx, r.hold) +
                xmlNumCell('hlDed', r.totDed) +
                xmlNumCell('cNum' + sfx, r.heldRelease) +
                xmlNumCell('cNum' + sfx, r.reimbursement) +
                xmlNumCell('hlNet', r.netPay) +
                xmlNumCell('hlCtc', r.ctc) +
                '</Row>\n');
            sr++;
        }

        // Totals Row (30 cols)
        xmlParts.add('<Row ss:Height="24">\n' +
            xmlStrCell('totCenter', 'TOTALS') +
            xmlStrCell('totCenter', '') +
            xmlStrCell('totLeft', 'Employees: ' + orderedEmpIds.size()) +
            '<Cell ss:MergeAcross="2" ss:StyleID="totLeft"><Data ss:Type="String"></Data></Cell>\n' +
            xmlIntCell('totInt', payslips.size()) +
            xmlIntCell('totInt', totMonthDays.intValue()) +
            xmlIntCell('totInt', totWorked.intValue()) +
            xmlIntCell('totInt', totLop.intValue()) +
            xmlNumCell('totNum', totBasic) +
            xmlNumCell('totNum', totHra) +
            xmlNumCell('totNum', totConv) +
            xmlNumCell('totNum', totBucket) +
            xmlNumCell('totNum', totVar) +
            xmlNumCell('totNum', totHol) +
            xmlNumCell('totNum', totArr) +
            xmlNumCell('totNum', totBonus) +
            xmlNumCell('totNum', totGross) +
            xmlNumCell('totNum', totPfEmp) +
            xmlNumCell('totNum', totEsiEmp) +
            xmlNumCell('totNum', totPt) +
            xmlNumCell('totNum', totTds) +
            xmlNumCell('totNum', totLoan) +
            xmlNumCell('totNum', totHold) +
            xmlNumCell('totNum', totDed) +
            xmlNumCell('totNum', totHeldRel) +
            xmlNumCell('totNum', totReimb) +
            xmlNumCell('totNet', totNet) +
            xmlNumCell('totNum', totCtc) +
            '</Row>\n');
        xmlParts.add('</Table>\n' + buildWorksheetOptions(5) + '</Worksheet>\n');

        // ── Sheet 2: Chronological Month-by-Month Ledger Breakdown (20 cols) ─────
        xmlParts.add('<Worksheet ss:Name="Monthly Ledger">\n<Table>\n');
        xmlParts.add(buildMonthlyLedgerColumnWidths());
        xmlParts.add('<Row ss:Height="26"><Cell ss:MergeAcross="19" ss:StyleID="titleBar"><Data ss:Type="String">MONTH-BY-MONTH PAYROLL LEDGER BREAKDOWN</Data></Cell></Row>\n');
        xmlParts.add('<Row ss:Height="20"><Cell ss:MergeAcross="19" ss:StyleID="metaBar"><Data ss:Type="String">' + escapeXml('Period Range: ' + displayRange + ' | Total Payslip Entries: ' + payslips.size() + ' | Generated On: ' + generatedOn) + '</Data></Cell></Row>\n');
        xmlParts.add('<Row ss:Height="8"></Row>\n');
        xmlParts.add('<Row ss:Height="26">\n' +
            xmlHeaderCell('thEmp', 'Sr No') + xmlHeaderCell('thEmp', 'Payroll Period') + xmlHeaderCell('thEmp', 'Period Status') +
            xmlHeaderCell('thEmp', 'Emp ID') + xmlHeaderCell('thEmp', 'Employee Name') +
            xmlHeaderCell('thAtt', 'Payable Days') + xmlHeaderCell('thAtt', 'LOP Days') +
            xmlHeaderCell('thAct', 'Bonus / Incentive') + xmlHeaderCell('thAct', 'Actual Gross [A]') +
            xmlHeaderCell('thDed', 'PF (EE)') + xmlHeaderCell('thDed', 'ESI (EE)') + xmlHeaderCell('thDed', 'PT') +
            xmlHeaderCell('thDed', 'TDS') + xmlHeaderCell('thDed', 'Loan EMI') + xmlHeaderCell('thDed', 'Hold Salary') + xmlHeaderCell('thDed', 'Total Ded [B]') +
            xmlHeaderCell('thNet', 'Held Release (+)') + xmlHeaderCell('thNet', 'Reimbursement (+)') +
            xmlHeaderCell('thNet', 'Net Payable') + xmlHeaderCell('thNet', 'Release Status') +
            '</Row>\n');

        Integer mSr = 1;
        for (PeriodChrono pc : matchedPeriods) {
            List<Monthly_Payslip__c> monthSlips = slipsBySerial.get(pc.serial);
            if (monthSlips == null) continue;
            for (Monthly_Payslip__c ps : monthSlips) {
                String sfx = Math.mod(mSr, 2) == 0 ? 'Even' : 'Odd';
                Decimal mDays = val(ps.Total_Days_in_Month__c);
                Decimal wDays = val(ps.Worked_Days__c);
                Decimal lDays = ps.LOP_Days__c != null ? ps.LOP_Days__c : (mDays - wDays);
                Decimal bonus = val(ps.Adhoc_Bonus_Amount__c);
                Decimal gross = val(ps.Actual_Gross_Salary__c);
                Decimal ded = val(ps.Total_Deductions__c);
                Decimal heldRel = val(ps.Held_Salary_Release__c);
                Decimal reimb = val(ps.Reimbursement_Amount__c);
                Decimal net = ps.Net_Payable__c != null ? ps.Net_Payable__c : ((gross - ded) + heldRel + reimb);

                xmlParts.add('<Row ss:Height="20">\n' +
                    xmlIntCell('cInt' + sfx, mSr) +
                    xmlStrCell('cLeft' + sfx, ps.Payroll_Period__r.Name) +
                    xmlStrCell('cStr' + sfx, ps.Payroll_Period__r.Status__c) +
                    xmlStrCell('cStr' + sfx, ps.Employee__r != null ? ps.Employee__r.Employee_Id__c : '') +
                    xmlStrCell('cBoldLeft' + sfx, ps.Employee__r != null ? ps.Employee__r.Name : '') +
                    xmlIntCell('cInt' + sfx, wDays.intValue()) +
                    xmlIntCell('cInt' + sfx, lDays.intValue()) +
                    xmlNumCell('cNum' + sfx, bonus) +
                    xmlNumCell('hlGross', gross) +
                    xmlNumCell('cNum' + sfx, val(ps.EPF_Employee__c)) +
                    xmlNumCell('cNum' + sfx, val(ps.ESI_Employee__c)) +
                    xmlNumCell('cNum' + sfx, val(ps.Professional_Tax__c)) +
                    xmlNumCell('cNum' + sfx, val(ps.TDS__c)) +
                    xmlNumCell('cNum' + sfx, val(ps.Loan_Advance__c)) +
                    xmlNumCell('cNum' + sfx, val(ps.Hold_Salary__c)) +
                    xmlNumCell('hlDed', ded) +
                    xmlNumCell('cNum' + sfx, heldRel) +
                    xmlNumCell('cNum' + sfx, reimb) +
                    xmlNumCell('hlNet', net) +
                    xmlStrCell('cStr' + sfx, ps.Release_Status__c) +
                    '</Row>\n');
                mSr++;
            }
        }

        xmlParts.add('</Table>\n' + buildWorksheetOptions(4) + '</Worksheet>\n</Workbook>');

        String cleanLabel = displayRange.replaceAll('[^a-zA-Z0-9]', '_');
        if (cleanLabel.length() > 45) cleanLabel = cleanLabel.substring(0, 45);
        String fileName = 'Consolidated_Payroll_' + cleanLabel + '.xls';

        return saveExportPayload(
            fileName,
            'application/vnd.ms-excel',
            Blob.valueOf(String.join(xmlParts, '')),
            periodIds[0],
            payslips.size(),
            totNet.setScale(2)
        );
    }

    // ─── Module 4: Statutory Compliance Exports (PF ECR, ESIC, PT, TDS) ──────────

    @AuraEnabled(cacheable=false)
    public static PayrollProcessingService.BankDisbursementPayload generateStatutoryComplianceReport(Id periodId, String reportType) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (periodId == null) {
            throw new AuraHandledException('Payroll Period ID is required.');
        }
        if (String.isBlank(reportType)) {
            reportType = 'PF_ECR_TXT';
        }

        Payroll_Period__c period = [
            SELECT Id, Name, Month__c, Year__c, Status__c
            FROM Payroll_Period__c
            WHERE Id = :periodId
            LIMIT 1
        ];

        Integer mNum = PayrollCalculationService.getMonthNumber(period.Month__c);
        Integer yNum = period.Year__c != null ? (Integer)period.Year__c : Date.today().year();
        String fy = PayrollCalculationService.getFinancialYear(mNum, yNum);
        PayrollCalculationService.StatutoryEffectiveProfile statProfile = PayrollCalculationService.getStatutoryProfileForPeriod(mNum, yNum, fy);

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.UAN_Number__c, Employee__r.ESIC_Number__c, Employee__r.PAN_Number__c,
                   Employee__r.Professional_Tax_State__c, Employee__r.Work_Location__c,
                   Employee__r.Tax_Regime__c, Employee__r.Birthdate, Employee__r.Date_of_joining__c,
                   Employee__r.EPS_Opt_Out__c, Employee__r.Prior_EPS_Member__c,
                   Total_Days_in_Month__c, Worked_Days__c, LOP_Days__c,
                   Basic_Pay__c, Actual_Gross_Salary__c,
                   EPF_Employee__c, PF_Admin_Charges__c, EDLI_Charges__c,
                   EPS_Excluded__c, Employer_EPF_Contribution__c, Employer_EPS_Contribution__c,
                   ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c = :periodId
            ORDER BY Employee__r.Name ASC
        ];

        if (payslips.isEmpty()) {
            throw new AuraHandledException('No payslips found for ' + period.Name + '. Please run payroll first.');
        }

        Map<Id, Decimal> stdBasicMap = loadStandardMonthlyBasicMap(payslips);
        Date periodEnd = Date.newInstance(yNum, mNum, Date.daysInMonth(yNum, mNum));
        String cleanPeriod = period.Name.replaceAll('[^a-zA-Z0-9]', '_');

        if (reportType == 'PF_ECR_TXT') {
            return buildPfEcrTxt(period, cleanPeriod, payslips, statProfile, stdBasicMap, periodEnd);
        } else if (reportType == 'PF_ECR_XLS') {
            return buildPfExcel(period, cleanPeriod, payslips, statProfile, stdBasicMap, periodEnd);
        } else if (reportType == 'ESIC_XLS') {
            return buildEsicExcel(period, cleanPeriod, payslips, statProfile);
        } else if (reportType == 'PT_XLS') {
            return buildPtExcel(period, cleanPeriod, payslips);
        } else if (reportType == 'TDS_XLS') {
            return buildTdsExcel(period, cleanPeriod, payslips, mNum, yNum, fy);
        }

        throw new AuraHandledException('Unsupported compliance report type: ' + reportType);
    }

    /**
     * @description Generates consolidated (multi-month) Statutory Compliance Excel schedules
     * (PF Verification, ESIC, PT, TDS). PF ECR .txt remains strictly monthly per EPFO rules.
     */
    @AuraEnabled(cacheable=false)
    public static PayrollProcessingService.BankDisbursementPayload generateConsolidatedStatutoryComplianceReport(
        Integer fromMonth,
        Integer fromYear,
        Integer toMonth,
        Integer toYear,
        Boolean excludeDraftUnderReview,
        String reportType,
        String rangeLabel
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (String.isBlank(reportType) || reportType == 'PF_ECR_TXT') {
            throw new AuraHandledException('EPFO ECR (.txt) is strictly a monthly filing format. Select an Excel compliance schedule for Consolidated Date Range.');
        }

        List<PeriodChrono> matchedPeriods = getMatchedPeriodsInRange(
            fromMonth, fromYear, toMonth, toYear, excludeDraftUnderReview
        );
        List<Id> periodIds = new List<Id>();
        List<String> periodNames = new List<String>();
        Map<Id, Integer> periodMonthMap = new Map<Id, Integer>();
        Map<Id, Integer> periodYearMap = new Map<Id, Integer>();
        Map<Id, PayrollCalculationService.StatutoryEffectiveProfile> periodProfileMap = new Map<Id, PayrollCalculationService.StatutoryEffectiveProfile>();

        for (PeriodChrono pc : matchedPeriods) {
            periodIds.add(pc.period.Id);
            periodNames.add(pc.period.Name);
            Integer m = PayrollCalculationService.getMonthNumber(pc.period.Month__c);
            Integer y = pc.period.Year__c != null ? (Integer)pc.period.Year__c : Date.today().year();
            String fy = PayrollCalculationService.getFinancialYear(m, y);
            periodMonthMap.put(pc.period.Id, m);
            periodYearMap.put(pc.period.Id, y);
            periodProfileMap.put(pc.period.Id, PayrollCalculationService.getStatutoryProfileForPeriod(m, y, fy));
        }

        List<Monthly_Payslip__c> payslips = [
            SELECT Id, Payroll_Period__c, Employee__c, Employee__r.Name, Employee__r.Employee_Id__c,
                   Employee__r.UAN_Number__c, Employee__r.ESIC_Number__c, Employee__r.PAN_Number__c,
                   Employee__r.Professional_Tax_State__c, Employee__r.Work_Location__c,
                   Employee__r.Tax_Regime__c, Employee__r.Birthdate, Employee__r.Date_of_joining__c,
                   Employee__r.EPS_Opt_Out__c, Employee__r.Prior_EPS_Member__c,
                   Total_Days_in_Month__c, Worked_Days__c, LOP_Days__c,
                   Basic_Pay__c, Actual_Gross_Salary__c,
                   EPF_Employee__c, PF_Admin_Charges__c, EDLI_Charges__c,
                   EPS_Excluded__c, Employer_EPF_Contribution__c, Employer_EPS_Contribution__c,
                   ESI_Employee__c, ESI_Employer_Contribution__c,
                   Professional_Tax__c, TDS__c
            FROM Monthly_Payslip__c
            WHERE Payroll_Period__c IN :periodIds
            ORDER BY Employee__r.Name ASC
        ];

        if (payslips.isEmpty()) {
            throw new AuraHandledException('No payslips found in the selected compliance date range.');
        }

        Map<Id, Decimal> stdBasicMap = loadStandardMonthlyBasicMap(payslips);
        String displayRange = String.isNotBlank(rangeLabel)
            ? rangeLabel
            : (periodNames[0] + ' to ' + periodNames[periodNames.size() - 1]);
        String cleanRange = displayRange.replaceAll('[^a-zA-Z0-9]', '_');
        if (cleanRange.length() > 40) cleanRange = cleanRange.substring(0, 40);
        String metaRange = escapeHtml(displayRange) + ' &nbsp;|&nbsp; Periods: ' + periodIds.size() + ' (' + escapeHtml(String.join(periodNames, ', ')) + ')';

        PeriodChrono endPeriod = matchedPeriods[matchedPeriods.size() - 1];
        Integer endM = periodMonthMap.get(endPeriod.period.Id);
        Integer endY = periodYearMap.get(endPeriod.period.Id);
        String endFy = PayrollCalculationService.getFinancialYear(endM, endY);

        if (reportType == 'PF_ECR_XLS') {
            return buildConsolidatedPfExcel(endPeriod.period.Id, cleanRange, metaRange, payslips, periodProfileMap, stdBasicMap, periodMonthMap, periodYearMap);
        } else if (reportType == 'ESIC_XLS') {
            return buildConsolidatedEsicExcel(endPeriod.period.Id, cleanRange, metaRange, payslips);
        } else if (reportType == 'PT_XLS') {
            return buildConsolidatedPtExcel(endPeriod.period.Id, cleanRange, metaRange, payslips);
        } else if (reportType == 'TDS_XLS') {
            return buildConsolidatedTdsExcel(endPeriod.period.Id, cleanRange, metaRange, payslips, endM, endY, endFy);
        }

        throw new AuraHandledException('Unsupported consolidated compliance report type: ' + reportType);
    }

    private static List<PeriodChrono> getMatchedPeriodsInRange(
        Integer fromMonth,
        Integer fromYear,
        Integer toMonth,
        Integer toYear,
        Boolean excludeDraftUnderReview
    ) {
        if (fromMonth == null || fromYear == null || toMonth == null || toYear == null) {
            throw new AuraHandledException('Start and End Month/Year are required.');
        }
        Integer fromSerial = (fromYear * 100) + fromMonth;
        Integer toSerial = (toYear * 100) + toMonth;
        if (fromSerial > toSerial) {
            throw new AuraHandledException('From Month/Year cannot be after To Month/Year.');
        }

        List<PeriodChrono> matchedPeriods = new List<PeriodChrono>();
        for (Payroll_Period__c pp : [
            SELECT Id, Name, Month__c, Year__c, Status__c
            FROM Payroll_Period__c
            WHERE Year__c >= :fromYear AND Year__c <= :toYear
        ]) {
            if (excludeDraftUnderReview == true && pp.Status__c != 'Paid' && pp.Status__c != 'Released') {
                continue;
            }
            PeriodChrono pc = new PeriodChrono(pp);
            if (pc.serial >= fromSerial && pc.serial <= toSerial) {
                matchedPeriods.add(pc);
            }
        }
        if (matchedPeriods.isEmpty()) {
            throw new AuraHandledException('No payroll periods found in the selected date range.');
        }
        matchedPeriods.sort();
        return matchedPeriods;
    }

    private static Map<Id, Decimal> loadStandardMonthlyBasicMap(List<Monthly_Payslip__c> payslips) {
        Set<Id> empIds = new Set<Id>();
        for (Monthly_Payslip__c ps : payslips) {
            if (ps.Employee__c != null) empIds.add(ps.Employee__c);
        }
        Map<Id, Decimal> res = new Map<Id, Decimal>();
        for (Salary_Details__c sd : [
            SELECT Contact__c, Basic_Pay_PF_Retirement_Benefits__c
            FROM Salary_Details__c
            WHERE Contact__c IN :empIds AND Is_Active__c = true
        ]) {
            if (sd.Basic_Pay_PF_Retirement_Benefits__c != null) {
                res.put(sd.Contact__c, sd.Basic_Pay_PF_Retirement_Benefits__c / 12);
            }
        }
        return res;
    }

    private static Boolean isEpsExcludedForPayslip(
        Monthly_Payslip__c ps,
        Decimal pfCeiling,
        Date periodEnd,
        Map<Id, Decimal> stdBasicMap
    ) {
        if (ps.EPS_Excluded__c == true) return true;
        Decimal refBasic = (stdBasicMap != null && stdBasicMap.containsKey(ps.Employee__c))
            ? stdBasicMap.get(ps.Employee__c)
            : val(ps.Basic_Pay__c);
        PayrollCalculationService.EpsEvaluationResult evalRes = PayrollCalculationService.evaluateEpsStatus(
            ps.Employee__r, refBasic, pfCeiling, periodEnd
        );
        return evalRes.isExcluded;
    }

    private static PayrollProcessingService.BankDisbursementPayload buildPfEcrTxt(
        Payroll_Period__c period,
        String cleanPeriod,
        List<Monthly_Payslip__c> payslips,
        PayrollCalculationService.StatutoryEffectiveProfile statProfile,
        Map<Id, Decimal> stdBasicMap,
        Date periodEnd
    ) {
        Decimal pfCeiling = (statProfile != null && statProfile.effectivePfWageCeiling != null) ? statProfile.effectivePfWageCeiling : 15000;
        Decimal epsRate = (statProfile != null && statProfile.pfEmployerEpsRate != null) ? statProfile.pfEmployerEpsRate : 8.33;

        List<String> lines = new List<String>();
        Decimal totEcrOutflow = 0;

        for (Monthly_Payslip__c ps : payslips) {
            Decimal epfEmp = val(ps.EPF_Employee__c);
            if (epfEmp <= 0) continue;

            Boolean epsExcluded = isEpsExcludedForPayslip(ps, pfCeiling, periodEnd, stdBasicMap);

            String uan = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.UAN_Number__c))
                ? ps.Employee__r.UAN_Number__c.trim() : 'MISSING_UAN';
            String name = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.Name))
                ? ps.Employee__r.Name.replace('#', ' ').trim() : '';

            Long grossWages = val(ps.Actual_Gross_Salary__c).round(System.RoundingMode.HALF_UP);
            Decimal basic = val(ps.Basic_Pay__c);
            Decimal capped = Math.min(basic, pfCeiling);
            Long epfWages = capped.round(System.RoundingMode.HALF_UP);
            Long epsWages = epsExcluded ? 0 : capped.round(System.RoundingMode.HALF_UP);
            Long edliWages = capped.round(System.RoundingMode.HALF_UP);

            Long eeContrib = epfEmp.round(System.RoundingMode.HALF_UP);
            Long epsContrib = epsExcluded ? 0 : (capped * epsRate / 100).round(System.RoundingMode.HALF_UP);
            Long diffContrib = epsExcluded ? eeContrib : Math.max(0, eeContrib - epsContrib);
            Integer ncpDays = (ps.LOP_Days__c != null ? ps.LOP_Days__c : (val(ps.Total_Days_in_Month__c) - val(ps.Worked_Days__c))).intValue();

            lines.add(String.join(new List<String>{
                uan, name,
                String.valueOf(grossWages),
                String.valueOf(epfWages),
                String.valueOf(epsWages),
                String.valueOf(edliWages),
                String.valueOf(eeContrib),
                String.valueOf(epsContrib),
                String.valueOf(diffContrib),
                String.valueOf(ncpDays),
                '0'
            }, '#~#'));

            totEcrOutflow += (eeContrib + epsContrib + diffContrib);
        }

        String content = String.join(lines, '\n');
        return saveExportPayload(
            'EPFO_ECR_' + cleanPeriod + '.txt',
            'text/plain',
            Blob.valueOf(content),
            period.Id,
            lines.size(),
            totEcrOutflow
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildPfExcel(
        Payroll_Period__c period,
        String cleanPeriod,
        List<Monthly_Payslip__c> payslips,
        PayrollCalculationService.StatutoryEffectiveProfile statProfile,
        Map<Id, Decimal> stdBasicMap,
        Date periodEnd
    ) {
        Decimal pfCeiling = (statProfile != null && statProfile.effectivePfWageCeiling != null) ? statProfile.effectivePfWageCeiling : 15000;
        Decimal epsRate = (statProfile != null && statProfile.pfEmployerEpsRate != null) ? statProfile.pfEmployerEpsRate : 8.33;
        Decimal adminRate = (statProfile != null && statProfile.pfAdminRate != null) ? statProfile.pfAdminRate : 0.5;
        Decimal dliRate = (statProfile != null && statProfile.pfDliRate != null) ? statProfile.pfDliRate : 0.5;

        String html = buildExcelHead('PF ECR Schedule');
        html += '<table>\n' +
            '<tr><td colspan="14" class="title-bar">EPFO PROVIDENT FUND (PF) MONTHLY CHALLAN &amp; ECR VERIFICATION SHEET</td></tr>\n' +
            '<tr><td colspan="14" class="meta-bar">Payroll Period: ' + escapeHtml(period.Name) + ' &nbsp;|&nbsp; PF Wage Ceiling: ₹' + fmt(pfCeiling) + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">UAN Number</th><th class="th-emp">EPS Rule</th>' +
            '<th class="th-act">Actual Gross</th><th class="th-act">Basic Pay</th><th class="th-act">PF Capped Wage</th>' +
            '<th class="th-ded">EE EPF (12%)</th><th class="th-att">ER EPS (' + epsRate + '%)</th><th class="th-att">ER EPF Diff</th>' +
            '<th class="th-att">PF Admin (' + adminRate + '%)</th><th class="th-att">EDLI (' + dliRate + '%)</th><th class="th-net">Total Challan</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tBasic = 0, tCap = 0, tEe = 0, tEps = 0, tDiff = 0, tAdm = 0, tEdli = 0, tChallan = 0;

        for (Monthly_Payslip__c ps : payslips) {
            Decimal epfEmp = val(ps.EPF_Employee__c);
            if (epfEmp <= 0) continue;

            Boolean epsExcluded = isEpsExcludedForPayslip(ps, pfCeiling, periodEnd, stdBasicMap);
            Decimal gross = val(ps.Actual_Gross_Salary__c);
            Decimal basic = val(ps.Basic_Pay__c);
            Decimal capped = Math.min(basic, pfCeiling);
            Decimal eps = epsExcluded ? 0 : (capped * epsRate / 100).setScale(2);
            Decimal diff = epsExcluded ? epfEmp : Math.max(0, epfEmp - eps).setScale(2);
            Decimal adm = ps.PF_Admin_Charges__c != null && ps.PF_Admin_Charges__c > 0 ? ps.PF_Admin_Charges__c : (capped * adminRate / 100).setScale(2);
            Decimal edli = ps.EDLI_Charges__c != null && ps.EDLI_Charges__c > 0 ? ps.EDLI_Charges__c : (capped * dliRate / 100).setScale(2);
            Decimal challan = (epfEmp + eps + diff + adm + edli).setScale(2);

            String uan = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.UAN_Number__c)) ? ps.Employee__r.UAN_Number__c : 'MISSING UAN';
            String epsModeLabel = epsExcluded ? 'EPS Exempt (12% EPF)' : 'EPS Active';
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';

            tGross += gross; tBasic += basic; tCap += capped;
            tEe += epfEmp; tEps += eps; tDiff += diff; tAdm += adm; tEdli += edli; tChallan += challan;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Employee_Id__c : '') + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Name : '') + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(uan) + '</td>\n' +
                '<td class="text-center">' + escapeHtml(epsModeLabel) + '</td>\n' +
                tdNum(gross) + tdNum(basic) + tdNum(capped) +
                tdNum(epfEmp) + tdNum(eps) + tdNum(diff) + tdNum(adm) + tdNum(edli) +
                '<td class="highlight-net">' + fmt(challan) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Members: ' + (sr - 1) + '</strong></td><td colspan="2"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-num">' + fmt(tBasic) + '</td><td class="tot-num">' + fmt(tCap) + '</td>' +
            '<td class="tot-num">' + fmt(tEe) + '</td><td class="tot-num">' + fmt(tEps) + '</td><td class="tot-num">' + fmt(tDiff) + '</td>' +
            '<td class="tot-num">' + fmt(tAdm) + '</td><td class="tot-num">' + fmt(tEdli) + '</td><td class="tot-net">' + fmt(tChallan) + '</td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'PF_Challan_Summary_' + cleanPeriod + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            period.Id,
            sr - 1,
            tChallan
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildEsicExcel(
        Payroll_Period__c period,
        String cleanPeriod,
        List<Monthly_Payslip__c> payslips,
        PayrollCalculationService.StatutoryEffectiveProfile statProfile
    ) {
        Decimal esiCeiling = (statProfile != null && statProfile.esicWageCeiling != null) ? statProfile.esicWageCeiling : 21000;

        String html = buildExcelHead('ESIC Contribution');
        html += '<table>\n' +
            '<tr><td colspan="10" class="title-bar">ESIC MONTHLY CONTRIBUTION STATEMENT</td></tr>\n' +
            '<tr><td colspan="10" class="meta-bar">Payroll Period: ' + escapeHtml(period.Name) + ' &nbsp;|&nbsp; ESIC Wage Ceiling: ₹' + fmt(esiCeiling) + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">ESIC IP Number</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th>' +
            '<th class="th-att">Paid Days</th><th class="th-act">Total Monthly Wages</th>' +
            '<th class="th-ded">EE Share (0.75%)</th><th class="th-att">ER Share (3.25%)</th><th class="th-net">Total Contribution</th><th class="th-emp">Reason Code</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tWages = 0, tEe = 0, tEr = 0, tTotal = 0;

        for (Monthly_Payslip__c ps : payslips) {
            Decimal esiEe = val(ps.ESI_Employee__c);
            Decimal esiEr = val(ps.ESI_Employer_Contribution__c);
            if (esiEe <= 0 && esiEr <= 0) continue;

            Decimal wages = val(ps.Actual_Gross_Salary__c);
            Decimal wDays = val(ps.Worked_Days__c);
            Decimal tot = (esiEe + esiEr).setScale(2);
            String ipNo = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.ESIC_Number__c)) ? ps.Employee__r.ESIC_Number__c : 'MISSING ESIC';
            String reasonCode = (wDays <= 0) ? '1 - On Leave / Zero Pay' : '0 - Active';
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';

            tWages += wages; tEe += esiEe; tEr += esiEr; tTotal += tot;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(ipNo) + '</td>\n' +
                '<td class="text-str">' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Employee_Id__c : '') + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Name : '') + '</strong></td>\n' +
                '<td class="text-int">' + wDays.intValue() + '</td>\n' +
                tdNum(wages) + tdNum(esiEe) + tdNum(esiEr) +
                '<td class="highlight-net">' + fmt(tot) + '</td>\n' +
                '<td class="text-center">' + reasonCode + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td colspan="2"></td>' +
            '<td class="text-left"><strong>Insured Persons: ' + (sr - 1) + '</strong></td><td></td>' +
            '<td class="tot-num">' + fmt(tWages) + '</td><td class="tot-num">' + fmt(tEe) + '</td><td class="tot-num">' + fmt(tEr) + '</td>' +
            '<td class="tot-net">' + fmt(tTotal) + '</td><td></td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'ESIC_Contribution_' + cleanPeriod + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            period.Id,
            sr - 1,
            tTotal
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildPtExcel(
        Payroll_Period__c period,
        String cleanPeriod,
        List<Monthly_Payslip__c> payslips
    ) {
        String html = buildExcelHead('PT Schedule');
        html += '<table>\n' +
            '<tr><td colspan="8" class="title-bar">PROFESSIONAL TAX (PT) DEDUCTION SCHEDULE</td></tr>\n' +
            '<tr><td colspan="8" class="meta-bar">Payroll Period: ' + escapeHtml(period.Name) + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">PAN</th>' +
            '<th class="th-emp">Work Location</th><th class="th-emp">PT State</th><th class="th-act">Gross Salary</th><th class="th-ded">PT Deducted</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tPt = 0;
        Map<String, Decimal> stateTotals = new Map<String, Decimal>();

        for (Monthly_Payslip__c ps : payslips) {
            Decimal pt = val(ps.Professional_Tax__c);
            Decimal gross = val(ps.Actual_Gross_Salary__c);
            String state = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.Professional_Tax_State__c))
                ? ps.Employee__r.Professional_Tax_State__c : 'Tamil Nadu';
            String loc = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.Work_Location__c))
                ? ps.Employee__r.Work_Location__c : '';
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';

            tGross += gross; tPt += pt;
            stateTotals.put(state, (stateTotals.containsKey(state) ? stateTotals.get(state) : 0) + pt);

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Employee_Id__c : '') + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Name : '') + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.PAN_Number__c : '') + '</td>\n' +
                '<td class="text-left">' + escapeHtml(loc) + '</td>\n' +
                '<td class="text-left">' + escapeHtml(state) + '</td>\n' +
                tdNum(gross) + '<td class="highlight-ded">' + fmt(pt) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Count: ' + (sr - 1) + '</strong></td><td colspan="3"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-net">' + fmt(tPt) + '</td>\n' +
            '</tr>\n';

        // State-wise summary block
        html += '<tr><td colspan="8" style="height: 16px; background-color: #ffffff; border: none;"></td></tr>\n' +
            '<tr><th colspan="2" class="th-emp">State-Wise PT Summary</th><th class="th-ded">Total PT Payable</th><td colspan="5" style="border:none;"></td></tr>\n';
        for (String st : stateTotals.keySet()) {
            html += '<tr><td colspan="2" class="text-left"><strong>' + escapeHtml(st) + '</strong></td><td class="tot-num">' + fmt(stateTotals.get(st)) + '</td><td colspan="5" style="border:none;"></td></tr>\n';
        }
        html += '</table>\n</body>\n</html>';

        return saveExportPayload(
            'PT_Schedule_' + cleanPeriod + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            period.Id,
            sr - 1,
            tPt
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildTdsExcel(
        Payroll_Period__c period,
        String cleanPeriod,
        List<Monthly_Payslip__c> payslips,
        Integer mNum,
        Integer yNum,
        String fy
    ) {
        Integer targetSerial = (yNum * 100) + mNum;
        Set<Id> empIds = new Set<Id>();
        for (Monthly_Payslip__c ps : payslips) empIds.add(ps.Employee__c);

        // Calculate cumulative FY TDS up to and including selected month
        Map<Id, Decimal> ytdTdsMap = new Map<Id, Decimal>();
        for (Monthly_Payslip__c hist : [
            SELECT Employee__c, TDS__c, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c
            FROM Monthly_Payslip__c
            WHERE Employee__c IN :empIds AND TDS__c > 0
        ]) {
            Integer hm = PayrollCalculationService.getMonthNumber(hist.Payroll_Period__r.Month__c);
            Integer hy = hist.Payroll_Period__r.Year__c != null ? (Integer)hist.Payroll_Period__r.Year__c : 0;
            if (PayrollCalculationService.getFinancialYear(hm, hy) == fy && ((hy * 100) + hm) <= targetSerial) {
                ytdTdsMap.put(hist.Employee__c, (ytdTdsMap.containsKey(hist.Employee__c) ? ytdTdsMap.get(hist.Employee__c) : 0) + hist.TDS__c);
            }
        }

        String html = buildExcelHead('TDS Schedule');
        html += '<table>\n' +
            '<tr><td colspan="8" class="title-bar">INCOME TAX (TDS SEC 192) MONTHLY CHALLAN 281 &amp; YTD SCHEDULE</td></tr>\n' +
            '<tr><td colspan="8" class="meta-bar">Payroll Period: ' + escapeHtml(period.Name) + ' &nbsp;|&nbsp; Financial Year: ' + escapeHtml(fy) + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">PAN Number</th>' +
            '<th class="th-emp">Tax Regime</th><th class="th-act">Monthly Taxable Gross</th><th class="th-ded">Monthly TDS (Sec 192)</th><th class="th-net">Cumulative FY TDS (YTD)</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tTds = 0, tYtd = 0;

        for (Monthly_Payslip__c ps : payslips) {
            Decimal gross = val(ps.Actual_Gross_Salary__c);
            Decimal tds = val(ps.TDS__c);
            Decimal ytd = ytdTdsMap.containsKey(ps.Employee__c) ? ytdTdsMap.get(ps.Employee__c) : tds;
            String pan = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.PAN_Number__c)) ? ps.Employee__r.PAN_Number__c : 'MISSING PAN';
            String regime = (ps.Employee__r != null && String.isNotBlank(ps.Employee__r.Tax_Regime__c)) ? ps.Employee__r.Tax_Regime__c : 'New Regime';
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';

            tGross += gross; tTds += tds; tYtd += ytd;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Employee_Id__c : '') + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(ps.Employee__r != null ? ps.Employee__r.Name : '') + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(pan) + '</td>\n' +
                '<td class="text-center">' + escapeHtml(regime) + '</td>\n' +
                tdNum(gross) + '<td class="highlight-ded">' + fmt(tds) + '</td><td class="highlight-net">' + fmt(ytd) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Count: ' + (sr - 1) + '</strong></td><td colspan="2"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-num">' + fmt(tTds) + '</td><td class="tot-net">' + fmt(tYtd) + '</td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'TDS_Sec192_Schedule_' + cleanPeriod + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            period.Id,
            sr - 1,
            tTds
        );
    }

    // ─── Consolidated Statutory Compliance Builders ───────────────────────────────

    private class ComplianceAggRow {
        public Id empId;
        public String code = '';
        public String name = '';
        public String uan = 'MISSING UAN';
        public String esicNo = 'MISSING ESIC';
        public String pan = 'MISSING PAN';
        public String workLoc = '';
        public String ptState = 'Tamil Nadu';
        public String regime = 'New Regime';
        public Integer monthsCount = 0;
        public Decimal paidDays = 0;
        public Decimal gross = 0;
        public Decimal basic = 0;
        public Decimal pfCapped = 0;
        public Decimal pfEe = 0;
        public Decimal pfEps = 0;
        public Decimal pfDiff = 0;
        public Decimal pfAdm = 0;
        public Decimal pfEdli = 0;
        public Decimal pfChallan = 0;
        public Decimal esiEe = 0;
        public Decimal esiEr = 0;
        public Decimal esiTot = 0;
        public Decimal pt = 0;
        public Decimal tds = 0;
    }

    private static ComplianceAggRow initComplianceAggRow(Monthly_Payslip__c ps) {
        ComplianceAggRow row = new ComplianceAggRow();
        row.empId = ps.Employee__c;
        if (ps.Employee__r != null) {
            row.code = String.isNotBlank(ps.Employee__r.Employee_Id__c) ? ps.Employee__r.Employee_Id__c : '';
            row.name = String.isNotBlank(ps.Employee__r.Name) ? ps.Employee__r.Name : '';
            if (String.isNotBlank(ps.Employee__r.UAN_Number__c)) row.uan = ps.Employee__r.UAN_Number__c;
            if (String.isNotBlank(ps.Employee__r.ESIC_Number__c)) row.esicNo = ps.Employee__r.ESIC_Number__c;
            if (String.isNotBlank(ps.Employee__r.PAN_Number__c)) row.pan = ps.Employee__r.PAN_Number__c;
            if (String.isNotBlank(ps.Employee__r.Work_Location__c)) row.workLoc = ps.Employee__r.Work_Location__c;
            if (String.isNotBlank(ps.Employee__r.Professional_Tax_State__c)) row.ptState = ps.Employee__r.Professional_Tax_State__c;
            if (String.isNotBlank(ps.Employee__r.Tax_Regime__c)) row.regime = ps.Employee__r.Tax_Regime__c;
        }
        return row;
    }

    private static PayrollProcessingService.BankDisbursementPayload buildConsolidatedPfExcel(
        Id publishId,
        String cleanRange,
        String metaRange,
        List<Monthly_Payslip__c> payslips,
        Map<Id, PayrollCalculationService.StatutoryEffectiveProfile> profileMap,
        Map<Id, Decimal> stdBasicMap,
        Map<Id, Integer> periodMonthMap,
        Map<Id, Integer> periodYearMap
    ) {
        Map<Id, ComplianceAggRow> empMap = new Map<Id, ComplianceAggRow>();
        List<Id> orderedIds = new List<Id>();

        for (Monthly_Payslip__c ps : payslips) {
            Decimal epfEmp = val(ps.EPF_Employee__c);
            if (epfEmp <= 0) continue;

            PayrollCalculationService.StatutoryEffectiveProfile sp = profileMap.get(ps.Payroll_Period__c);
            Decimal pfCeiling = (sp != null && sp.effectivePfWageCeiling != null) ? sp.effectivePfWageCeiling : 15000;
            Decimal epsRate = (sp != null && sp.pfEmployerEpsRate != null) ? sp.pfEmployerEpsRate : 8.33;
            Decimal adminRate = (sp != null && sp.pfAdminRate != null) ? sp.pfAdminRate : 0.5;
            Decimal dliRate = (sp != null && sp.pfDliRate != null) ? sp.pfDliRate : 0.5;
            Integer pm = periodMonthMap.get(ps.Payroll_Period__c);
            Integer py = periodYearMap.get(ps.Payroll_Period__c);
            Date pEnd = (pm != null && py != null) ? Date.newInstance(py, pm, Date.daysInMonth(py, pm)) : Date.today();
            Boolean epsExcluded = isEpsExcludedForPayslip(ps, pfCeiling, pEnd, stdBasicMap);

            Decimal basic = val(ps.Basic_Pay__c);
            Decimal capped = Math.min(basic, pfCeiling);
            Decimal eps = epsExcluded ? 0 : (capped * epsRate / 100).setScale(2);
            Decimal diff = epsExcluded ? epfEmp : Math.max(0, epfEmp - eps).setScale(2);
            Decimal adm = ps.PF_Admin_Charges__c != null && ps.PF_Admin_Charges__c > 0 ? ps.PF_Admin_Charges__c : (capped * adminRate / 100).setScale(2);
            Decimal edli = ps.EDLI_Charges__c != null && ps.EDLI_Charges__c > 0 ? ps.EDLI_Charges__c : (capped * dliRate / 100).setScale(2);
            Decimal challan = (epfEmp + eps + diff + adm + edli).setScale(2);

            ComplianceAggRow row = empMap.get(ps.Employee__c);
            if (row == null) {
                row = initComplianceAggRow(ps);
                empMap.put(ps.Employee__c, row);
                orderedIds.add(ps.Employee__c);
            }
            row.monthsCount++;
            row.gross += val(ps.Actual_Gross_Salary__c);
            row.basic += basic;
            row.pfCapped += capped;
            row.pfEe += epfEmp;
            row.pfEps += eps;
            row.pfDiff += diff;
            row.pfAdm += adm;
            row.pfEdli += edli;
            row.pfChallan += challan;
        }

        String html = buildExcelHead('PF Consolidated Summary');
        html += '<table>\n' +
            '<tr><td colspan="14" class="title-bar">EPFO PROVIDENT FUND (PF) CONSOLIDATED SUMMARY SHEET</td></tr>\n' +
            '<tr><td colspan="14" class="meta-bar">Range: ' + metaRange + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">UAN Number</th><th class="th-att">Months</th>' +
            '<th class="th-act">Actual Gross</th><th class="th-act">Basic Pay</th><th class="th-act">PF Capped Wage</th>' +
            '<th class="th-ded">EE EPF</th><th class="th-att">ER EPS</th><th class="th-att">ER EPF Diff</th>' +
            '<th class="th-att">PF Admin</th><th class="th-att">EDLI</th><th class="th-net">Total Challan</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tBasic = 0, tCap = 0, tEe = 0, tEps = 0, tDiff = 0, tAdm = 0, tEdli = 0, tChallan = 0;
        for (Id empId : orderedIds) {
            ComplianceAggRow r = empMap.get(empId);
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
            tGross += r.gross; tBasic += r.basic; tCap += r.pfCapped;
            tEe += r.pfEe; tEps += r.pfEps; tDiff += r.pfDiff; tAdm += r.pfAdm; tEdli += r.pfEdli; tChallan += r.pfChallan;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(r.code) + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(r.name) + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(r.uan) + '</td>\n' +
                '<td class="text-int">' + r.monthsCount + '</td>\n' +
                tdNum(r.gross) + tdNum(r.basic) + tdNum(r.pfCapped) +
                tdNum(r.pfEe) + tdNum(r.pfEps) + tdNum(r.pfDiff) + tdNum(r.pfAdm) + tdNum(r.pfEdli) +
                '<td class="highlight-net">' + fmt(r.pfChallan) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Members: ' + orderedIds.size() + '</strong></td><td colspan="2"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-num">' + fmt(tBasic) + '</td><td class="tot-num">' + fmt(tCap) + '</td>' +
            '<td class="tot-num">' + fmt(tEe) + '</td><td class="tot-num">' + fmt(tEps) + '</td><td class="tot-num">' + fmt(tDiff) + '</td>' +
            '<td class="tot-num">' + fmt(tAdm) + '</td><td class="tot-num">' + fmt(tEdli) + '</td><td class="tot-net">' + fmt(tChallan) + '</td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'PF_Consolidated_' + cleanRange + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            publishId,
            orderedIds.size(),
            tChallan
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildConsolidatedEsicExcel(
        Id publishId,
        String cleanRange,
        String metaRange,
        List<Monthly_Payslip__c> payslips
    ) {
        Map<Id, ComplianceAggRow> empMap = new Map<Id, ComplianceAggRow>();
        List<Id> orderedIds = new List<Id>();

        for (Monthly_Payslip__c ps : payslips) {
            Decimal esiEe = val(ps.ESI_Employee__c);
            Decimal esiEr = val(ps.ESI_Employer_Contribution__c);
            if (esiEe <= 0 && esiEr <= 0) continue;

            ComplianceAggRow row = empMap.get(ps.Employee__c);
            if (row == null) {
                row = initComplianceAggRow(ps);
                empMap.put(ps.Employee__c, row);
                orderedIds.add(ps.Employee__c);
            }
            row.monthsCount++;
            row.paidDays += val(ps.Worked_Days__c);
            row.gross += val(ps.Actual_Gross_Salary__c);
            row.esiEe += esiEe;
            row.esiEr += esiEr;
            row.esiTot += (esiEe + esiEr).setScale(2);
        }

        String html = buildExcelHead('ESIC Consolidated');
        html += '<table>\n' +
            '<tr><td colspan="10" class="title-bar">ESIC CONSOLIDATED CONTRIBUTION STATEMENT</td></tr>\n' +
            '<tr><td colspan="10" class="meta-bar">Range: ' + metaRange + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">ESIC IP Number</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th>' +
            '<th class="th-att">Months</th><th class="th-att">Total Paid Days</th><th class="th-act">Total Wages</th>' +
            '<th class="th-ded">EE Share (0.75%)</th><th class="th-att">ER Share (3.25%)</th><th class="th-net">Total Contribution</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tWages = 0, tEe = 0, tEr = 0, tTotal = 0;
        for (Id empId : orderedIds) {
            ComplianceAggRow r = empMap.get(empId);
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
            tWages += r.gross; tEe += r.esiEe; tEr += r.esiEr; tTotal += r.esiTot;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(r.esicNo) + '</td>\n' +
                '<td class="text-str">' + escapeHtml(r.code) + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(r.name) + '</strong></td>\n' +
                '<td class="text-int">' + r.monthsCount + '</td>\n' +
                '<td class="text-int">' + r.paidDays.intValue() + '</td>\n' +
                tdNum(r.gross) + tdNum(r.esiEe) + tdNum(r.esiEr) +
                '<td class="highlight-net">' + fmt(r.esiTot) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td colspan="2"></td>' +
            '<td class="text-left"><strong>Insured Persons: ' + orderedIds.size() + '</strong></td><td colspan="2"></td>' +
            '<td class="tot-num">' + fmt(tWages) + '</td><td class="tot-num">' + fmt(tEe) + '</td><td class="tot-num">' + fmt(tEr) + '</td>' +
            '<td class="tot-net">' + fmt(tTotal) + '</td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'ESIC_Consolidated_' + cleanRange + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            publishId,
            orderedIds.size(),
            tTotal
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildConsolidatedPtExcel(
        Id publishId,
        String cleanRange,
        String metaRange,
        List<Monthly_Payslip__c> payslips
    ) {
        Map<Id, ComplianceAggRow> empMap = new Map<Id, ComplianceAggRow>();
        List<Id> orderedIds = new List<Id>();
        Map<String, Decimal> stateTotals = new Map<String, Decimal>();

        for (Monthly_Payslip__c ps : payslips) {
            Decimal pt = val(ps.Professional_Tax__c);
            Decimal gross = val(ps.Actual_Gross_Salary__c);

            ComplianceAggRow row = empMap.get(ps.Employee__c);
            if (row == null) {
                row = initComplianceAggRow(ps);
                empMap.put(ps.Employee__c, row);
                orderedIds.add(ps.Employee__c);
            }
            row.monthsCount++;
            row.gross += gross;
            row.pt += pt;
            stateTotals.put(row.ptState, (stateTotals.containsKey(row.ptState) ? stateTotals.get(row.ptState) : 0) + pt);
        }

        String html = buildExcelHead('PT Consolidated Schedule');
        html += '<table>\n' +
            '<tr><td colspan="9" class="title-bar">PROFESSIONAL TAX (PT) CONSOLIDATED DEDUCTION SCHEDULE</td></tr>\n' +
            '<tr><td colspan="9" class="meta-bar">Range: ' + metaRange + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">PAN</th>' +
            '<th class="th-emp">Work Location</th><th class="th-emp">PT State</th><th class="th-att">Months</th>' +
            '<th class="th-act">Total Gross Salary</th><th class="th-ded">Total PT Deducted</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tPt = 0;
        for (Id empId : orderedIds) {
            ComplianceAggRow r = empMap.get(empId);
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
            tGross += r.gross; tPt += r.pt;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(r.code) + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(r.name) + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(r.pan) + '</td>\n' +
                '<td class="text-left">' + escapeHtml(r.workLoc) + '</td>\n' +
                '<td class="text-left">' + escapeHtml(r.ptState) + '</td>\n' +
                '<td class="text-int">' + r.monthsCount + '</td>\n' +
                tdNum(r.gross) + '<td class="highlight-ded">' + fmt(r.pt) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Count: ' + orderedIds.size() + '</strong></td><td colspan="4"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-net">' + fmt(tPt) + '</td>\n' +
            '</tr>\n';

        html += '<tr><td colspan="9" style="height: 16px; background-color: #ffffff; border: none;"></td></tr>\n' +
            '<tr><th colspan="2" class="th-emp">State-Wise PT Summary</th><th class="th-ded">Total PT Payable</th><td colspan="6" style="border:none;"></td></tr>\n';
        for (String st : stateTotals.keySet()) {
            html += '<tr><td colspan="2" class="text-left"><strong>' + escapeHtml(st) + '</strong></td><td class="tot-num">' + fmt(stateTotals.get(st)) + '</td><td colspan="6" style="border:none;"></td></tr>\n';
        }
        html += '</table>\n</body>\n</html>';

        return saveExportPayload(
            'PT_Consolidated_' + cleanRange + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            publishId,
            orderedIds.size(),
            tPt
        );
    }

    private static PayrollProcessingService.BankDisbursementPayload buildConsolidatedTdsExcel(
        Id publishId,
        String cleanRange,
        String metaRange,
        List<Monthly_Payslip__c> payslips,
        Integer endM,
        Integer endY,
        String endFy
    ) {
        Map<Id, ComplianceAggRow> empMap = new Map<Id, ComplianceAggRow>();
        List<Id> orderedIds = new List<Id>();

        for (Monthly_Payslip__c ps : payslips) {
            ComplianceAggRow row = empMap.get(ps.Employee__c);
            if (row == null) {
                row = initComplianceAggRow(ps);
                empMap.put(ps.Employee__c, row);
                orderedIds.add(ps.Employee__c);
            }
            row.monthsCount++;
            row.gross += val(ps.Actual_Gross_Salary__c);
            row.tds += val(ps.TDS__c);
        }

        Integer targetSerial = (endY * 100) + endM;
        Map<Id, Decimal> ytdTdsMap = new Map<Id, Decimal>();
        for (Monthly_Payslip__c hist : [
            SELECT Employee__c, TDS__c, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c
            FROM Monthly_Payslip__c
            WHERE Employee__c IN :empMap.keySet() AND TDS__c > 0
        ]) {
            Integer hm = PayrollCalculationService.getMonthNumber(hist.Payroll_Period__r.Month__c);
            Integer hy = hist.Payroll_Period__r.Year__c != null ? (Integer)hist.Payroll_Period__r.Year__c : 0;
            if (PayrollCalculationService.getFinancialYear(hm, hy) == endFy && ((hy * 100) + hm) <= targetSerial) {
                ytdTdsMap.put(hist.Employee__c, (ytdTdsMap.containsKey(hist.Employee__c) ? ytdTdsMap.get(hist.Employee__c) : 0) + hist.TDS__c);
            }
        }

        String html = buildExcelHead('TDS Consolidated Schedule');
        html += '<table>\n' +
            '<tr><td colspan="9" class="title-bar">INCOME TAX (TDS SEC 192) CONSOLIDATED &amp; YTD SCHEDULE</td></tr>\n' +
            '<tr><td colspan="9" class="meta-bar">Range: ' + metaRange + ' &nbsp;|&nbsp; As-of FY: ' + escapeHtml(endFy) + ' &nbsp;|&nbsp; Generated On: ' + Datetime.now().format('dd-MM-yyyy HH:mm:ss') + '</td></tr>\n' +
            '<tr>\n' +
            '<th class="th-emp">Sr No</th><th class="th-emp">Emp ID</th><th class="th-emp">Employee Name</th><th class="th-emp">PAN Number</th>' +
            '<th class="th-emp">Tax Regime</th><th class="th-att">Months</th><th class="th-act">Range Taxable Gross</th>' +
            '<th class="th-ded">Range TDS (Sec 192)</th><th class="th-net">Cumulative FY TDS (YTD)</th>\n' +
            '</tr>\n';

        Integer sr = 1;
        Decimal tGross = 0, tTds = 0, tYtd = 0;
        for (Id empId : orderedIds) {
            ComplianceAggRow r = empMap.get(empId);
            Decimal ytd = ytdTdsMap.containsKey(empId) ? ytdTdsMap.get(empId) : r.tds;
            String rowCls = Math.mod(sr, 2) == 0 ? 'row-even' : 'row-odd';
            tGross += r.gross; tTds += r.tds; tYtd += ytd;

            html += '<tr class="' + rowCls + '">\n' +
                '<td class="text-center">' + sr + '</td>\n' +
                '<td class="text-str">' + escapeHtml(r.code) + '</td>\n' +
                '<td class="text-left"><strong>' + escapeHtml(r.name) + '</strong></td>\n' +
                '<td class="text-str">' + escapeHtml(r.pan) + '</td>\n' +
                '<td class="text-center">' + escapeHtml(r.regime) + '</td>\n' +
                '<td class="text-int">' + r.monthsCount + '</td>\n' +
                tdNum(r.gross) + '<td class="highlight-ded">' + fmt(r.tds) + '</td><td class="highlight-net">' + fmt(ytd) + '</td>\n' +
                '</tr>\n';
            sr++;
        }

        html += '<tr class="tot-row">\n' +
            '<td class="text-center"><strong>TOTALS</strong></td><td></td>' +
            '<td class="text-left"><strong>Count: ' + orderedIds.size() + '</strong></td><td colspan="3"></td>' +
            '<td class="tot-num">' + fmt(tGross) + '</td><td class="tot-num">' + fmt(tTds) + '</td><td class="tot-net">' + fmt(tYtd) + '</td>\n' +
            '</tr>\n</table>\n</body>\n</html>';

        return saveExportPayload(
            'TDS_Consolidated_' + cleanRange + '.xls',
            'application/vnd.ms-excel',
            Blob.valueOf(html),
            publishId,
            orderedIds.size(),
            tTds
        );
    }

    // ─── Shared Helpers ──────────────────────────────────────────────────────────

    public static PayrollProcessingService.BankDisbursementPayload saveExportPayload(
        String fileName,
        String mimeType,
        Blob fileBlob,
        Id firstPublishLocationId,
        Integer recordCount,
        Decimal totalAmount
    ) {
        PayrollProcessingService.BankDisbursementPayload payload = new PayrollProcessingService.BankDisbursementPayload();
        payload.fileName = fileName;
        payload.fileContentBase64 = EncodingUtil.base64Encode(fileBlob);
        payload.fileType = mimeType;
        payload.recordCount = recordCount;
        payload.totalAmount = totalAmount != null ? totalAmount.setScale(2) : 0;

        ContentVersion cv = new ContentVersion();
        cv.Title = fileName.contains('.') ? fileName.substringBeforeLast('.') : fileName;
        cv.PathOnClient = fileName;
        cv.VersionData = fileBlob;
        if (firstPublishLocationId != null) {
            cv.FirstPublishLocationId = firstPublishLocationId;
        }
        cv.IsMajorVersion = true;
        insert cv;

        ContentVersion insertedCv = [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1];
        payload.contentVersionId = insertedCv.Id;
        payload.contentDocumentId = insertedCv.ContentDocumentId;
        payload.downloadUrl = '/sfc/servlet.shepherd/version/download/' + insertedCv.Id;
        return payload;
    }

    private static String buildExcelHead(String sheetName) {
        return '<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel" xmlns="http://www.w3.org/TR/REC-html40">\n' +
            '<head>\n<meta http-equiv="Content-Type" content="text/html; charset=UTF-8">\n' +
            '<!--[if gte mso 9]><xml><x:ExcelWorkbook><x:ExcelWorksheets><x:ExcelWorksheet><x:Name>' + escapeHtml(sheetName) + '</x:Name><x:WorksheetOptions><x:DisplayGridlines/></x:WorksheetOptions></x:ExcelWorksheet></x:ExcelWorksheets></x:ExcelWorkbook></xml><![endif]-->\n' +
            '<style>\n' +
            '  body { font-family: "Calibri", "Segoe UI", Arial, sans-serif; }\n' +
            '  table { border-collapse: collapse; }\n' +
            '  th, td { border: 1px solid #cbd5e1; padding: 6px 10px; font-size: 10pt; }\n' +
            '  .title-bar { background-color: #0f172a; color: #ffffff; font-size: 13pt; font-weight: bold; text-align: left; padding: 11px; }\n' +
            '  .meta-bar { background-color: #f1f5f9; color: #1e293b; font-size: 10pt; font-weight: bold; padding: 8px 12px; }\n' +
            '  .grp-emp { background-color: #1e3a8a; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-att { background-color: #475569; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-act { background-color: #047857; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-ded { background-color: #b91c1c; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .grp-net { background-color: #6d28d9; color: #ffffff; font-weight: bold; font-size: 10pt; text-align: center; }\n' +
            '  .th-emp { background-color: #1e293b; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-att { background-color: #334155; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-act { background-color: #065f46; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-ded { background-color: #991b1b; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .th-net { background-color: #5b21b6; color: #ffffff; font-weight: bold; font-size: 9pt; text-align: center; }\n' +
            '  .row-even { background-color: #ffffff; }\n' +
            '  .row-odd  { background-color: #f8fafc; }\n' +
            '  .text-left { text-align: left; }\n' +
            '  .text-center { text-align: center; }\n' +
            '  .text-str { mso-number-format: "\\@"; text-align: center; }\n' +
            '  .text-num { text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .text-int { text-align: center; mso-number-format: "0"; }\n' +
            '  .highlight-gross { background-color: #ecfdf5; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-ded { background-color: #fef2f2; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-net { background-color: #ede9fe; color: #4c1d95; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .highlight-ctc { background-color: #f5f3ff; color: #581c87; font-weight: bold; text-align: right; mso-number-format: "#,##0.00"; }\n' +
            '  .tot-row { background-color: #e2e8f0; font-weight: bold; border-top: 2px solid #0f172a; border-bottom: 2px solid #0f172a; }\n' +
            '  .tot-num { text-align: right; mso-number-format: "#,##0.00"; font-weight: bold; }\n' +
            '  .tot-net { text-align: right; background-color: #ddd6fe; color: #4c1d95; font-size: 11pt; font-weight: bold; mso-number-format: "#,##0.00"; }\n' +
            '</style>\n</head>\n<body>\n';
    }

    private static Decimal val(Decimal d) {
        return d != null ? d : 0;
    }

    private static String fmt(Decimal d) {
        return (d != null ? d : 0).setScale(2).toPlainString();
    }

    private static String tdNum(Decimal d) {
        return '<td class="text-num">' + fmt(d) + '</td>\n';
    }

    private static String escapeHtml(String s) {
        if (String.isBlank(s)) return '';
        return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;').replace('"', '&quot;');
    }

    // ─── SpreadsheetML Multi-Sheet Workbook Helpers ──────────────────────────────

    private static String escapeXml(String s) {
        if (String.isBlank(s)) return '';
        return s.replace('&', '&amp;')
            .replace('<', '&lt;')
            .replace('>', '&gt;')
            .replace('"', '&quot;')
            .replace('\'', '&apos;');
    }

    private static String xmlHeaderCell(String styleId, String label) {
        return '<Cell ss:StyleID="' + styleId + '"><Data ss:Type="String">' + escapeXml(label) + '</Data></Cell>';
    }

    private static String xmlStrCell(String styleId, String value) {
        return '<Cell ss:StyleID="' + styleId + '"><Data ss:Type="String">' + escapeXml(value) + '</Data></Cell>';
    }

    private static String xmlIntCell(String styleId, Integer value) {
        return '<Cell ss:StyleID="' + styleId + '"><Data ss:Type="Number">' + String.valueOf(value != null ? value : 0) + '</Data></Cell>';
    }

    private static String xmlNumCell(String styleId, Decimal value) {
        return '<Cell ss:StyleID="' + styleId + '"><Data ss:Type="Number">' + fmt(value) + '</Data></Cell>';
    }

    private static String xmlBorders() {
        return '<Borders>' +
            '<Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '<Border ss:Position="Left" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '<Border ss:Position="Right" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '<Border ss:Position="Top" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '</Borders>';
    }

    private static String xmlTotBorders() {
        return '<Borders>' +
            '<Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="2" ss:Color="#0F172A"/>' +
            '<Border ss:Position="Left" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '<Border ss:Position="Right" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#CBD5E1"/>' +
            '<Border ss:Position="Top" ss:LineStyle="Continuous" ss:Weight="2" ss:Color="#0F172A"/>' +
            '</Borders>';
    }

    private static String buildStyleDef(String id, String hAlign, String bgColor, String fontColor, Integer fontSize, Boolean isBold, String numFmt, Boolean isTot) {
        String s = '<Style ss:ID="' + id + '">' +
            '<Alignment ss:Horizontal="' + hAlign + '" ss:Vertical="Center" ss:WrapText="1"/>' +
            (isTot ? xmlTotBorders() : xmlBorders()) +
            '<Font ss:FontName="Calibri" ss:Size="' + fontSize + '" ss:Color="' + fontColor + '"' + (isBold ? ' ss:Bold="1"' : '') + '/>' +
            '<Interior ss:Color="' + bgColor + '" ss:Pattern="Solid"/>';
        if (String.isNotBlank(numFmt)) {
            s += '<NumberFormat ss:Format="' + numFmt + '"/>';
        }
        return s + '</Style>\n';
    }

    private static String buildSpreadsheetMlWorkbookStart() {
        List<String> s = new List<String>();
        s.add('<?xml version="1.0" encoding="UTF-8"?>\n');
        s.add('<?mso-application progid="Excel.Sheet"?>\n');
        s.add('<Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">\n');
        s.add('<Styles>\n');
        s.add('<Style ss:ID="Default" ss:Name="Normal"><Alignment ss:Vertical="Center"/><Font ss:FontName="Calibri" ss:Size="10" ss:Color="#0F172A"/></Style>\n');
        s.add(buildStyleDef('titleBar', 'Left', '#0F172A', '#FFFFFF', 13, true, '', false));
        s.add(buildStyleDef('metaBar', 'Left', '#F1F5F9', '#1E293B', 10, true, '', false));

        s.add(buildStyleDef('grpEmp', 'Center', '#1E3A8A', '#FFFFFF', 10, true, '', false));
        s.add(buildStyleDef('grpAtt', 'Center', '#475569', '#FFFFFF', 10, true, '', false));
        s.add(buildStyleDef('grpAct', 'Center', '#047857', '#FFFFFF', 10, true, '', false));
        s.add(buildStyleDef('grpDed', 'Center', '#B91C1C', '#FFFFFF', 10, true, '', false));
        s.add(buildStyleDef('grpNet', 'Center', '#6D28D9', '#FFFFFF', 10, true, '', false));

        s.add(buildStyleDef('thEmp', 'Center', '#1E293B', '#FFFFFF', 9, true, '', false));
        s.add(buildStyleDef('thAtt', 'Center', '#334155', '#FFFFFF', 9, true, '', false));
        s.add(buildStyleDef('thAct', 'Center', '#065F46', '#FFFFFF', 9, true, '', false));
        s.add(buildStyleDef('thDed', 'Center', '#991B1B', '#FFFFFF', 9, true, '', false));
        s.add(buildStyleDef('thNet', 'Center', '#5B21B6', '#FFFFFF', 9, true, '', false));

        for (String alt : new List<String>{ 'Even', 'Odd' }) {
            String bg = alt == 'Even' ? '#FFFFFF' : '#F8FAFC';
            s.add(buildStyleDef('cStr' + alt, 'Center', bg, '#0F172A', 10, false, '@', false));
            s.add(buildStyleDef('cLeft' + alt, 'Left', bg, '#0F172A', 10, false, '', false));
            s.add(buildStyleDef('cBoldLeft' + alt, 'Left', bg, '#0F172A', 10, true, '', false));
            s.add(buildStyleDef('cInt' + alt, 'Center', bg, '#0F172A', 10, false, '0', false));
            s.add(buildStyleDef('cNum' + alt, 'Right', bg, '#0F172A', 10, false, '#,##0.00', false));
        }

        s.add(buildStyleDef('hlGross', 'Right', '#ECFDF5', '#065F46', 10, true, '#,##0.00', false));
        s.add(buildStyleDef('hlDed', 'Right', '#FEF2F2', '#991B1B', 10, true, '#,##0.00', false));
        s.add(buildStyleDef('hlNet', 'Right', '#EDE9FE', '#4C1D95', 10, true, '#,##0.00', false));
        s.add(buildStyleDef('hlCtc', 'Right', '#F5F3FF', '#581C87', 10, true, '#,##0.00', false));

        s.add(buildStyleDef('totCenter', 'Center', '#E2E8F0', '#0F172A', 10, true, '', true));
        s.add(buildStyleDef('totLeft', 'Left', '#E2E8F0', '#0F172A', 10, true, '', true));
        s.add(buildStyleDef('totInt', 'Center', '#E2E8F0', '#0F172A', 10, true, '0', true));
        s.add(buildStyleDef('totNum', 'Right', '#E2E8F0', '#0F172A', 10, true, '#,##0.00', true));
        s.add(buildStyleDef('totNet', 'Right', '#DDD6FE', '#4C1D95', 11, true, '#,##0.00', true));

        s.add('</Styles>\n');
        return String.join(s, '');
    }

    private static String buildConsolidatedSummaryColumnWidths() {
        List<Integer> widths = new List<Integer>{
            45, 78, 155, 95, 92, 102,
            58, 68, 76, 65,
            88, 78, 78, 92, 82, 78, 84, 92, 96,
            84, 84, 82, 82, 78, 82, 102,
            88, 96, 114, 96
        };
        List<String> cols = new List<String>();
        for (Integer w : widths) {
            cols.add('<Column ss:AutoFitWidth="0" ss:Width="' + w + '"/>\n');
        }
        return String.join(cols, '');
    }

    private static String buildMonthlyLedgerColumnWidths() {
        List<Integer> widths = new List<Integer>{
            45, 165, 92, 78, 155,
            76, 65,
            92, 96,
            80, 80, 74, 78, 78, 82, 96,
            88, 96, 102, 95
        };
        List<String> cols = new List<String>();
        for (Integer w : widths) {
            cols.add('<Column ss:AutoFitWidth="0" ss:Width="' + w + '"/>\n');
        }
        return String.join(cols, '');
    }

    private static String buildWorksheetOptions(Integer freezeRows) {
        return '<WorksheetOptions xmlns="urn:schemas-microsoft-com:office:excel">\n' +
            '<FreezePanes/>\n<FrozenNoSplit/>\n' +
            '<SplitHorizontal>' + freezeRows + '</SplitHorizontal>\n' +
            '<TopRowBottomPane>' + freezeRows + '</TopRowBottomPane>\n' +
            '</WorksheetOptions>\n';
    }
}
