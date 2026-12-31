@isTest
public class PayrollCalculationServiceTest {
    
    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Calc Account');
        insert acc;

        Contact con = new Contact(
            FirstName = 'Calc',
            LastName = 'Tester',
            AccountId = acc.Id,
            Email = 'calctest@qbay.com',
            User_Department__c = 'Salesforce',
            Professional_Tax_State__c = 'Tamil Nadu',
            Tax_Regime__c = 'New Regime'
        );
        insert con;

        Salary_Details__c sd = new Salary_Details__c(
            Contact__c = con.Id,
            Gross_Salary__c = 1200000,
            Basic_Percentage__c = 50,
            HRA_percentage__c = 20,
            Is_Active__c = true
        );
        insert sd;
    }

    @isTest
    static void testFinancialYearCalculations() {
        // Test with Date
        Date aprDate = Date.newInstance(2026, 4, 15);
        String fyApr = PayrollCalculationService.getFinancialYear(aprDate);
        System.assertEquals('2026-27', fyApr);

        Date janDate = Date.newInstance(2026, 1, 15);
        String fyJan = PayrollCalculationService.getFinancialYear(janDate);
        System.assertEquals('2025-26', fyJan);

        // Test with Month string and Year
        String fyMay = PayrollCalculationService.getFinancialYear('May', 2026);
        System.assertEquals('2026-27', fyMay);

        String fyFeb = PayrollCalculationService.getFinancialYear('February', 2026);
        System.assertEquals('2025-26', fyFeb);

        // Test with Month integer and Year
        String fyDec = PayrollCalculationService.getFinancialYear(12, 2026);
        System.assertEquals('2026-27', fyDec);

        String fyMar = PayrollCalculationService.getFinancialYear(3, 2026);
        System.assertEquals('2025-26', fyMar);

        // Test current and available FYs
        String currentFy = PayrollCalculationService.getCurrentFinancialYear();
        System.assertNotEquals(null, currentFy);

        List<String> availableFys = PayrollCalculationService.getAvailableFinancialYears();
        System.assert(!availableFys.isEmpty());
        System.assert(availableFys.contains(currentFy));

        // Test Month Number converter
        System.assertEquals(1, PayrollCalculationService.getMonthNumber('January'));
        System.assertEquals(4, PayrollCalculationService.getMonthNumber('April'));
        System.assertEquals(12, PayrollCalculationService.getMonthNumber('December'));
        System.assertEquals(Date.today().month(), PayrollCalculationService.getMonthNumber('InvalidMonth'));
    }

    @isTest
    static void testStatutoryDeductionCalculation() {
        Salary_Details__c sd = [SELECT Id FROM Salary_Details__c LIMIT 1];
        
        Test.startTest();
        PayrollCalculationService.calculateStatutoryDeductions(new Set<Id>{ sd.Id });
        PayrollCalculationService.calculateStatutoryDeductions(null);
        PayrollCalculationService.calculateStatutoryDeductions(new Set<Id>());
        Test.stopTest();

        Salary_Details__c updatedSd = [SELECT Id, EPF_Employee_Contribution_Apex__c, Professional_Tax_Apex__c FROM Salary_Details__c WHERE Id = :sd.Id];
        System.assertNotEquals(null, updatedSd.EPF_Employee_Contribution_Apex__c);
    }

    @isTest
    static void testCalculateDeductionsForAmount() {
        Tax_Declaration__c td = new Tax_Declaration__c(
            Tax_Regime__c = 'Old Regime',
            Section_80C_Total__c = 150000,
            Section_80D_Total__c = 25000,
            Rent_Paid_Annual__c = 120000,
            Financial_Year__c = '2026-27',
            Status__c = 'Approved'
        );

        Test.startTest();
        // New Regime (7-param signature backward compatibility)
        PayrollCalculationService.DeductionResult resNew = PayrollCalculationService.calculateDeductionsForAmount(
            80000, 80000, 960000, 'Tamil Nadu', 'New Regime', '2026-27', null
        );
        System.assertNotEquals(null, resNew);

        // Old Regime with Tax Declaration
        PayrollCalculationService.DeductionResult resOld = PayrollCalculationService.calculateDeductionsForAmount(
            80000, 80000, 960000, 'Tamil Nadu', 'Old Regime', '2026-27', td
        );
        System.assertNotEquals(null, resOld);

        // Invalid FY
        PayrollCalculationService.DeductionResult resInvalid = PayrollCalculationService.calculateDeductionsForAmount(
            80000, 80000, 960000, 'Karnataka', 'New Regime', '1999-00', null
        );
        System.assertEquals('No Config Found', resInvalid.configName);
        Test.stopTest();
    }

    @isTest
    static void testMidMonthProRataCeilingResolution() {
        Test.startTest();
        // 1. August 2026: Pre-revision, should be 15000
        PayrollCalculationService.StatutoryEffectiveProfile augProfile = 
            PayrollCalculationService.getStatutoryProfileForPeriod(8, 2026, '2026-27');
        System.assertNotEquals(null, augProfile);
        System.assertEquals(15000, augProfile.effectivePfWageCeiling);

        // 2. September 2026: Pro-rated across Sep 17 revision
        // (16 days @ 15000 + 14 days @ 25000) / 30 = 19666.67
        PayrollCalculationService.StatutoryEffectiveProfile sepProfile = 
            PayrollCalculationService.getStatutoryProfileForPeriod(9, 2026, '2026-27');
        System.assertNotEquals(null, sepProfile);
        System.assertEquals(19666.67, sepProfile.effectivePfWageCeiling);

        // 3. October 2026: Post-revision, should be 25000
        PayrollCalculationService.StatutoryEffectiveProfile octProfile = 
            PayrollCalculationService.getStatutoryProfileForPeriod(10, 2026, '2026-27');
        System.assertNotEquals(null, octProfile);
        System.assertEquals(25000, octProfile.effectivePfWageCeiling);

        // Test getEffectivePfCeiling helper
        Decimal sepCeiling = PayrollCalculationService.getEffectivePfCeiling(9, 2026, '2026-27');
        System.assertEquals(19666.67, sepCeiling);

        Decimal octCeiling = PayrollCalculationService.getEffectivePfCeiling(10, 2026, '2026-27');
        System.assertEquals(25000, octCeiling);
        Test.stopTest();
    }

    @isTest
    static void testDynamicSection192TdsAmortization() {
        Test.startTest();
        // April: Month 4 -> 12 remaining months, 0 prior TDS
        PayrollCalculationService.DeductionResult aprResult = 
            PayrollCalculationService.calculateDeductionsForAmount(
                80000, 80000, 960000, 'Tamil Nadu', 'New Regime', '2026-27', null, 4, 2026, 0
            );
        System.assertNotEquals(null, aprResult);
        System.assertEquals(12, aprResult.remainingMonths);

        // July appraisal adjustment: Month 7 -> 9 remaining months, TDS already deducted in Apr, May, Jun
        Decimal priorTdsPaid = aprResult.tds * 3;
        PayrollCalculationService.DeductionResult julResult = 
            PayrollCalculationService.calculateDeductionsForAmount(
                100000, 100000, 1200000, 'Tamil Nadu', 'New Regime', '2026-27', null, 7, 2026, priorTdsPaid
            );
        System.assertNotEquals(null, julResult);
        System.assertEquals(9, julResult.remainingMonths);
        System.assertEquals(priorTdsPaid, julResult.cumulativeTdsPaid);

        // March final adjustment: Month 3 -> 1 remaining month
        PayrollCalculationService.DeductionResult marResult = 
            PayrollCalculationService.calculateDeductionsForAmount(
                100000, 100000, 1200000, 'Tamil Nadu', 'New Regime', '2026-27', null, 3, 2027, 40000
            );
        System.assertNotEquals(null, marResult);
        System.assertEquals(1, marResult.remainingMonths);
        Test.stopTest();
    }

    @isTest
    static void testMidYearRateRevisions() {
        // Create an active custom setting record with mid-year rate revisions
        HRMS_Statutory_Setting__c setting = new HRMS_Statutory_Setting__c(
            Name = 'FY 2028-29',
            Financial_Year__c = '2028-29',
            Is_Active__c = true,
            PF_Wage_Ceiling__c = 15000,
            Revised_PF_Ceiling__c = 25000,
            Effective_From_Date__c = Date.newInstance(2028, 9, 16),
            PF_Employee_Rate__c = 12.00,
            Revised_PF_Employee_Rate__c = 12.50,
            PF_Employer_EPF_Rate__c = 3.67,
            Revised_PF_Employer_EPF_Rate__c = 3.80,
            PF_Employer_EPS_Rate__c = 8.33,
            Revised_PF_Employer_EPS_Rate__c = 8.70,
            PF_Admin_Rate__c = 0.50,
            Revised_PF_Admin_Rate__c = 0.60,
            PF_DLI_Rate__c = 0.50,
            Revised_PF_DLI_Rate__c = 0.55,
            PF_Rate_Revision_Effective_Date__c = Date.newInstance(2028, 9, 16),
            ESIC_Wage_Ceiling__c = 21000,
            Revised_ESIC_Wage_Ceiling__c = 25000,
            ESIC_Employee_Rate__c = 0.75,
            Revised_ESIC_Employee_Rate__c = 1.00,
            ESIC_Employer_Rate__c = 3.25,
            Revised_ESIC_Employer_Rate__c = 4.00,
            ESIC_Revision_Effective_Date__c = Date.newInstance(2028, 9, 16)
        );
        insert setting;

        Test.startTest();
        // 1. Month 8 (August): Before revision -> standard rates and ceiling
        PayrollCalculationService.StatutoryEffectiveProfile augProf = 
            PayrollCalculationService.getStatutoryProfileForPeriod(8, 2028, '2028-29');
        System.assertNotEquals(null, augProf);
        System.assertEquals(15000, augProf.effectivePfWageCeiling);
        System.assertEquals(12.00, augProf.pfEmployeeRate);
        System.assertEquals(3.67, augProf.pfEmployerEpfRate);
        System.assertEquals(21000, augProf.esicWageCeiling);
        System.assertEquals(0.75, augProf.esicEmployeeRate);
        System.assertEquals(3.25, augProf.esicEmployerRate);

        // 2. Month 9 (September): Mid-month pro-ration (15 days @ standard, 15 days @ revised)
        PayrollCalculationService.StatutoryEffectiveProfile sepProf = 
            PayrollCalculationService.getStatutoryProfileForPeriod(9, 2028, '2028-29');
        System.assertNotEquals(null, sepProf);
        // (15000 * 15 + 25000 * 15) / 30 = 20000
        System.assertEquals(20000, sepProf.effectivePfWageCeiling);
        // (12.00 * 15 + 12.50 * 15) / 30 = 12.25
        System.assertEquals(12.25, sepProf.pfEmployeeRate);
        // (21000 * 15 + 25000 * 15) / 30 = 23000
        System.assertEquals(23000, sepProf.esicWageCeiling);

        // 3. Month 10 (October): After revision -> full revised rates and ceiling
        PayrollCalculationService.StatutoryEffectiveProfile octProf = 
            PayrollCalculationService.getStatutoryProfileForPeriod(10, 2028, '2028-29');
        System.assertNotEquals(null, octProf);
        System.assertEquals(25000, octProf.effectivePfWageCeiling);
        System.assertEquals(12.50, octProf.pfEmployeeRate);
        System.assertEquals(3.80, octProf.pfEmployerEpfRate);
        System.assertEquals(25000, octProf.esicWageCeiling);
        System.assertEquals(1.00, octProf.esicEmployeeRate);
        System.assertEquals(4.00, octProf.esicEmployerRate);

        // Test deduction calculations with revised ceiling & rates
        PayrollCalculationService.DeductionResult dRes = 
            PayrollCalculationService.calculateDeductionsForAmount(
                22000, 22000, 264000, 'Tamil Nadu', 'New Regime', '2028-29', null, 10, 2028, 0
            );
        System.assertNotEquals(null, dRes);
        // In Oct, ESIC ceiling is 25000 so 22000 is covered!
        // ESIC employee deduction = 22000 * 1.00% = 220.00
        System.assertEquals(220.00, dRes.esiEmployee);

        // Test PT calculation across H1 (Month 5 - May) vs H2 (Month 11 - November)
        HRMS_PT_Setting__c ptH1 = new HRMS_PT_Setting__c(
            Financial_Year__c = '2028-29',
            State__c = 'Tamil Nadu',
            Effective_Period__c = 'H1 (Apr - Sep)',
            Slab_From__c = 0,
            Slab_To__c = 100000,
            PT_Monthly__c = 150,
            PT_Half_Yearly__c = 900,
            Is_Active__c = true
        );
        HRMS_PT_Setting__c ptH2 = new HRMS_PT_Setting__c(
            Financial_Year__c = '2028-29',
            State__c = 'Tamil Nadu',
            Effective_Period__c = 'H2 (Oct - Mar)',
            Slab_From__c = 0,
            Slab_To__c = 100000,
            PT_Monthly__c = 200,
            PT_Half_Yearly__c = 1200,
            Is_Active__c = true
        );
        insert new List<HRMS_PT_Setting__c>{ ptH1, ptH2 };

        Decimal ptMay = PayrollCalculationService.calculatePTAmount(50000, 'Tamil Nadu', '2028-29', 5);
        System.assertEquals(150, ptMay, 'May should pick H1 PT slab');

        Decimal ptNov = PayrollCalculationService.calculatePTAmount(50000, 'Tamil Nadu', '2028-29', 11);
        System.assertEquals(200, ptNov, 'November should pick H2 revised PT slab');
        Test.stopTest();
    }

    @isTest
    static void testEpsGovernmentNormsAndEmployerSplit() {
        Date periodEnd = Date.newInstance(2026, 9, 30);

        Contact explicitOptOut = new Contact(LastName = 'OptOut', EPS_Opt_Out__c = true);
        Contact seniorAge = new Contact(LastName = 'Senior', Birthdate = Date.newInstance(1968, 5, 1));
        Contact post2014New = new Contact(LastName = 'Post2014', Date_of_joining__c = Date.newInstance(2024, 6, 1), Prior_EPS_Member__c = false);
        Contact priorMember = new Contact(LastName = 'PriorMember', Date_of_joining__c = Date.newInstance(2024, 6, 1), Prior_EPS_Member__c = true);

        Test.startTest();
        PayrollCalculationService.EpsEvaluationResult r1 = PayrollCalculationService.evaluateEpsStatus(explicitOptOut, 15000, 15000, periodEnd);
        System.assertEquals(true, r1.isExcluded);

        PayrollCalculationService.EpsEvaluationResult r2 = PayrollCalculationService.evaluateEpsStatus(seniorAge, 15000, 15000, periodEnd);
        System.assertEquals(true, r2.isExcluded);

        PayrollCalculationService.EpsEvaluationResult r3 = PayrollCalculationService.evaluateEpsStatus(post2014New, 25000, 15000, periodEnd);
        System.assertEquals(true, r3.isExcluded);

        PayrollCalculationService.EpsEvaluationResult r4 = PayrollCalculationService.evaluateEpsStatus(priorMember, 25000, 15000, periodEnd);
        System.assertEquals(false, r4.isExcluded);

        PayrollCalculationService.DeductionResult dRes = PayrollCalculationService.calculateDeductionsForAmount(
            15000, 30000, 30000, 360000, 'Tamil Nadu', 'New Regime', '2026-27', null, 9, 2026, 0
        );
        PayrollCalculationService.applyEmployerPfSplit(dRes, dRes.pfBaseForAdmin, 8.33, true);
        System.assertEquals(true, dRes.isEpsExcluded);
        System.assertEquals(0, dRes.pfEmployerEps);
        System.assertEquals(dRes.pfEmployer, dRes.pfEmployerEpf, 'Full employer PF must route to EPF Account 1 when EPS is excluded');

        PayrollCalculationService.applyEmployerPfSplit(dRes, dRes.pfBaseForAdmin, 8.33, false);
        System.assertEquals(false, dRes.isEpsExcluded);
        System.assert(dRes.pfEmployerEps > 0, 'Active EPS member must allocate 8.33% to EPS');
        System.assertEquals(dRes.pfEmployer, (dRes.pfEmployerEps + dRes.pfEmployerEpf).setScale(2));
        Test.stopTest();
    }
}
