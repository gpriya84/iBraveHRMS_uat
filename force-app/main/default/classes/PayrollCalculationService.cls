/**
 * @description Core service for payroll and statutory calculations based on metadata.
 * Supports dynamic statutory wage ceiling revisions (including mid-month pro-ration)
 * and dynamic Section 192 TDS remaining-months amortization for appraisal adjustments.
 */
public without sharing class PayrollCalculationService {

    // Scoped per-batch cache (enabled strictly inside runPayroll() via try/finally)
    // Eliminates N+1 SOQL inside employee loops while leaving standalone calls 100% fresh.
    private static Boolean batchCacheActive = false;
    private static Map<String, StatutoryEffectiveProfile> statProfileCache = new Map<String, StatutoryEffectiveProfile>();
    private static Map<String, HRMS_Statutory_Setting__c> taxSettingCache = new Map<String, HRMS_Statutory_Setting__c>();
    private static Map<String, HRMS_Tax_Year_Config__mdt> taxMdtCache = new Map<String, HRMS_Tax_Year_Config__mdt>();
    private static Map<String, List<TaxSlabDefinition>> taxSlabsCache = new Map<String, List<TaxSlabDefinition>>();
    private static Map<String, List<HRMS_PT_Setting__c>> ptSettingCache = new Map<String, List<HRMS_PT_Setting__c>>();
    private static Map<String, List<HRMS_PT_Config__mdt>> ptMdtCache = new Map<String, List<HRMS_PT_Config__mdt>>();

    public static void startBatchCache() {
        clearBatchCache();
        batchCacheActive = true;
    }

    public static void stopBatchCache() {
        batchCacheActive = false;
        clearBatchCache();
    }

    private static void clearBatchCache() {
        statProfileCache.clear();
        taxSettingCache.clear();
        taxMdtCache.clear();
        taxSlabsCache.clear();
        ptSettingCache.clear();
        ptMdtCache.clear();
    }
    
    /**
     * @description Profile representing effective statutory parameters for a given payroll period.
     */
    public class StatutoryEffectiveProfile {
        public HRMS_Statutory_Config__mdt baseConfig;
        public Decimal effectivePfWageCeiling;
        public Decimal pfEmployeeRate;
        public Decimal pfEmployerEpfRate;
        public Decimal pfEmployerEpsRate;
        public Decimal pfAdminRate;
        public Decimal pfDliRate;
        public Decimal esicWageCeiling;
        public Decimal esicEmployeeRate;
        public Decimal esicEmployerRate;
        public String configName;
        public String calculationRemarks;
    }

    /**
     * @description Resolves the effective statutory configuration and wage ceiling for a specific month and year.
     * Automatically pro-rates the ceiling if an effective date falls mid-month (e.g. Sep 17, 2026).
     */
    public static StatutoryEffectiveProfile getStatutoryProfileForPeriod(Integer month, Integer year, String financialYear) {
        if (String.isBlank(financialYear)) {
            financialYear = (month != null && year != null) ? getFinancialYear(month, year) : getCurrentFinancialYear();
        }
        String cacheKey = String.valueOf(month) + '|' + String.valueOf(year) + '|' + financialYear;
        if (batchCacheActive && statProfileCache.containsKey(cacheKey)) {
            return statProfileCache.get(cacheKey);
        }

        // 1. Check Custom Object first (HR Admin In-Portal Configuration)
        List<HRMS_Statutory_Setting__c> customSettings = [
            SELECT Id, Name, Financial_Year__c, Is_Active__c,
                   PF_Wage_Ceiling__c, Revised_PF_Ceiling__c, Effective_From_Date__c,
                   PF_Employee_Rate__c, PF_Employer_EPF_Rate__c, PF_Employer_EPS_Rate__c,
                   PF_Admin_Rate__c, PF_DLI_Rate__c,
                   Revised_PF_Employee_Rate__c, Revised_PF_Employer_EPF_Rate__c, Revised_PF_Employer_EPS_Rate__c,
                   Revised_PF_Admin_Rate__c, Revised_PF_DLI_Rate__c, PF_Rate_Revision_Effective_Date__c,
                   ESIC_Wage_Ceiling__c, ESIC_Employee_Rate__c, ESIC_Employer_Rate__c,
                   Revised_ESIC_Wage_Ceiling__c, Revised_ESIC_Employee_Rate__c, Revised_ESIC_Employer_Rate__c,
                   ESIC_Revision_Effective_Date__c
            FROM HRMS_Statutory_Setting__c
            WHERE Financial_Year__c = :financialYear AND Is_Active__c = true
            LIMIT 1
        ];

        if (!customSettings.isEmpty()) {
            StatutoryEffectiveProfile cp = resolveProfileFromCustomSetting(customSettings[0], month, year);
            if (batchCacheActive) statProfileCache.put(cacheKey, cp);
            return cp;
        }

        // 2. Fallback to Custom Metadata Types (.mdt)
        List<HRMS_Statutory_Config__mdt> configs = [
            SELECT MasterLabel, DeveloperName, Financial_Year__c, Effective_From_Date__c,
                   PF_Wage_Ceiling__c, PF_Employee_Rate__c, PF_Employer_EPF_Rate__c, 
                   PF_Employer_EPS_Rate__c, PF_Admin_Rate__c, PF_DLI_Rate__c,
                   ESIC_Wage_Ceiling__c, ESIC_Employee_Rate__c, ESIC_Employer_Rate__c,
                   Labour_Code_Effective__c, Is_Active__c
            FROM HRMS_Statutory_Config__mdt
            WHERE Financial_Year__c = :financialYear AND Is_Active__c = true
            ORDER BY Effective_From_Date__c ASC NULLS FIRST
        ];

        if (configs.isEmpty()) {
            if (batchCacheActive) statProfileCache.put(cacheKey, null);
            return null;
        }

        StatutoryEffectiveProfile profile = new StatutoryEffectiveProfile();

        if (month == null || year == null) {
            // Default to latest active config for the FY
            HRMS_Statutory_Config__mdt latest = configs[configs.size() - 1];
            populateProfile(profile, latest, latest.PF_Wage_Ceiling__c, latest.MasterLabel, 'Standard single configuration');
            if (batchCacheActive) statProfileCache.put(cacheKey, profile);
            return profile;
        }

        Integer totalDays = Date.daysInMonth(year, month);
        Date periodStart = Date.newInstance(year, month, 1);
        Date periodEnd = Date.newInstance(year, month, totalDays);

        HRMS_Statutory_Config__mdt activeAtStart = configs[0];
        HRMS_Statutory_Config__mdt revisedMidMonth = null;

        for (HRMS_Statutory_Config__mdt c : configs) {
            if (c.Effective_From_Date__c == null || c.Effective_From_Date__c <= periodStart) {
                activeAtStart = c;
            } else if (c.Effective_From_Date__c > periodStart && c.Effective_From_Date__c <= periodEnd) {
                revisedMidMonth = c;
            }
        }

        if (revisedMidMonth == null) {
            // Uniform config throughout the entire month
            populateProfile(profile, activeAtStart, activeAtStart.PF_Wage_Ceiling__c, activeAtStart.MasterLabel, 'Uniform month');
        } else {
            // Mid-month revision detected (e.g., Sep 17, 2026 EPF wage ceiling revision)
            Integer effectiveDay = revisedMidMonth.Effective_From_Date__c.day();
            Integer daysBefore = effectiveDay - 1; // Days under prior ceiling (e.g. Sep 1 to Sep 16 = 16 days)
            Integer daysAfter = totalDays - daysBefore; // Days under new ceiling (e.g. Sep 17 to Sep 30 = 14 days)

            Decimal c1 = activeAtStart.PF_Wage_Ceiling__c != null ? activeAtStart.PF_Wage_Ceiling__c : 15000;
            Decimal c2 = revisedMidMonth.PF_Wage_Ceiling__c != null ? revisedMidMonth.PF_Wage_Ceiling__c : 25000;

            Decimal weightedCeiling = ((c1 * daysBefore) + (c2 * daysAfter)) / totalDays;
            weightedCeiling = weightedCeiling.setScale(2, System.RoundingMode.HALF_UP);

            String remarks = 'Pro-rated statutory revision: ' + daysBefore + ' days @ ₹' + c1 + ' + ' + daysAfter + ' days @ ₹' + c2;
            populateProfile(profile, revisedMidMonth, weightedCeiling, revisedMidMonth.MasterLabel + ' (Pro-rated)', remarks);
        }

        if (batchCacheActive) statProfileCache.put(cacheKey, profile);
        return profile;
    }

    private static void populateProfile(StatutoryEffectiveProfile profile, HRMS_Statutory_Config__mdt cfg, Decimal ceiling, String name, String remarks) {
        profile.baseConfig = cfg;
        profile.effectivePfWageCeiling = ceiling;
        profile.pfEmployeeRate = cfg.PF_Employee_Rate__c != null ? cfg.PF_Employee_Rate__c : 12;
        profile.pfEmployerEpfRate = cfg.PF_Employer_EPF_Rate__c != null ? cfg.PF_Employer_EPF_Rate__c : 3.67;
        profile.pfEmployerEpsRate = cfg.PF_Employer_EPS_Rate__c != null ? cfg.PF_Employer_EPS_Rate__c : 8.33;
        profile.pfAdminRate = cfg.PF_Admin_Rate__c != null ? cfg.PF_Admin_Rate__c : 0.5;
        profile.pfDliRate = cfg.PF_DLI_Rate__c != null ? cfg.PF_DLI_Rate__c : 0.5;
        profile.esicWageCeiling = cfg.ESIC_Wage_Ceiling__c != null ? cfg.ESIC_Wage_Ceiling__c : 21000;
        profile.esicEmployeeRate = cfg.ESIC_Employee_Rate__c != null ? cfg.ESIC_Employee_Rate__c : 0.75;
        profile.esicEmployerRate = cfg.ESIC_Employer_Rate__c != null ? cfg.ESIC_Employer_Rate__c : 3.25;
        profile.configName = name;
        profile.calculationRemarks = remarks;
    }

    private static StatutoryEffectiveProfile resolveProfileFromCustomSetting(HRMS_Statutory_Setting__c setting, Integer month, Integer year) {
        StatutoryEffectiveProfile profile = new StatutoryEffectiveProfile();
        
        // Base PF parameters
        Decimal basePfEmpRate = setting.PF_Employee_Rate__c != null ? setting.PF_Employee_Rate__c : 12;
        Decimal basePfEmprEpf = setting.PF_Employer_EPF_Rate__c != null ? setting.PF_Employer_EPF_Rate__c : 3.67;
        Decimal basePfEmprEps = setting.PF_Employer_EPS_Rate__c != null ? setting.PF_Employer_EPS_Rate__c : 8.33;
        Decimal basePfAdmin = setting.PF_Admin_Rate__c != null ? setting.PF_Admin_Rate__c : 0.5;
        Decimal basePfDli = setting.PF_DLI_Rate__c != null ? setting.PF_DLI_Rate__c : 0.5;

        // Base ESIC parameters
        Decimal baseEsicCeiling = setting.ESIC_Wage_Ceiling__c != null ? setting.ESIC_Wage_Ceiling__c : 21000;
        Decimal baseEsicEmpRate = setting.ESIC_Employee_Rate__c != null ? setting.ESIC_Employee_Rate__c : 0.75;
        Decimal baseEsicEmprRate = setting.ESIC_Employer_Rate__c != null ? setting.ESIC_Employer_Rate__c : 3.25;

        // Base PF Ceiling parameters
        Decimal c1 = setting.PF_Wage_Ceiling__c != null ? setting.PF_Wage_Ceiling__c : 15000;
        Decimal c2 = setting.Revised_PF_Ceiling__c != null ? setting.Revised_PF_Ceiling__c : c1;

        if (month == null || year == null) {
            profile.effectivePfWageCeiling = c1;
            profile.pfEmployeeRate = basePfEmpRate;
            profile.pfEmployerEpfRate = basePfEmprEpf;
            profile.pfEmployerEpsRate = basePfEmprEps;
            profile.pfAdminRate = basePfAdmin;
            profile.pfDliRate = basePfDli;
            profile.esicWageCeiling = baseEsicCeiling;
            profile.esicEmployeeRate = baseEsicEmpRate;
            profile.esicEmployerRate = baseEsicEmprRate;
            profile.configName = setting.Name;
            profile.calculationRemarks = 'Uniform configuration (HR Admin Portal Setting)';
            return profile;
        }

        Integer totalDays = Date.daysInMonth(year, month);
        Date periodStart = Date.newInstance(year, month, 1);
        Date periodEnd = Date.newInstance(year, month, totalDays);

        // 1. PF Wage Ceiling Resolution (with mid-month pro-ration)
        Date pfCeilingEffDate = setting.Effective_From_Date__c;
        if (pfCeilingEffDate == null || pfCeilingEffDate > periodEnd) {
            profile.effectivePfWageCeiling = c1;
            profile.configName = setting.Name + ' (Standard)';
            profile.calculationRemarks = 'Prior ceiling @ ₹' + c1;
        } else if (pfCeilingEffDate <= periodStart) {
            profile.effectivePfWageCeiling = c2;
            profile.configName = setting.Name + ' (Revised)';
            profile.calculationRemarks = 'Full revised ceiling @ ₹' + c2;
        } else {
            Integer effectiveDay = pfCeilingEffDate.day();
            Integer daysBefore = effectiveDay - 1;
            Integer daysAfter = totalDays - daysBefore;
            Decimal weightedCeiling = ((c1 * daysBefore) + (c2 * daysAfter)) / totalDays;
            weightedCeiling = weightedCeiling.setScale(2, System.RoundingMode.HALF_UP);

            profile.effectivePfWageCeiling = weightedCeiling;
            profile.configName = setting.Name + ' (Pro-rated)';
            profile.calculationRemarks = 'Pro-rated statutory revision: ' + daysBefore + ' days @ ₹' + c1 + ' + ' + daysAfter + ' days @ ₹' + c2;
        }

        // 2. PF Contribution Rates Resolution (with mid-month pro-ration)
        Boolean hasRevisedPfRates = (setting.Revised_PF_Employee_Rate__c != null ||
                                     setting.Revised_PF_Employer_EPF_Rate__c != null ||
                                     setting.Revised_PF_Employer_EPS_Rate__c != null ||
                                     setting.Revised_PF_Admin_Rate__c != null ||
                                     setting.Revised_PF_DLI_Rate__c != null);
        Date pfRateEffDate = setting.PF_Rate_Revision_Effective_Date__c != null ? 
                             setting.PF_Rate_Revision_Effective_Date__c : setting.Effective_From_Date__c;

        Decimal revPfEmpRate = setting.Revised_PF_Employee_Rate__c != null ? setting.Revised_PF_Employee_Rate__c : basePfEmpRate;
        Decimal revPfEmprEpf = setting.Revised_PF_Employer_EPF_Rate__c != null ? setting.Revised_PF_Employer_EPF_Rate__c : basePfEmprEpf;
        Decimal revPfEmprEps = setting.Revised_PF_Employer_EPS_Rate__c != null ? setting.Revised_PF_Employer_EPS_Rate__c : basePfEmprEps;
        Decimal revPfAdmin = setting.Revised_PF_Admin_Rate__c != null ? setting.Revised_PF_Admin_Rate__c : basePfAdmin;
        Decimal revPfDli = setting.Revised_PF_DLI_Rate__c != null ? setting.Revised_PF_DLI_Rate__c : basePfDli;

        if (!hasRevisedPfRates || pfRateEffDate == null || pfRateEffDate > periodEnd) {
            profile.pfEmployeeRate = basePfEmpRate;
            profile.pfEmployerEpfRate = basePfEmprEpf;
            profile.pfEmployerEpsRate = basePfEmprEps;
            profile.pfAdminRate = basePfAdmin;
            profile.pfDliRate = basePfDli;
        } else if (pfRateEffDate <= periodStart) {
            profile.pfEmployeeRate = revPfEmpRate;
            profile.pfEmployerEpfRate = revPfEmprEpf;
            profile.pfEmployerEpsRate = revPfEmprEps;
            profile.pfAdminRate = revPfAdmin;
            profile.pfDliRate = revPfDli;
        } else {
            Integer effectiveDay = pfRateEffDate.day();
            Integer daysBefore = effectiveDay - 1;
            Integer daysAfter = totalDays - daysBefore;
            profile.pfEmployeeRate = (((basePfEmpRate * daysBefore) + (revPfEmpRate * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.pfEmployerEpfRate = (((basePfEmprEpf * daysBefore) + (revPfEmprEpf * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.pfEmployerEpsRate = (((basePfEmprEps * daysBefore) + (revPfEmprEps * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.pfAdminRate = (((basePfAdmin * daysBefore) + (revPfAdmin * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.pfDliRate = (((basePfDli * daysBefore) + (revPfDli * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
        }

        // 3. ESIC Ceiling & Rates Resolution (with mid-month pro-ration)
        Boolean hasRevisedEsic = (setting.Revised_ESIC_Wage_Ceiling__c != null ||
                                  setting.Revised_ESIC_Employee_Rate__c != null ||
                                  setting.Revised_ESIC_Employer_Rate__c != null);
        Date esicEffDate = setting.ESIC_Revision_Effective_Date__c;

        Decimal revEsicCeiling = setting.Revised_ESIC_Wage_Ceiling__c != null ? setting.Revised_ESIC_Wage_Ceiling__c : baseEsicCeiling;
        Decimal revEsicEmpRate = setting.Revised_ESIC_Employee_Rate__c != null ? setting.Revised_ESIC_Employee_Rate__c : baseEsicEmpRate;
        Decimal revEsicEmprRate = setting.Revised_ESIC_Employer_Rate__c != null ? setting.Revised_ESIC_Employer_Rate__c : baseEsicEmprRate;

        if (!hasRevisedEsic || esicEffDate == null || esicEffDate > periodEnd) {
            profile.esicWageCeiling = baseEsicCeiling;
            profile.esicEmployeeRate = baseEsicEmpRate;
            profile.esicEmployerRate = baseEsicEmprRate;
        } else if (esicEffDate <= periodStart) {
            profile.esicWageCeiling = revEsicCeiling;
            profile.esicEmployeeRate = revEsicEmpRate;
            profile.esicEmployerRate = revEsicEmprRate;
        } else {
            Integer effectiveDay = esicEffDate.day();
            Integer daysBefore = effectiveDay - 1;
            Integer daysAfter = totalDays - daysBefore;
            profile.esicWageCeiling = (((baseEsicCeiling * daysBefore) + (revEsicCeiling * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.esicEmployeeRate = (((baseEsicEmpRate * daysBefore) + (revEsicEmpRate * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
            profile.esicEmployerRate = (((baseEsicEmprRate * daysBefore) + (revEsicEmprRate * daysAfter)) / totalDays).setScale(2, System.RoundingMode.HALF_UP);
        }

        return profile;
    }

    /**
     * @description Returns the effective PF wage ceiling for a specific month and year.
     */
    public static Decimal getEffectivePfCeiling(Integer month, Integer year, String financialYear) {
        StatutoryEffectiveProfile profile = getStatutoryProfileForPeriod(month, year, financialYear);
        return (profile != null && profile.effectivePfWageCeiling != null) ? profile.effectivePfWageCeiling : 15000;
    }

    /**
     * @description Calculates statutory deductions for a list of salary records.
     * @param salaryIds Set of Salary_Details__c IDs to process
     */
    public static void calculateStatutoryDeductions(Set<Id> salaryIds) {
        if (salaryIds == null || salaryIds.isEmpty()) return;

        HRMS_Statutory_Config__mdt config = getActiveStatutoryConfig();
        if (config == null) {
            System.debug('No active statutory config found.');
            return;
        }

        List<Salary_Details__c> salaries = [
            SELECT Id, Gross_Salary__c, Contact__r.Professional_Tax_State__c,
                   Contact__r.Is_Gratuity_Applicable__c, Contact__r.Tax_Regime__c
            FROM Salary_Details__c
            WHERE Id IN :salaryIds
        ];

        // Fetch PT Slabs for the relevant states
        Set<String> states = new Set<String>();
        for (Salary_Details__c s : salaries) {
            if (s.Contact__r.Professional_Tax_State__c != null) {
                states.add(s.Contact__r.Professional_Tax_State__c);
            }
        }
        
        Map<String, List<HRMS_PT_Config__mdt>> statePtMap = getPtSlabsByState(states);

        List<Salary_Details__c> toUpdate = new List<Salary_Details__c>();

        for (Salary_Details__c s : salaries) {
            Decimal grossMonthly = (s.Gross_Salary__c != null ? s.Gross_Salary__c : 0) / 12;
            
            // 1. EPF Calculation
            Decimal pfCeiling = config.PF_Wage_Ceiling__c != null ? config.PF_Wage_Ceiling__c : 15000;
            Decimal pfBase = Math.min(grossMonthly, pfCeiling);
            s.EPF_Employee_Contribution_Apex__c = (pfBase * config.PF_Employee_Rate__c / 100).setScale(2);
            s.EPF_Employer_Contribution_Apex__c = (pfBase * config.PF_Employer_EPF_Rate__c / 100).setScale(2);

            // 2. ESI Calculation
            if (grossMonthly <= config.ESIC_Wage_Ceiling__c) {
                s.ESI_Employee_Contribution_Apex__c = (grossMonthly * config.ESIC_Employee_Rate__c / 100).setScale(2);
                s.ESI_Employer_Contribution_Apex__c = (grossMonthly * config.ESIC_Employer_Rate__c / 100).setScale(2);
            } else {
                s.ESI_Employee_Contribution_Apex__c = 0;
                s.ESI_Employer_Contribution_Apex__c = 0;
            }

            // 3. PT Calculation
            s.Professional_Tax_Apex__c = calculatePT(grossMonthly, s.Contact__r.Professional_Tax_State__c, statePtMap);

            // 4. TDS Calculation (Draft)
            s.TDS_Apex__c = calculateTDS(s, config);

            // Audit Trail
            s.Config_Snapshot__c = 'Statutory Config: ' + config.DeveloperName + '; PF Ceiling: ' + config.PF_Wage_Ceiling__c;
            
            toUpdate.add(s);
        }

        if (!toUpdate.isEmpty()) {
            update toUpdate;
        }
    }

    /**
     * @description Calculates TDS based on slabs and regime.
     */
    private static Decimal calculateTDS(Salary_Details__c s, HRMS_Statutory_Config__mdt statConfig) {
        // Fetch Tax Year Config
        HRMS_Tax_Year_Config__mdt taxConfig = getActiveTaxConfig(statConfig.Financial_Year__c);
        if (taxConfig == null) return 0;

        String regime = s.Contact__r.Tax_Regime__c;
        if (regime == null) regime = 'New Regime';

        // Fetch Slabs
        List<HRMS_Tax_Slab__mdt> slabs = [
            SELECT Slab_From__c, Slab_To__c, Tax_Rate__c
            FROM HRMS_Tax_Slab__mdt
            WHERE Financial_Year__c = :statConfig.Financial_Year__c
              AND Regime__c = :regime
            ORDER BY Slab_From__c ASC
        ];

        Decimal annualGross = s.Gross_Salary__c != null ? s.Gross_Salary__c : 0;
        Decimal stdDeduction = (regime == 'New Regime') ? taxConfig.Std_Deduction_New_Regime__c : taxConfig.Std_Deduction_Old_Regime__c;
        
        Decimal taxableIncome = annualGross - (stdDeduction != null ? stdDeduction : 0);
        if (taxableIncome < 0) taxableIncome = 0;

        Decimal totalTax = 0;
        for (HRMS_Tax_Slab__mdt slab : slabs) {
            if (taxableIncome > slab.Slab_From__c) {
                Decimal upperLimit = (slab.Slab_To__c == null || taxableIncome < slab.Slab_To__c) ? taxableIncome : slab.Slab_To__c;
                Decimal amountInSlab = upperLimit - slab.Slab_From__c;
                totalTax += amountInSlab * (slab.Tax_Rate__c / 100);
            }
        }

        // Section 87A Rebate
        if (regime == 'New Regime' && taxConfig.Rebate_87A_New_Income_Limit__c != null && taxableIncome <= taxConfig.Rebate_87A_New_Income_Limit__c) {
            Decimal rebateMax = taxConfig.Rebate_87A_New_Amount__c != null ? taxConfig.Rebate_87A_New_Amount__c : 60000;
            totalTax = Math.max(0, totalTax - rebateMax);
        } else if (regime == 'Old Regime' && taxConfig.Rebate_87A_Old_Income_Limit__c != null && taxableIncome <= taxConfig.Rebate_87A_Old_Income_Limit__c) {
            Decimal rebateMax = taxConfig.Rebate_87A_Old_Amount__c != null ? taxConfig.Rebate_87A_Old_Amount__c : 12500;
            totalTax = Math.max(0, totalTax - rebateMax);
        }

        // Apply Cess
        if (totalTax > 0) {
            Decimal cess = totalTax * (taxConfig.Cess_Rate__c != null ? taxConfig.Cess_Rate__c / 100 : 0);
            totalTax += cess;
        }

        return (totalTax / 12).setScale(2);
    }

    public static HRMS_Tax_Year_Config__mdt getActiveTaxConfig(String financialYear) {
        List<HRMS_Tax_Year_Config__mdt> configs = [
            SELECT Id, DeveloperName, Financial_Year__c, Cess_Rate__c, 
                   Std_Deduction_New_Regime__c, Std_Deduction_Old_Regime__c,
                   Surcharge_10Pct_Limit__c, Surcharge_15Pct_Limit__c,
                   Rebate_87A_New_Amount__c, Rebate_87A_New_Income_Limit__c,
                   Rebate_87A_Old_Amount__c, Rebate_87A_Old_Income_Limit__c
            FROM HRMS_Tax_Year_Config__mdt
            WHERE Financial_Year__c = :financialYear AND Is_Active__c = true
            LIMIT 1
        ];
        return configs.isEmpty() ? null : configs[0];
    }

    public class EpsEvaluationResult {
        @AuraEnabled public Boolean isExcluded { get; set; }
        @AuraEnabled public String reason { get; set; }
    }

    /**
     * @description Evaluates whether an employee is excluded / opted out of EPS-1995 per EPFO norms:
     * 1) Explicit HR/Employee EPS Opt-Out flag (Contact.EPS_Opt_Out__c)
     * 2) Age >= 58 years as of period end date (EPFO mandatory pension cutoff)
     * 3) Post-01-Sep-2014 new entrant joining without prior EPS whose contractual Basic exceeds the statutory PF wage ceiling
     */
    public static EpsEvaluationResult evaluateEpsStatus(
        Contact con,
        Decimal monthlyBasic,
        Decimal pfWageCeiling,
        Date periodEndDate
    ) {
        EpsEvaluationResult res = new EpsEvaluationResult();
        res.isExcluded = false;
        res.reason = 'Active EPS Member';
        if (con == null) return res;

        if (con.EPS_Opt_Out__c == true) {
            res.isExcluded = true;
            res.reason = 'Explicit EPS Opt-Out';
        } else if (con.Birthdate != null && periodEndDate != null && periodEndDate >= con.Birthdate.addYears(58)) {
            res.isExcluded = true;
            res.reason = 'Age 58+ EPFO Pension Cutoff';
        } else if (
            con.Date_of_joining__c != null &&
            con.Date_of_joining__c >= Date.newInstance(2014, 9, 1) &&
            con.Prior_EPS_Member__c != true &&
            monthlyBasic != null &&
            pfWageCeiling != null &&
            pfWageCeiling > 0 &&
            monthlyBasic > pfWageCeiling
        ) {
            res.isExcluded = true;
            res.reason = 'Post-Sep 2014 Joiner > PF Ceiling';
        }
        return res;
    }

    /**
     * @description Wrapper for calculation results.
     */
    public class DeductionResult {
        public Decimal pfEmployee;
        public Decimal pfEmployer;
        public Decimal pfEmployerEpf;
        public Decimal pfEmployerEps;
        public Boolean isEpsExcluded;
        public Decimal pfWageCeiling;
        public Decimal pfBaseForAdmin;
        public Decimal pfAdminRate;
        public Decimal pfDliRate;
        public Decimal esiEmployee;
        public Decimal esiEmployer;
        public Decimal pt;
        public Decimal tds;
        public Decimal totalAnnualTax;
        public Decimal cumulativeTdsPaid;
        public Integer remainingMonths;
        public String configName;
        public String statutoryRemarks;
    }

    /**
     * @description Splits the 12% Employer PF total between EPS (Account 10) and EPF (Account 1).
     * When epsExcluded is true, 100% of Employer PF goes into EPF Account 1 and EPS = 0.
     */
    public static void applyEmployerPfSplit(DeductionResult res, Decimal pfBase, Decimal epsRate, Boolean epsExcluded) {
        if (res == null) return;
        Decimal baseAmt = pfBase != null ? pfBase : 0;
        Decimal totEmployer = res.pfEmployer != null ? res.pfEmployer : 0;
        if (epsExcluded == true) {
            res.isEpsExcluded = true;
            res.pfEmployerEps = 0;
            res.pfEmployerEpf = totEmployer;
        } else {
            res.isEpsExcluded = false;
            Decimal rate = epsRate != null ? epsRate : 8.33;
            Decimal epsCalc = (baseAmt * rate / 100).setScale(2);
            res.pfEmployerEps = Math.min(totEmployer, epsCalc);
            res.pfEmployerEpf = Math.max(0, totEmployer - res.pfEmployerEps).setScale(2);
        }
    }

    /**
     * @description Overloaded calculateDeductionsForAmount for backward compatibility.
     */
    public static DeductionResult calculateDeductionsForAmount(
        Decimal grossMonthly, Decimal standardMonthlyGross, Decimal annualGross, 
        String state, String regime, String financialYear, Tax_Declaration__c td
    ) {
        return calculateDeductionsForAmount(null, grossMonthly, standardMonthlyGross, annualGross, state, regime, financialYear, td, null, null, 0);
    }

    /**
     * @description 10-parameter overload for backward compatibility (delegates to 11-parameter method).
     */
    public static DeductionResult calculateDeductionsForAmount(
        Decimal grossMonthly, Decimal standardMonthlyGross, Decimal annualGross, 
        String state, String regime, String financialYear, Tax_Declaration__c td,
        Integer month, Integer year, Decimal cumulativeTdsPaid
    ) {
        return calculateDeductionsForAmount(null, grossMonthly, standardMonthlyGross, annualGross, state, regime, financialYear, td, month, year, cumulativeTdsPaid);
    }

    /**
     * @description Calculates deductions with period-awareness, basic pay vs gross separation for PF, and dynamic Section 192 TDS amortization.
     * @param basicMonthly          Actual pro-rated monthly basic pay (PF is capped on Basic, not Gross)
     * @param grossMonthly          Actual pro-rated monthly gross (used for ESI and fallback)
     * @param standardMonthlyGross  Full monthly gross (annualGross / 12) - used for PT slab lookup
     * @param annualGross           Annual gross salary
     * @param state                 Professional Tax state
     * @param regime                Tax regime (New/Old)
     * @param financialYear         Financial year (e.g., 2026-27)
     * @param td                    Tax Declaration record
     * @param month                 Payroll month integer (1..12)
     * @param year                  Payroll year integer (e.g. 2026)
     * @param cumulativeTdsPaid     Total TDS already deducted in prior months of this FY
     */
    public static DeductionResult calculateDeductionsForAmount(
        Decimal basicMonthly,
        Decimal grossMonthly, Decimal standardMonthlyGross, Decimal annualGross, 
        String state, String regime, String financialYear, Tax_Declaration__c td,
        Integer month, Integer year, Decimal cumulativeTdsPaid
    ) {
        if (String.isBlank(financialYear)) {
            financialYear = (month != null && year != null) ? getFinancialYear(month, year) : getCurrentFinancialYear();
        }

        StatutoryEffectiveProfile profile = getStatutoryProfileForPeriod(month, year, financialYear);
        
        DeductionResult res = new DeductionResult();
        
        if (profile == null) {
            res.configName = 'No Config Found';
            res.pfEmployee = 0; res.pfEmployer = 0;
            res.pfWageCeiling = 15000; res.pfBaseForAdmin = 0;
            res.pfAdminRate = 0.005; res.pfDliRate = 0.005;
            res.esiEmployee = 0; res.esiEmployer = 0;
            res.pt = 0; res.tds = 0;
            return res;
        }

        res.configName = profile.configName;
        res.statutoryRemarks = profile.calculationRemarks;
        res.pfWageCeiling = profile.effectivePfWageCeiling;
        res.pfAdminRate = profile.pfAdminRate != null ? profile.pfAdminRate / 100 : 0.005;
        res.pfDliRate = profile.pfDliRate != null ? profile.pfDliRate / 100 : 0.005;

        // 1. PF Calculation with Dynamic / Pro-Rated Ceiling on Basic Pay (or gross if basic is null)
        Decimal pfApplicableSalary = (basicMonthly != null && basicMonthly > 0) ? basicMonthly : grossMonthly;
        Decimal pfBase = Math.min(pfApplicableSalary, profile.effectivePfWageCeiling);
        res.pfBaseForAdmin = pfBase;
        res.pfEmployee = (pfBase * profile.pfEmployeeRate / 100).setScale(2);
        res.pfEmployer = (pfBase * profile.pfEmployeeRate / 100).setScale(2); // Total 12% employer contribution (matching employee 12%)
        applyEmployerPfSplit(res, pfBase, profile.pfEmployerEpsRate, false);

        // 2. ESI Calculation (calculated on Actual Gross Monthly <= 21000)
        if (grossMonthly <= profile.esicWageCeiling) {
            res.esiEmployee = (grossMonthly * profile.esicEmployeeRate / 100).setScale(2);
            res.esiEmployer = (grossMonthly * profile.esicEmployerRate / 100).setScale(2);
        } else {
            res.esiEmployee = 0;
            res.esiEmployer = 0;
        }

        // 3. PT — Tamil Nadu levies PT on a half-yearly basis (Apr-Sep & Oct-Mar).
        //    Slab_From/Slab_To in metadata/settings store HALF-YEARLY income ranges.
        Decimal halfYearlyGross = (standardMonthlyGross != null ? standardMonthlyGross : grossMonthly) * 6;
        res.pt = calculatePTAmount(halfYearlyGross, state, financialYear, month);

        // 4. TDS Calculation with Dynamic Remaining-Months Amortization (Section 192)
        res.tds = 0;
        Decimal stdDeduction = null;
        Decimal rebateIncomeLimit = null;
        Decimal rebateAmount = null;
        Decimal cessRate = 0.04;

        if (regime == null) regime = 'New Regime';
        Boolean isOldRegime = regime.containsIgnoreCase('Old');

        // Check Custom Object HRMS_Statutory_Setting__c first (cached when inside runPayroll batch)
        HRMS_Statutory_Setting__c cts = null;
        if (batchCacheActive && taxSettingCache.containsKey(financialYear)) {
            cts = taxSettingCache.get(financialYear);
        } else {
            List<HRMS_Statutory_Setting__c> customTaxList = [
                SELECT Std_Deduction_New_Regime__c, Std_Deduction_Old_Regime__c,
                       Rebate_87A_New_Income_Limit__c, Rebate_87A_New_Amount__c,
                       Rebate_87A_Old_Income_Limit__c, Rebate_87A_Old_Amount__c,
                       Cess_Rate__c, Max_80C__c, Max_80D_Self__c, Max_24b_HomeLoan__c
                FROM HRMS_Statutory_Setting__c
                WHERE Financial_Year__c = :financialYear AND Is_Active__c = true
                LIMIT 1
            ];
            if (!customTaxList.isEmpty()) cts = customTaxList[0];
            if (batchCacheActive) taxSettingCache.put(financialYear, cts);
        }

        if (cts != null) {
            stdDeduction = isOldRegime ? cts.Std_Deduction_Old_Regime__c : cts.Std_Deduction_New_Regime__c;
            rebateIncomeLimit = isOldRegime ? cts.Rebate_87A_Old_Income_Limit__c : cts.Rebate_87A_New_Income_Limit__c;
            rebateAmount = isOldRegime ? cts.Rebate_87A_Old_Amount__c : cts.Rebate_87A_New_Amount__c;
            cessRate = cts.Cess_Rate__c != null ? cts.Cess_Rate__c / 100 : 0.04;
        } else {
            HRMS_Tax_Year_Config__mdt taxConfig;
            if (batchCacheActive && taxMdtCache.containsKey(financialYear)) {
                taxConfig = taxMdtCache.get(financialYear);
            } else {
                taxConfig = getActiveTaxConfig(financialYear);
                if (batchCacheActive) taxMdtCache.put(financialYear, taxConfig);
            }
            if (taxConfig != null) {
                stdDeduction = isOldRegime ? taxConfig.Std_Deduction_Old_Regime__c : taxConfig.Std_Deduction_New_Regime__c;
                rebateIncomeLimit = isOldRegime ? taxConfig.Rebate_87A_Old_Income_Limit__c : taxConfig.Rebate_87A_New_Income_Limit__c;
                rebateAmount = isOldRegime ? taxConfig.Rebate_87A_Old_Amount__c : taxConfig.Rebate_87A_New_Amount__c;
                cessRate = taxConfig.Cess_Rate__c != null ? taxConfig.Cess_Rate__c / 100 : 0.04;
            }
        }

        if (stdDeduction != null) {
            Decimal deductions = 0;
            // Apply 80C, 80D, Home Loan interest only if Old Regime
            if (isOldRegime && td != null) {
                deductions += td.Section_80C_Total__c != null ? Math.min(td.Section_80C_Total__c, 150000) : 0;
                deductions += td.Section_80D_Total__c != null ? td.Section_80D_Total__c : 0;
                deductions += td.Home_Loan_Interest__c != null ? Math.min(td.Home_Loan_Interest__c, 200000) : 0;
            }
            
            Decimal taxableIncome = annualGross - stdDeduction - deductions;
            if (taxableIncome < 0) taxableIncome = 0;

            // Fetch Slabs: Try Custom Object first, then MDT
            List<TaxSlabDefinition> slabs = getTaxSlabsForRegime(financialYear, isOldRegime ? 'Old' : 'New');

            Decimal totalTax = 0;
            for (TaxSlabDefinition slab : slabs) {
                if (taxableIncome > slab.slabFrom) {
                    Decimal upperLimit = (slab.slabTo == null || taxableIncome < slab.slabTo) ? taxableIncome : slab.slabTo;
                    Decimal amountInSlab = upperLimit - slab.slabFrom;
                    totalTax += amountInSlab * (slab.taxRate / 100);
                }
            }

            // Section 87A Rebate
            if (rebateIncomeLimit != null && taxableIncome <= rebateIncomeLimit) {
                Decimal maxRebate = (rebateAmount != null) ? rebateAmount : (isOldRegime ? 12500 : 60000);
                totalTax = Math.max(0, totalTax - maxRebate);
            }

            // Apply Cess
            if (totalTax > 0) {
                totalTax += totalTax * cessRate;
            } else {
                totalTax = 0;
            }

            res.totalAnnualTax = totalTax.setScale(2);

            // Dynamic Remaining Months calculation in Indian Financial Year (April..March)
            Integer remainingMonths = 12;
            if (month != null) {
                if (month >= 4) {
                    remainingMonths = 12 - (month - 4); // Apr=12, May=11, Jul=9, Sep=7, Dec=4
                } else {
                    remainingMonths = 4 - month;         // Jan=3, Feb=2, Mar=1
                }
            }
            if (remainingMonths <= 0) remainingMonths = 1;

            Decimal priorTds = (cumulativeTdsPaid != null && cumulativeTdsPaid > 0) ? cumulativeTdsPaid : 0;
            Decimal remainingTaxToDeduct = Math.max(0, totalTax - priorTds);

            res.cumulativeTdsPaid = priorTds;
            res.remainingMonths = remainingMonths;
            res.tds = (remainingTaxToDeduct / remainingMonths).setScale(2);
        }

        return res;
    }

    public class TaxSlabDefinition {
        public Decimal slabFrom;
        public Decimal slabTo;
        public Decimal taxRate;
    }

    public static List<TaxSlabDefinition> getTaxSlabsForRegime(String financialYear, String regimeKey) {
        String slabKey = financialYear + '|' + regimeKey;
        if (batchCacheActive && taxSlabsCache.containsKey(slabKey)) {
            return taxSlabsCache.get(slabKey);
        }
        List<TaxSlabDefinition> result = new List<TaxSlabDefinition>();
        
        List<HRMS_Tax_Slab_Setting__c> customSlabs = [
            SELECT Slab_From__c, Slab_To__c, Tax_Rate__c
            FROM HRMS_Tax_Slab_Setting__c
            WHERE Financial_Year__c = :financialYear AND Regime__c = :regimeKey
            ORDER BY Slab_Sequence__c ASC NULLS LAST, Slab_From__c ASC
        ];

        if (!customSlabs.isEmpty()) {
            for (HRMS_Tax_Slab_Setting__c s : customSlabs) {
                TaxSlabDefinition def = new TaxSlabDefinition();
                def.slabFrom = s.Slab_From__c != null ? s.Slab_From__c : 0;
                def.slabTo = s.Slab_To__c;
                def.taxRate = s.Tax_Rate__c != null ? s.Tax_Rate__c : 0;
                result.add(def);
            }
            if (batchCacheActive) taxSlabsCache.put(slabKey, result);
            return result;
        }

        // Fallback to MDT
        List<HRMS_Tax_Slab__mdt> slabs = [
            SELECT Slab_From__c, Slab_To__c, Tax_Rate__c
            FROM HRMS_Tax_Slab__mdt
            WHERE Financial_Year__c = :financialYear AND Regime__c = :regimeKey
            ORDER BY Slab_From__c ASC
        ];
        for (HRMS_Tax_Slab__mdt s : slabs) {
            TaxSlabDefinition def = new TaxSlabDefinition();
            def.slabFrom = s.Slab_From__c != null ? s.Slab_From__c : 0;
            def.slabTo = s.Slab_To__c;
            def.taxRate = s.Tax_Rate__c != null ? s.Tax_Rate__c : 0;
            result.add(def);
        }

        if (batchCacheActive) taxSlabsCache.put(slabKey, result);
        return result;
    }

    public static Decimal calculatePTAmount(Decimal halfYearlyGross, String state, String financialYear, Integer month) {
        if (String.isBlank(state)) return 0;

        Boolean isH2 = (month != null && (month >= 10 || month <= 3));
        String ptKey = state + '|' + financialYear;
        List<HRMS_PT_Setting__c> customPt;
        if (batchCacheActive && ptSettingCache.containsKey(ptKey)) {
            customPt = ptSettingCache.get(ptKey);
        } else {
            customPt = [
                SELECT Slab_From__c, Slab_To__c, PT_Monthly__c, PT_Half_Yearly__c, Effective_Period__c
                FROM HRMS_PT_Setting__c
                WHERE State__c = :state AND Financial_Year__c = :financialYear AND Is_Active__c = true
                ORDER BY Slab_From__c ASC
            ];
            if (batchCacheActive) ptSettingCache.put(ptKey, customPt);
        }

        if (!customPt.isEmpty()) {
            // 1. If processing an H2 month (Oct - Mar) and H2-specific slabs exist, evaluate H2 slabs
            if (isH2) {
                List<HRMS_PT_Setting__c> h2Slabs = new List<HRMS_PT_Setting__c>();
                for (HRMS_PT_Setting__c slab : customPt) {
                    if (slab.Effective_Period__c == 'H2 (Oct - Mar)') {
                        h2Slabs.add(slab);
                    }
                }
                if (!h2Slabs.isEmpty()) {
                    for (HRMS_PT_Setting__c slab : h2Slabs) {
                        if (halfYearlyGross >= slab.Slab_From__c && (slab.Slab_To__c == null || halfYearlyGross <= slab.Slab_To__c)) {
                            return slab.PT_Monthly__c != null ? slab.PT_Monthly__c : 0;
                        }
                    }
                    return 0;
                }
            }

            // 2. Otherwise (H1 Apr-Sep or Full Year standard), evaluate H1 or Full Year slabs
            for (HRMS_PT_Setting__c slab : customPt) {
                if (slab.Effective_Period__c != 'H2 (Oct - Mar)') {
                    if (halfYearlyGross >= slab.Slab_From__c && (slab.Slab_To__c == null || halfYearlyGross <= slab.Slab_To__c)) {
                        return slab.PT_Monthly__c != null ? slab.PT_Monthly__c : 0;
                    }
                }
            }

            // 3. Fallback across all active slabs for the state
            for (HRMS_PT_Setting__c slab : customPt) {
                if (halfYearlyGross >= slab.Slab_From__c && (slab.Slab_To__c == null || halfYearlyGross <= slab.Slab_To__c)) {
                    return slab.PT_Monthly__c != null ? slab.PT_Monthly__c : 0;
                }
            }
            return 0;
        }

        Map<String, List<HRMS_PT_Config__mdt>> ptMap;
        if (batchCacheActive && ptMdtCache.containsKey(state)) {
            ptMap = new Map<String, List<HRMS_PT_Config__mdt>>{ state => ptMdtCache.get(state) };
        } else {
            ptMap = getPtSlabsByState(new Set<String>{state});
            if (batchCacheActive) ptMdtCache.put(state, ptMap.containsKey(state) ? ptMap.get(state) : new List<HRMS_PT_Config__mdt>());
        }
        return calculatePT(halfYearlyGross, state, ptMap);
    }

    public static Decimal calculatePTAmount(Decimal halfYearlyGross, String state, String financialYear) {
        return calculatePTAmount(halfYearlyGross, state, financialYear, null);
    }

    private static Map<String, List<HRMS_PT_Config__mdt>> getPtSlabsByState(Set<String> states) {
        Map<String, List<HRMS_PT_Config__mdt>> statePtMap = new Map<String, List<HRMS_PT_Config__mdt>>();
        if (states.isEmpty()) return statePtMap;

        List<HRMS_PT_Config__mdt> slabs = [
            SELECT State__c, Slab_From__c, Slab_To__c, PT_Monthly__c, PT_Annual__c
            FROM HRMS_PT_Config__mdt
            WHERE State__c IN :states AND Is_Active__c = true
            ORDER BY Slab_From__c ASC
        ];

        for (HRMS_PT_Config__mdt slab : slabs) {
            if (!statePtMap.containsKey(slab.State__c)) {
                statePtMap.put(slab.State__c, new List<HRMS_PT_Config__mdt>());
            }
            statePtMap.get(slab.State__c).add(slab);
        }
        return statePtMap;
    }

    private static Decimal calculatePT(Decimal grossMonthly, String state, Map<String, List<HRMS_PT_Config__mdt>> statePtMap) {
        if (state == null || !statePtMap.containsKey(state)) return 0;
        
        for (HRMS_PT_Config__mdt slab : statePtMap.get(state)) {
            if (grossMonthly >= slab.Slab_From__c && (slab.Slab_To__c == null || grossMonthly <= slab.Slab_To__c)) {
                return slab.PT_Monthly__c;
            }
        }
        return 0;
    }

    /**
     * @description Calculates Indian Financial Year (YYYY-YY) from a Date.
     * FY runs from April 1 to March 31.
     */
    public static String getFinancialYear(Date dt) {
        if (dt == null) dt = Date.today();
        Integer month = dt.month();
        Integer year = dt.year();
        return getFinancialYear(month, year);
    }

    /**
     * @description Calculates Indian Financial Year (YYYY-YY) from month name and year.
     */
    public static String getFinancialYear(String monthName, Integer year) {
        if (year == null) year = Date.today().year();
        Integer monthNum = getMonthNumber(monthName);
        return getFinancialYear(monthNum, year);
    }

    /**
     * @description Calculates Indian Financial Year (YYYY-YY) from month integer and year.
     */
    public static String getFinancialYear(Integer month, Integer year) {
        if (year == null) year = Date.today().year();
        if (month == null) month = Date.today().month();
        
        Integer startYear;
        Integer endYear;
        
        if (month >= 4) {
            startYear = year;
            endYear = year + 1;
        } else {
            startYear = year - 1;
            endYear = year;
        }
        
        String endYearStr = String.valueOf(endYear);
        String endYearShort = endYearStr.length() >= 2 ? endYearStr.substring(endYearStr.length() - 2) : endYearStr;
        return String.valueOf(startYear) + '-' + endYearShort;
    }

    /**
     * @description Returns current financial year string (e.g., '2026-27').
     */
    public static String getCurrentFinancialYear() {
        return getFinancialYear(Date.today());
    }

    /**
     * @description Returns available financial years from active metadata, fallback to computed list.
     */
    public static List<String> getAvailableFinancialYears() {
        Set<String> fySet = new Set<String>();
        for (HRMS_Tax_Year_Config__mdt config : [
            SELECT Financial_Year__c 
            FROM HRMS_Tax_Year_Config__mdt 
            WHERE Is_Active__c = true 
            ORDER BY Financial_Year__c DESC
        ]) {
            if (String.isNotBlank(config.Financial_Year__c)) {
                fySet.add(config.Financial_Year__c);
            }
        }

        // Always ensure current FY is present
        String currentFy = getCurrentFinancialYear();
        fySet.add(currentFy);

        List<String> sortedList = new List<String>(fySet);
        sortedList.sort();
        // Return descending order
        List<String> result = new List<String>();
        for (Integer i = sortedList.size() - 1; i >= 0; i--) {
            result.add(sortedList[i]);
        }
        return result;
    }

    public static Integer getMonthNumber(String monthName) {
        Map<String, Integer> mapMonth = new Map<String, Integer>{
            'January' => 1, 'February' => 2, 'March' => 3, 'April' => 4, 'May' => 5, 'June' => 6,
            'July' => 7, 'August' => 8, 'September' => 9, 'October' => 10, 'November' => 11, 'December' => 12
        };
        return mapMonth.containsKey(monthName) ? mapMonth.get(monthName) : Date.today().month();
    }

    /**
     * @description Fetches the latest active statutory configuration.
     */
    public static HRMS_Statutory_Config__mdt getActiveStatutoryConfig() {
        List<HRMS_Statutory_Config__mdt> configs = [
            SELECT MasterLabel, DeveloperName, Financial_Year__c, Effective_From_Date__c,
                   PF_Wage_Ceiling__c, PF_Employee_Rate__c, PF_Employer_EPF_Rate__c, 
                   PF_Employer_EPS_Rate__c, PF_Admin_Rate__c, PF_DLI_Rate__c,
                   ESIC_Wage_Ceiling__c, ESIC_Employee_Rate__c, ESIC_Employer_Rate__c,
                   Labour_Code_Effective__c
            FROM HRMS_Statutory_Config__mdt
            WHERE Is_Active__c = true
            ORDER BY Effective_From_Date__c DESC NULLS LAST
            LIMIT 1
        ];
        return configs.isEmpty() ? null : configs[0];
    }
}
