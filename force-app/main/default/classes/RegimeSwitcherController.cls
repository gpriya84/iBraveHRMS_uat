/**
 * @description Controller for hrmsRegimeSwitcher LWC
 * Implements interactive ClearTax-style tax comparison, regime recommendation,
 * April annual declaration window management, and strict regime locking.
 */
public WITHOUT SHARING class RegimeSwitcherController {
    
    public class RegimeComparison {
        @AuraEnabled public Decimal taxableIncome;
        @AuraEnabled public Decimal annualTax;
        @AuraEnabled public Decimal monthlyTDS;
        @AuraEnabled public Decimal savings;
        @AuraEnabled public String recommendedRegime;
    }

    public class ClearTaxComparison {
        @AuraEnabled public Decimal salaryIncome { get; set; }
        @AuraEnabled public Decimal freelanceIncome { get; set; }
        @AuraEnabled public Decimal savingsInterest { get; set; }
        @AuraEnabled public Decimal stdDeductionOld { get; set; }
        @AuraEnabled public Decimal stdDeductionNew { get; set; }
        @AuraEnabled public Decimal taxableSalaryOld { get; set; }
        @AuraEnabled public Decimal taxableSalaryNew { get; set; }
        @AuraEnabled public Decimal grossTotalIncomeOld { get; set; }
        @AuraEnabled public Decimal grossTotalIncomeNew { get; set; }
        
        // Deductions breakdown
        @AuraEnabled public Decimal sec80COld { get; set; }
        @AuraEnabled public Decimal sec80CNew { get; set; }
        @AuraEnabled public Decimal sec80DOld { get; set; }
        @AuraEnabled public Decimal sec80DNew { get; set; }
        @AuraEnabled public Decimal homeLoanInterestOld { get; set; }
        @AuraEnabled public Decimal homeLoanInterestNew { get; set; }
        @AuraEnabled public Decimal npsOld { get; set; }
        @AuraEnabled public Decimal npsNew { get; set; }
        @AuraEnabled public Decimal sec80TTAOld { get; set; }
        @AuraEnabled public Decimal sec80TTANew { get; set; }
        @AuraEnabled public Decimal rentPaid { get; set; }
        @AuraEnabled public Decimal hraExemptionOld { get; set; }
        @AuraEnabled public Decimal hraExemptionNew { get; set; }
        @AuraEnabled public Decimal totalDeductionsOld { get; set; }
        @AuraEnabled public Decimal totalDeductionsNew { get; set; }
        
        // Taxable Income
        @AuraEnabled public Decimal taxableIncomeOld { get; set; }
        @AuraEnabled public Decimal taxableIncomeNew { get; set; }
        
        // Tax Details
        @AuraEnabled public Decimal basicTaxOld { get; set; }
        @AuraEnabled public Decimal basicTaxNew { get; set; }
        @AuraEnabled public Decimal rebate87AOld { get; set; }
        @AuraEnabled public Decimal rebate87ANew { get; set; }
        @AuraEnabled public Decimal cessOld { get; set; }
        @AuraEnabled public Decimal cessNew { get; set; }
        @AuraEnabled public Decimal totalTaxOld { get; set; }
        @AuraEnabled public Decimal totalTaxNew { get; set; }
        @AuraEnabled public Decimal monthlyTdsOld { get; set; }
        @AuraEnabled public Decimal monthlyTdsNew { get; set; }
        
        // Verdict
        @AuraEnabled public String recommendedRegime { get; set; }
        @AuraEnabled public Decimal annualSavings { get; set; }
        @AuraEnabled public Decimal monthlySavings { get; set; }
        @AuraEnabled public String recommendationSummary { get; set; }
    }

    public class PortalDataResult {
        @AuraEnabled public Boolean success { get; set; }
        @AuraEnabled public String error { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String employeeId { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String financialYear { get; set; }
        @AuraEnabled public Boolean isAprilWindow { get; set; }
        @AuraEnabled public Boolean isRegimeLocked { get; set; }
        @AuraEnabled public String currentRegime { get; set; }
        @AuraEnabled public String confirmedDateStr { get; set; }
        @AuraEnabled public String lockBannerMessage { get; set; }
        @AuraEnabled public Decimal annualGross { get; set; }
        @AuraEnabled public Decimal basicAnnual { get; set; }
        @AuraEnabled public Decimal hraAnnual { get; set; }
        @AuraEnabled public ClearTaxComparison comparison { get; set; }
        @AuraEnabled public Tax_Declaration__c declaration { get; set; }
        @AuraEnabled public Decimal input80C { get; set; }
        @AuraEnabled public Decimal input80D { get; set; }
        @AuraEnabled public Decimal inputHomeLoan { get; set; }
        @AuraEnabled public Decimal inputNps { get; set; }
        @AuraEnabled public Decimal inputRent { get; set; }
        @AuraEnabled public Decimal inputFreelance { get; set; }
        @AuraEnabled public Decimal inputSavings { get; set; }
    }

    /**
     * @description Fetches initial data and ClearTax comparison for the logged-in employee.
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getInitialData() {
        Map<String, Object> result = new Map<String, Object>();
        try {
            PortalDataResult portalData = getPortalTaxData(null, null, null, null, null, null, null, null);
            if (!portalData.success) {
                result.put('success', false);
                result.put('error', portalData.error);
                return result;
            }

            result.put('success', true);
            result.put('financialYear', portalData.financialYear);
            result.put('isAprilWindow', portalData.isAprilWindow);
            result.put('isRegimeLocked', portalData.isRegimeLocked);
            result.put('currentRegime', portalData.currentRegime);
            result.put('confirmedDateStr', portalData.confirmedDateStr);
            result.put('lockBannerMessage', portalData.lockBannerMessage);
            result.put('annualGross', portalData.annualGross);
            result.put('portalData', portalData);
            result.put('comparison', portalData.comparison);

            // Backward compatibility for existing simple cards
            RegimeComparison oldComp = new RegimeComparison();
            oldComp.taxableIncome = portalData.comparison.taxableIncomeOld;
            oldComp.annualTax = portalData.comparison.totalTaxOld;
            oldComp.monthlyTDS = portalData.comparison.monthlyTdsOld;
            result.put('oldRegime', oldComp);

            RegimeComparison newComp = new RegimeComparison();
            newComp.taxableIncome = portalData.comparison.taxableIncomeNew;
            newComp.annualTax = portalData.comparison.totalTaxNew;
            newComp.monthlyTDS = portalData.comparison.monthlyTdsNew;
            result.put('newRegime', newComp);

            result.put('contact', new Map<String, Object>{
                'Tax_Regime__c' => portalData.currentRegime,
                'Name' => portalData.employeeName
            });

            return result;
        } catch (Exception e) {
            result.put('success', false);
            result.put('error', 'System Error: ' + e.getMessage() + ' (Line ' + e.getLineNumber() + ')');
            return result;
        }
    }

    /**
     * @description Core method providing full ClearTax simulation data.
     */
    @AuraEnabled
    public static PortalDataResult getPortalTaxData(
        String financialYear,
        Decimal custom80C,
        Decimal custom80D,
        Decimal customHomeLoan,
        Decimal customNps,
        Decimal customRent,
        Decimal customFreelance,
        Decimal customSavings
    ) {
        PortalDataResult result = new PortalDataResult();
        try {
            if (String.isBlank(financialYear)) {
                financialYear = PayrollCalculationService.getCurrentFinancialYear();
            }
            result.financialYear = financialYear;

            Id currentUserId = UserInfo.getUserId();
            User u = [SELECT ContactId, Name FROM User WHERE Id = :currentUserId LIMIT 1];
            Id contactId = u.ContactId;
            if (contactId == null) {
                List<Contact> fallback = [SELECT Id FROM Contact WHERE Name = :u.Name LIMIT 1];
                if (!fallback.isEmpty()) {
                    contactId = fallback[0].Id;
                }
            }

            if (contactId == null) {
                result.success = false;
                result.error = 'No Contact linked to current user (' + u.Name + ').';
                return result;
            }

            Contact con = [
                SELECT Id, Name, Employee_Id__c, User_Department__c, Tax_Regime__c, Professional_Tax_State__c 
                FROM Contact 
                WHERE Id = :contactId 
                LIMIT 1
            ];

            result.employeeName = con.Name;
            result.employeeId = con.Employee_Id__c != null ? con.Employee_Id__c : '-';
            result.department = con.User_Department__c != null ? con.User_Department__c : '-';
            result.currentRegime = con.Tax_Regime__c != null ? con.Tax_Regime__c : 'New Regime';

            // Fetch active salary
            List<Salary_Details__c> salaries = [
                SELECT Id, Gross_Salary__c, Gross_Salary_Annual__c, Total_CTC__c,
                       Basic_Pay_PF_Retirement_Benefits__c, House_Rent_Allowance_HRA__c
                FROM Salary_Details__c 
                WHERE Contact__c = :con.Id AND Is_Active__c = true 
                LIMIT 1
            ];

            if (salaries.isEmpty()) {
                result.success = false;
                result.error = 'No active Salary Details found for ' + con.Name + '. Please contact HR.';
                return result;
            }

            Salary_Details__c sd = salaries[0];
            Decimal annualGross = sd.Gross_Salary_Annual__c != null ? sd.Gross_Salary_Annual__c : (sd.Gross_Salary__c != null ? sd.Gross_Salary__c : 0);
            result.annualGross = annualGross;
            result.basicAnnual = sd.Basic_Pay_PF_Retirement_Benefits__c != null ? sd.Basic_Pay_PF_Retirement_Benefits__c : (annualGross * 0.40);
            result.hraAnnual = sd.House_Rent_Allowance_HRA__c != null ? sd.House_Rent_Allowance_HRA__c : (annualGross * 0.20);

            // Fetch Tax Declaration for this FY
            List<Tax_Declaration__c> decls = [
                SELECT Id, Status__c, Tax_Regime__c, Section_80C_Total__c, Section_80D_Total__c,
                       Home_Loan_Interest__c, NPS_80CCD_1B__c, Rent_Paid_Annual__c,
                       ELSS__c, PPF__c, LIC__c, Mediclaim_Self__c, Mediclaim_Parents__c,
                       Reviewed_Date__c, LastModifiedDate
                FROM Tax_Declaration__c
                WHERE (Employee__c = :currentUserId OR Employee__r.ContactId = :contactId)
                  AND Financial_Year__c = :financialYear
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];

            Tax_Declaration__c td = decls.isEmpty() ? null : decls[0];
            result.declaration = td;

            // Check April Window & Locking Status
            Integer curMonth = Date.today().month();
            result.isAprilWindow = (curMonth == 4);

            Boolean isLocked = false;
            String confirmedDateStr = '';
            if (td != null && (td.Status__c == 'Submitted' || td.Status__c == 'Approved')) {
                isLocked = true;
                if (String.isNotBlank(td.Tax_Regime__c)) {
                    result.currentRegime = td.Tax_Regime__c;
                }
                Datetime dt = td.Reviewed_Date__c != null ? td.Reviewed_Date__c : td.LastModifiedDate;
                confirmedDateStr = dt.format('dd-MMM-yyyy hh:mm a');
            }

            result.isRegimeLocked = isLocked;
            result.confirmedDateStr = confirmedDateStr;
            if (isLocked) {
                result.lockBannerMessage = '🔒 Regime Confirmed & Locked: You have confirmed the ' + result.currentRegime + 
                    ' for FY ' + financialYear + ' on ' + confirmedDateStr + 
                    '. In accordance with CBDT Section 115BAC, this choice is locked with the employer for the entire financial year.';
            } else {
                result.lockBannerMessage = '📅 Annual Tax Declaration Window: Review your ClearTax comparison below, choose your regime, and confirm for FY ' + financialYear + '.';
            }

            // Determine values to run comparison
            Decimal input80C = (custom80C != null && custom80C > 0) ? custom80C : (td != null && td.Section_80C_Total__c != null ? td.Section_80C_Total__c : (custom80C != null ? custom80C : 0));
            Decimal input80D = (custom80D != null && custom80D > 0) ? custom80D : (td != null && td.Section_80D_Total__c != null ? td.Section_80D_Total__c : (custom80D != null ? custom80D : 0));
            Decimal inputHomeLoan = (customHomeLoan != null && customHomeLoan > 0) ? customHomeLoan : (td != null && td.Home_Loan_Interest__c != null ? td.Home_Loan_Interest__c : (customHomeLoan != null ? customHomeLoan : 0));
            Decimal inputNps = (customNps != null && customNps > 0) ? customNps : (td != null && td.NPS_80CCD_1B__c != null ? td.NPS_80CCD_1B__c : (customNps != null ? customNps : 0));
            Decimal inputRent = (customRent != null && customRent > 0) ? customRent : (td != null && td.Rent_Paid_Annual__c != null ? td.Rent_Paid_Annual__c : (customRent != null ? customRent : 0));
            Decimal inputFreelance = customFreelance != null ? customFreelance : 0;
            Decimal inputSavings = customSavings != null ? customSavings : 0;

            result.input80C = input80C;
            result.input80D = input80D;
            result.inputHomeLoan = inputHomeLoan;
            result.inputNps = inputNps;
            result.inputRent = inputRent;
            result.inputFreelance = inputFreelance;
            result.inputSavings = inputSavings;

            result.comparison = computeClearTaxComparison(annualGross, result.basicAnnual, result.hraAnnual, financialYear,
                input80C, input80D, inputHomeLoan, inputNps, inputRent, inputFreelance, inputSavings);

            result.success = true;
            return result;
        } catch (Exception e) {
            result.success = false;
            result.error = e.getMessage() + ' (Line ' + e.getLineNumber() + ')';
            return result;
        }
    }

    /**
     * @description Computes full side-by-side ClearTax comparison table matching Indian Tax Law.
     */
    public static ClearTaxComparison computeClearTaxComparison(
        Decimal salaryGross,
        Decimal basicAnnual,
        Decimal hraAnnual,
        String financialYear,
        Decimal sec80CInput,
        Decimal sec80DInput,
        Decimal homeLoanInput,
        Decimal npsInput,
        Decimal rentPaidInput,
        Decimal freelanceInput,
        Decimal savingsInterestInput
    ) {
        ClearTaxComparison comp = new ClearTaxComparison();
        comp.salaryIncome = salaryGross != null ? salaryGross : 0;
        comp.freelanceIncome = freelanceInput != null ? freelanceInput : 0;
        comp.savingsInterest = savingsInterestInput != null ? savingsInterestInput : 0;
        comp.rentPaid = rentPaidInput != null ? rentPaidInput : 0;

        // Standard Deductions: Old = ₹50,000, New = ₹75,000 (FY 2025-26 & FY 2026-27 Budget)
        comp.stdDeductionOld = 50000;
        comp.stdDeductionNew = 75000;

        comp.taxableSalaryOld = Math.max(0, comp.salaryIncome - comp.stdDeductionOld);
        comp.taxableSalaryNew = Math.max(0, comp.salaryIncome - comp.stdDeductionNew);

        comp.grossTotalIncomeOld = comp.taxableSalaryOld + comp.freelanceIncome + comp.savingsInterest;
        comp.grossTotalIncomeNew = comp.taxableSalaryNew + comp.freelanceIncome + comp.savingsInterest;

        // Deductions under Old Regime
        comp.sec80COld = Math.min(sec80CInput != null ? sec80CInput : 0, 150000);
        comp.sec80DOld = Math.min(sec80DInput != null ? sec80DInput : 0, 75000);
        comp.homeLoanInterestOld = Math.min(homeLoanInput != null ? homeLoanInput : 0, 200000);
        comp.npsOld = Math.min(npsInput != null ? npsInput : 0, 50000);
        comp.sec80TTAOld = Math.min(comp.savingsInterest, 10000);

        // HRA Exemption calculation (Min of: actual HRA, rent - 10% basic, 40/50% basic)
        Decimal hraExempt = 0;
        if (comp.rentPaid > 0 && basicAnnual > 0) {
            Decimal rentMinusTenPct = comp.rentPaid - (0.10 * basicAnnual);
            if (rentMinusTenPct > 0) {
                hraExempt = Math.min(rentMinusTenPct, hraAnnual != null ? hraAnnual : 0);
            }
        }
        comp.hraExemptionOld = hraExempt.setScale(2);

        comp.totalDeductionsOld = comp.sec80COld + comp.sec80DOld + comp.homeLoanInterestOld + comp.npsOld + comp.sec80TTAOld + comp.hraExemptionOld;

        // Under New Regime: Deductions are 0
        comp.sec80CNew = 0;
        comp.sec80DNew = 0;
        comp.homeLoanInterestNew = 0;
        comp.npsNew = 0;
        comp.sec80TTANew = 0;
        comp.hraExemptionNew = 0;
        comp.totalDeductionsNew = 0;

        // Taxable Income
        comp.taxableIncomeOld = Math.max(0, comp.grossTotalIncomeOld - comp.totalDeductionsOld);
        comp.taxableIncomeNew = Math.max(0, comp.grossTotalIncomeNew - comp.totalDeductionsNew);

        // Calculate Old Regime Tax
        Decimal oldBaseTax = calculateOldRegimeBaseTax(comp.taxableIncomeOld);
        Decimal rebate87AOld = 0;
        if (comp.taxableIncomeOld <= 500000) {
            rebate87AOld = oldBaseTax;
            oldBaseTax = 0;
        }
        comp.basicTaxOld = oldBaseTax;
        comp.rebate87AOld = rebate87AOld;
        comp.cessOld = (oldBaseTax * 0.04).setScale(2);
        comp.totalTaxOld = (oldBaseTax + comp.cessOld).setScale(2);
        comp.monthlyTdsOld = (comp.totalTaxOld / 12).setScale(2);

        // Calculate New Regime Tax (Budget 2024 Slabs: 0-4L: Nil, 4-8L: 5%, 8-12L: 10%, 12-16L: 15%, 16-20L: 20%, 20-24L: 25%, >24L: 30%)
        Decimal newBaseTax = calculateNewRegimeBaseTax(comp.taxableIncomeNew);
        Decimal rebate87ANew = 0;
        // Rebate 87A under New Regime gives Nil tax up to ₹12 Lakh
        if (comp.taxableIncomeNew <= 1200000) {
            rebate87ANew = newBaseTax;
            newBaseTax = 0;
        }
        comp.basicTaxNew = newBaseTax;
        comp.rebate87ANew = rebate87ANew;
        comp.cessNew = (newBaseTax * 0.04).setScale(2);
        comp.totalTaxNew = (newBaseTax + comp.cessNew).setScale(2);
        comp.monthlyTdsNew = (comp.totalTaxNew / 12).setScale(2);

        // Comparison & Verdict
        if (comp.totalTaxNew <= comp.totalTaxOld) {
            comp.recommendedRegime = 'New Regime';
            comp.annualSavings = (comp.totalTaxOld - comp.totalTaxNew).setScale(2);
            comp.monthlySavings = (comp.annualSavings / 12).setScale(2);
            comp.recommendationSummary = 'In this case, the NEW REGIME proves to be more beneficial! You save ₹' + 
                comp.annualSavings.setScale(0).toPlainString() + ' annually (₹' + comp.monthlySavings.setScale(0).toPlainString() + ' lower monthly TDS).';
        } else {
            comp.recommendedRegime = 'Old Regime';
            comp.annualSavings = (comp.totalTaxNew - comp.totalTaxOld).setScale(2);
            comp.monthlySavings = (comp.annualSavings / 12).setScale(2);
            comp.recommendationSummary = 'In this case, the OLD REGIME proves to be more beneficial! With your deductions totaling ₹' + 
                comp.totalDeductionsOld.setScale(0).toPlainString() + ', you save ₹' + comp.annualSavings.setScale(0).toPlainString() + ' annually (₹' + comp.monthlySavings.setScale(0).toPlainString() + ' lower monthly TDS).';
        }

        return comp;
    }

    private static Decimal calculateOldRegimeBaseTax(Decimal taxableIncome) {
        if (taxableIncome == null || taxableIncome <= 250000) return 0;
        Decimal tax = 0;
        if (taxableIncome > 1000000) {
            tax += (taxableIncome - 1000000) * 0.30;
            tax += 500000 * 0.20; // 5L to 10L
            tax += 250000 * 0.05; // 2.5L to 5L
        } else if (taxableIncome > 500000) {
            tax += (taxableIncome - 500000) * 0.20;
            tax += 250000 * 0.05;
        } else if (taxableIncome > 250000) {
            tax += (taxableIncome - 250000) * 0.05;
        }
        return tax;
    }

    private static Decimal calculateNewRegimeBaseTax(Decimal taxableIncome) {
        if (taxableIncome == null || taxableIncome <= 400000) return 0;
        Decimal tax = 0;
        if (taxableIncome > 2400000) {
            tax += (taxableIncome - 2400000) * 0.30;
            tax += 400000 * 0.25; // 20L - 24L
            tax += 400000 * 0.20; // 16L - 20L
            tax += 400000 * 0.15; // 12L - 16L
            tax += 400000 * 0.10; // 8L - 12L
            tax += 400000 * 0.05; // 4L - 8L
        } else if (taxableIncome > 2000000) {
            tax += (taxableIncome - 2000000) * 0.25;
            tax += 400000 * 0.20;
            tax += 400000 * 0.15;
            tax += 400000 * 0.10;
            tax += 400000 * 0.05;
        } else if (taxableIncome > 1600000) {
            tax += (taxableIncome - 1600000) * 0.20;
            tax += 400000 * 0.15;
            tax += 400000 * 0.10;
            tax += 400000 * 0.05;
        } else if (taxableIncome > 1200000) {
            tax += (taxableIncome - 1200000) * 0.15;
            tax += 400000 * 0.10;
            tax += 400000 * 0.05;
        } else if (taxableIncome > 800000) {
            tax += (taxableIncome - 800000) * 0.10;
            tax += 400000 * 0.05;
        } else if (taxableIncome > 400000) {
            tax += (taxableIncome - 400000) * 0.05;
        }
        return tax;
    }

    /**
     * @description Confirms and permanently locks the employee's tax regime choice for the Financial Year.
     */
    @AuraEnabled
    public static Map<String, Object> confirmAndLockRegime(
        String regime, 
        String financialYear, 
        Decimal sec80C, 
        Decimal sec80D, 
        Decimal homeLoan, 
        Decimal nps, 
        Decimal rentPaid
    ) {
        Map<String, Object> res = new Map<String, Object>();
        try {
            if (String.isBlank(regime)) throw new AuraHandledException('Tax Regime cannot be empty.');
            if (String.isBlank(financialYear)) financialYear = PayrollCalculationService.getCurrentFinancialYear();

            Id currentUserId = UserInfo.getUserId();
            User u = [SELECT ContactId, Name FROM User WHERE Id = :currentUserId LIMIT 1];
            Id contactId = u.ContactId;
            if (contactId == null) {
                List<Contact> fallback = [SELECT Id FROM Contact WHERE Name = :u.Name LIMIT 1];
                if (!fallback.isEmpty()) contactId = fallback[0].Id;
            }

            // 1. Update Contact Tax Regime
            if (contactId != null) {
                update new Contact(Id = contactId, Tax_Regime__c = regime);
            }

            // 2. Upsert Tax Declaration with Submitted status (locks it for the year)
            List<Tax_Declaration__c> decls = [
                SELECT Id, Status__c FROM Tax_Declaration__c
                WHERE Employee__c = :currentUserId AND Financial_Year__c = :financialYear
                LIMIT 1
            ];

            Tax_Declaration__c td = decls.isEmpty() ? new Tax_Declaration__c() : decls[0];
            td.Employee__c = currentUserId;
            td.Financial_Year__c = financialYear;
            td.Tax_Regime__c = regime;
            td.Status__c = 'Submitted';
            td.Reviewed_Date__c = System.now();
            
            if (sec80C != null) td.Section_80C_Total__c = sec80C;
            if (sec80D != null) td.Section_80D_Total__c = sec80D;
            if (homeLoan != null) td.Home_Loan_Interest__c = homeLoan;
            if (nps != null) td.NPS_80CCD_1B__c = nps;
            if (rentPaid != null) td.Rent_Paid_Annual__c = rentPaid;

            upsert td;

            res.put('success', true);
            res.put('message', 'Tax Regime confirmed and locked successfully for FY ' + financialYear + '.');
            res.put('confirmedDateStr', td.Reviewed_Date__c.format('dd-MMM-yyyy hh:mm a'));
            res.put('lockedRegime', regime);
            return res;
        } catch (Exception e) {
            throw new AuraHandledException('Error confirming regime: ' + e.getMessage());
        }
    }

    /**
     * @description Legacy updater for backward compatibility.
     */
    @AuraEnabled
    public static void updateRegime(String regime) {
        confirmAndLockRegime(regime, null, null, null, null, null, null);
    }
}
