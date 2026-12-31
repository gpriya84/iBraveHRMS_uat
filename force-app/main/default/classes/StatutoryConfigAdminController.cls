/**
 * @description Controller for the HR Admin Statutory & Tax Configuration Hub.
 * Provides full management of EPF/EPS, ESIC, Union Budget Income Tax Slabs, and State Professional Tax Slabs
 * without requiring access to Salesforce Setup or Custom Metadata Types.
 */
public without sharing class StatutoryConfigAdminController {

    public class DynamicFieldDto {
        @AuraEnabled public String apiName { get; set; }
        @AuraEnabled public String label { get; set; }
        @AuraEnabled public String type { get; set; }
        @AuraEnabled public Boolean isCurrency { get; set; }
        @AuraEnabled public Boolean isPercent { get; set; }
        @AuraEnabled public Boolean isCheckbox { get; set; }
        @AuraEnabled public Boolean isDate { get; set; }
        @AuraEnabled public Boolean isNumber { get; set; }
        @AuraEnabled public Boolean isText { get; set; }
    }

    public class ConfigPayload {
        @AuraEnabled public HRMS_Statutory_Setting__c setting { get; set; }
        @AuraEnabled public List<HRMS_Tax_Slab_Setting__c> taxSlabsNew { get; set; }
        @AuraEnabled public List<HRMS_Tax_Slab_Setting__c> taxSlabsOld { get; set; }
        @AuraEnabled public List<HRMS_PT_Setting__c> ptSlabs { get; set; }
        @AuraEnabled public List<String> availableYears { get; set; }
        @AuraEnabled public String source { get; set; } // 'CustomObject' or 'MetadataDefaults'
        @AuraEnabled public List<DynamicFieldDto> dynamicTaxFields { get; set; }
    }

    public class SaveResult {
        @AuraEnabled public Boolean success { get; set; }
        @AuraEnabled public String message { get; set; }
        @AuraEnabled public Datetime savedAt { get; set; }
    }

    /**
     * @description Dynamically describes the fields configured in the Field Set
     */
    @AuraEnabled(cacheable=true)
    public static List<DynamicFieldDto> getDynamicTaxFieldMetadata() {
        List<DynamicFieldDto> fieldList = new List<DynamicFieldDto>();
        Schema.FieldSet fs = Schema.SObjectType.HRMS_Statutory_Setting__c.fieldSets.getMap().get('Tax_Parameters_Custom_Fields');
        if (fs == null) {
            return fieldList;
        }

        for (Schema.FieldSetMember fsm : fs.getFields()) {
            DynamicFieldDto dto = new DynamicFieldDto();
            dto.apiName = fsm.getFieldPath();
            dto.label = fsm.getLabel();
            Schema.DisplayType dt = fsm.getType();
            dto.type = String.valueOf(dt).toLowerCase();
            dto.isCurrency = (dt == Schema.DisplayType.CURRENCY);
            dto.isPercent  = (dt == Schema.DisplayType.PERCENT);
            dto.isCheckbox = (dt == Schema.DisplayType.BOOLEAN);
            dto.isDate     = (dt == Schema.DisplayType.DATE || dt == Schema.DisplayType.DATETIME);
            dto.isNumber   = (dt == Schema.DisplayType.INTEGER || dt == Schema.DisplayType.DOUBLE);
            dto.isText     = (!dto.isCurrency && !dto.isPercent && !dto.isCheckbox && !dto.isDate && !dto.isNumber);
            fieldList.add(dto);
        }
        return fieldList;
    }

    /**
     * @description Retrieves the full statutory configuration payload for a given Financial Year.
     * Pre-populates from Custom Objects if present, or seeds standard government defaults.
     */
    @AuraEnabled
    public static ConfigPayload getConfiguration(String financialYear) {
        PayrollSecurityUtil.assertPayrollAdmin();
        ConfigPayload payload = new ConfigPayload();
        payload.taxSlabsNew = new List<HRMS_Tax_Slab_Setting__c>();
        payload.taxSlabsOld = new List<HRMS_Tax_Slab_Setting__c>();
        payload.ptSlabs = new List<HRMS_PT_Setting__c>();
        payload.availableYears = getAvailableFinancialYears();
        payload.dynamicTaxFields = getDynamicTaxFieldMetadata();

        if (String.isBlank(financialYear)) {
            financialYear = PayrollCalculationService.getCurrentFinancialYear();
        }

        Set<String> queryFields = new Set<String>{
            'Id', 'Name', 'Financial_Year__c', 'Is_Active__c',
            'PF_Wage_Ceiling__c', 'Revised_PF_Ceiling__c', 'Effective_From_Date__c',
            'PF_Employee_Rate__c', 'PF_Employer_EPF_Rate__c', 'PF_Employer_EPS_Rate__c',
            'PF_Admin_Rate__c', 'PF_DLI_Rate__c',
            'Revised_PF_Employee_Rate__c', 'Revised_PF_Employer_EPF_Rate__c', 'Revised_PF_Employer_EPS_Rate__c',
            'Revised_PF_Admin_Rate__c', 'Revised_PF_DLI_Rate__c', 'PF_Rate_Revision_Effective_Date__c',
            'ESIC_Wage_Ceiling__c', 'ESIC_Employee_Rate__c', 'ESIC_Employer_Rate__c',
            'Revised_ESIC_Wage_Ceiling__c', 'Revised_ESIC_Employee_Rate__c', 'Revised_ESIC_Employer_Rate__c',
            'ESIC_Revision_Effective_Date__c',
            'Std_Deduction_New_Regime__c', 'Std_Deduction_Old_Regime__c',
            'Rebate_87A_New_Income_Limit__c', 'Rebate_87A_New_Amount__c',
            'Rebate_87A_Old_Income_Limit__c', 'Rebate_87A_Old_Amount__c',
            'Cess_Rate__c', 'Max_80C__c', 'Max_80D_Self__c', 'Max_80D_Parents__c',
            'Max_24b_HomeLoan__c', 'Max_80CCD1B_NPS__c', 'New_Regime_Default__c',
            'LastModifiedBy.Name', 'LastModifiedDate'
        };

        if (payload.dynamicTaxFields != null) {
            for (DynamicFieldDto df : payload.dynamicTaxFields) {
                queryFields.add(df.apiName.toLowerCase());
            }
        }

        String soql = 'SELECT ' + String.join(new List<String>(queryFields), ', ') 
                    + ' FROM HRMS_Statutory_Setting__c WHERE Financial_Year__c = :financialYear LIMIT 1';

        List<HRMS_Statutory_Setting__c> existingSettings = Database.query(soql);

        if (!existingSettings.isEmpty()) {
            payload.setting = existingSettings[0];
            payload.source = 'CustomObject';

            for (HRMS_Tax_Slab_Setting__c slab : [
                SELECT Id, Financial_Year__c, Regime__c, Slab_Sequence__c, Slab_From__c, Slab_To__c, Tax_Rate__c
                FROM HRMS_Tax_Slab_Setting__c
                WHERE Statutory_Setting__c = :payload.setting.Id OR Financial_Year__c = :financialYear
                ORDER BY Regime__c ASC, Slab_Sequence__c ASC NULLS LAST, Slab_From__c ASC
            ]) {
                if (slab.Regime__c == 'New' || slab.Regime__c == 'New Regime') {
                    payload.taxSlabsNew.add(slab);
                } else {
                    payload.taxSlabsOld.add(slab);
                }
            }

            payload.ptSlabs = [
                SELECT Id, Financial_Year__c, State__c, Slab_From__c, Slab_To__c, PT_Monthly__c, PT_Half_Yearly__c, PT_Annual__c, Effective_Period__c, Is_Active__c
                FROM HRMS_PT_Setting__c
                WHERE Statutory_Setting__c = :payload.setting.Id OR Financial_Year__c = :financialYear
                ORDER BY State__c ASC, Effective_Period__c ASC NULLS LAST, Slab_From__c ASC
            ];
        }

        // If no records or slabs exist yet, generate standard pre-filled defaults
        if (payload.setting == null) {
            payload.setting = buildDefaultSetting(financialYear);
            payload.source = 'MetadataDefaults';
        }

        if (payload.taxSlabsNew.isEmpty()) {
            payload.taxSlabsNew = buildDefaultNewTaxSlabs(financialYear);
        }
        if (payload.taxSlabsOld.isEmpty()) {
            payload.taxSlabsOld = buildDefaultOldTaxSlabs(financialYear);
        }
        if (payload.ptSlabs.isEmpty()) {
            payload.ptSlabs = buildDefaultPtSlabs(financialYear);
        }

        return payload;
    }

    /**
     * @description Saves the full statutory configuration and child slabs.
     */
    @AuraEnabled
    public static SaveResult saveConfiguration(
        HRMS_Statutory_Setting__c setting,
        List<HRMS_Tax_Slab_Setting__c> taxSlabsNew,
        List<HRMS_Tax_Slab_Setting__c> taxSlabsOld,
        List<HRMS_PT_Setting__c> ptSlabs
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        SaveResult res = new SaveResult();
        if (setting == null || String.isBlank(setting.Financial_Year__c)) {
            res.success = false;
            res.message = 'Financial Year is mandatory.';
            return res;
        }

        try {
            // Validation guardrails
            if (setting.PF_Wage_Ceiling__c == null || setting.PF_Wage_Ceiling__c < 0) {
                throw new AuraHandledException('PF Wage Ceiling cannot be negative.');
            }
            if (setting.ESIC_Wage_Ceiling__c == null || setting.ESIC_Wage_Ceiling__c < 0) {
                throw new AuraHandledException('ESIC Wage Ceiling cannot be negative.');
            }
            if (setting.PF_Employee_Rate__c == null || setting.PF_Employee_Rate__c < 0 || setting.PF_Employee_Rate__c > 100) {
                throw new AuraHandledException('PF Employee rate must be between 0 and 100%.');
            }

            if (String.isBlank(setting.Name)) {
                setting.Name = 'FY ' + setting.Financial_Year__c;
            }

            // Save Master Setting
            upsert setting Financial_Year__c;

            // Handle Active Year exclusivity (only one active configuration per financial year)
            if (setting.Is_Active__c) {
                List<HRMS_Statutory_Setting__c> otherSettingsForSameYear = [
                    SELECT Id, Is_Active__c FROM HRMS_Statutory_Setting__c 
                    WHERE Financial_Year__c = :setting.Financial_Year__c 
                      AND Id != :setting.Id 
                      AND Is_Active__c = true
                ];
                for (HRMS_Statutory_Setting__c o : otherSettingsForSameYear) {
                    o.Is_Active__c = false;
                }
                if (!otherSettingsForSameYear.isEmpty()) {
                    update otherSettingsForSameYear;
                }
            }

            // Reconcile Tax Slabs
            List<HRMS_Tax_Slab_Setting__c> allSlabsToUpsert = new List<HRMS_Tax_Slab_Setting__c>();
            Integer seq = 1;
            if (taxSlabsNew != null) {
                for (HRMS_Tax_Slab_Setting__c s : taxSlabsNew) {
                    s.Statutory_Setting__c = setting.Id;
                    s.Financial_Year__c = setting.Financial_Year__c;
                    s.Regime__c = 'New';
                    s.Slab_Sequence__c = seq++;
                    allSlabsToUpsert.add(s);
                }
            }
            seq = 1;
            if (taxSlabsOld != null) {
                for (HRMS_Tax_Slab_Setting__c s : taxSlabsOld) {
                    s.Statutory_Setting__c = setting.Id;
                    s.Financial_Year__c = setting.Financial_Year__c;
                    s.Regime__c = 'Old';
                    s.Slab_Sequence__c = seq++;
                    allSlabsToUpsert.add(s);
                }
            }

            // Clean up obsolete slabs for this setting and re-insert
            delete [SELECT Id FROM HRMS_Tax_Slab_Setting__c WHERE Statutory_Setting__c = :setting.Id OR Financial_Year__c = :setting.Financial_Year__c];
            for (HRMS_Tax_Slab_Setting__c s : allSlabsToUpsert) {
                s.Id = null; // Fresh insert
            }
            if (!allSlabsToUpsert.isEmpty()) {
                insert allSlabsToUpsert;
            }

            // Reconcile PT Slabs
            delete [SELECT Id FROM HRMS_PT_Setting__c WHERE Statutory_Setting__c = :setting.Id OR Financial_Year__c = :setting.Financial_Year__c];
            if (ptSlabs != null && !ptSlabs.isEmpty()) {
                for (HRMS_PT_Setting__c pt : ptSlabs) {
                    pt.Id = null;
                    pt.Statutory_Setting__c = setting.Id;
                    pt.Financial_Year__c = setting.Financial_Year__c;
                    pt.Is_Active__c = true;
                    if (String.isBlank(pt.Effective_Period__c)) {
                        pt.Effective_Period__c = 'Full Year';
                    }
                    if (pt.PT_Half_Yearly__c == null && pt.PT_Monthly__c != null) {
                        pt.PT_Half_Yearly__c = (pt.PT_Monthly__c * 6).setScale(2, System.RoundingMode.HALF_UP);
                    }
                    if (pt.PT_Annual__c == null && pt.PT_Half_Yearly__c != null) {
                        pt.PT_Annual__c = (pt.PT_Half_Yearly__c * 2).setScale(2, System.RoundingMode.HALF_UP);
                    }
                }
                insert ptSlabs;
            }

            res.success = true;
            res.message = 'Statutory configuration for FY ' + setting.Financial_Year__c + ' saved and activated successfully!';
            res.savedAt = Datetime.now();
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Error saving statutory configuration: ' + ex.getMessage();
        }

        return res;
    }

    /**
     * @description Seeds standard Government norm records for a financial year.
     */
    @AuraEnabled
    public static SaveResult initializeFromGovernmentStandards(String financialYear) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (String.isBlank(financialYear)) {
            financialYear = PayrollCalculationService.getCurrentFinancialYear();
        }

        HRMS_Statutory_Setting__c s = buildDefaultSetting(financialYear);
        s.Is_Active__c = true;
        List<HRMS_Tax_Slab_Setting__c> newSlabs = buildDefaultNewTaxSlabs(financialYear);
        List<HRMS_Tax_Slab_Setting__c> oldSlabs = buildDefaultOldTaxSlabs(financialYear);
        List<HRMS_PT_Setting__c> ptSlabs = buildDefaultPtSlabs(financialYear);

        return saveConfiguration(s, newSlabs, oldSlabs, ptSlabs);
    }

    /**
     * @description Returns available financial years for the dropdown.
     */
    @AuraEnabled(cacheable=true)
    public static List<String> getAvailableFinancialYears() {
        Set<String> yearSet = new Set<String>();

        // Dynamically generate a rolling window around current date (past 2 years to future 4 years)
        Integer curYear = Date.today().year();
        Integer startYear = (Date.today().month() < 4) ? (curYear - 1) : curYear;
        for (Integer offset = -2; offset <= 4; offset++) {
            Integer y = startYear + offset;
            String nextTwoDigits = String.valueOf(Math.mod(y + 1, 100));
            if (nextTwoDigits.length() == 1) {
                nextTwoDigits = '0' + nextTwoDigits;
            }
            yearSet.add(y + '-' + nextTwoDigits);
        }

        for (HRMS_Statutory_Setting__c s : [SELECT Financial_Year__c FROM HRMS_Statutory_Setting__c WHERE Financial_Year__c != null]) {
            yearSet.add(s.Financial_Year__c);
        }

        List<String> sorted = new List<String>(yearSet);
        sorted.sort();
        return sorted;
    }

    // =========================================================================
    // FACTORY STANDARD DEFAULTS (Exact match to CBDT & EPFO Govt Rules)
    // =========================================================================

    private static HRMS_Statutory_Setting__c buildDefaultSetting(String fy) {
        HRMS_Statutory_Setting__c s = new HRMS_Statutory_Setting__c();
        s.Name = 'FY ' + fy;
        s.Financial_Year__c = fy;
        s.Is_Active__c = false; // Unsaved default template is not active until explicitly saved & activated

        // EPFO
        s.PF_Wage_Ceiling__c = 15000;
        s.Revised_PF_Ceiling__c = 25000;
        s.Effective_From_Date__c = Date.newInstance(2026, 9, 17);
        s.PF_Employee_Rate__c = 12.00;
        s.PF_Employer_EPF_Rate__c = 3.67;
        s.PF_Employer_EPS_Rate__c = 8.33;
        s.PF_Admin_Rate__c = 0.50;
        s.PF_DLI_Rate__c = 0.50;

        // ESIC
        s.ESIC_Wage_Ceiling__c = 21000;
        s.ESIC_Employee_Rate__c = 0.75;
        s.ESIC_Employer_Rate__c = 3.25;

        // Mid-Year Revisions (default null until government gazette amendment)
        s.Revised_PF_Employee_Rate__c = null;
        s.Revised_PF_Employer_EPF_Rate__c = null;
        s.Revised_PF_Employer_EPS_Rate__c = null;
        s.Revised_PF_Admin_Rate__c = null;
        s.Revised_PF_DLI_Rate__c = null;
        s.PF_Rate_Revision_Effective_Date__c = null;
        s.Revised_ESIC_Wage_Ceiling__c = null;
        s.Revised_ESIC_Employee_Rate__c = null;
        s.Revised_ESIC_Employer_Rate__c = null;
        s.ESIC_Revision_Effective_Date__c = null;

        // Union Budget CBDT Section 115BAC & Old
        s.Std_Deduction_New_Regime__c = 75000;
        s.Std_Deduction_Old_Regime__c = 50000;
        s.Rebate_87A_New_Income_Limit__c = 1200000;
        s.Rebate_87A_New_Amount__c = 60000;
        s.Rebate_87A_Old_Income_Limit__c = 500000;
        s.Rebate_87A_Old_Amount__c = 12500;
        s.Cess_Rate__c = 4.00;
        s.Max_80C__c = 150000;
        s.Max_80D_Self__c = 25000;
        s.Max_80D_Parents__c = 25000;
        s.Max_24b_HomeLoan__c = 200000;
        s.Max_80CCD1B_NPS__c = 50000;
        s.New_Regime_Default__c = true;

        return s;
    }

    private static List<HRMS_Tax_Slab_Setting__c> buildDefaultNewTaxSlabs(String fy) {
        List<HRMS_Tax_Slab_Setting__c> listSlabs = new List<HRMS_Tax_Slab_Setting__c>();
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 1, Slab_From__c = 0, Slab_To__c = 400000, Tax_Rate__c = 0));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 2, Slab_From__c = 400001, Slab_To__c = 800000, Tax_Rate__c = 5));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 3, Slab_From__c = 800001, Slab_To__c = 1200000, Tax_Rate__c = 10));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 4, Slab_From__c = 1200001, Slab_To__c = 1600000, Tax_Rate__c = 15));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 5, Slab_From__c = 1600001, Slab_To__c = 2000000, Tax_Rate__c = 20));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 6, Slab_From__c = 2000001, Slab_To__c = 2400000, Tax_Rate__c = 25));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'New', Slab_Sequence__c = 7, Slab_From__c = 2400001, Slab_To__c = null, Tax_Rate__c = 30));
        return listSlabs;
    }

    private static List<HRMS_Tax_Slab_Setting__c> buildDefaultOldTaxSlabs(String fy) {
        List<HRMS_Tax_Slab_Setting__c> listSlabs = new List<HRMS_Tax_Slab_Setting__c>();
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'Old', Slab_Sequence__c = 1, Slab_From__c = 0, Slab_To__c = 250000, Tax_Rate__c = 0));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'Old', Slab_Sequence__c = 2, Slab_From__c = 250001, Slab_To__c = 500000, Tax_Rate__c = 5));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'Old', Slab_Sequence__c = 3, Slab_From__c = 500001, Slab_To__c = 1000000, Tax_Rate__c = 20));
        listSlabs.add(new HRMS_Tax_Slab_Setting__c(Financial_Year__c = fy, Regime__c = 'Old', Slab_Sequence__c = 4, Slab_From__c = 1000001, Slab_To__c = null, Tax_Rate__c = 30));
        return listSlabs;
    }

    private static List<HRMS_PT_Setting__c> buildDefaultPtSlabs(String fy) {
        List<HRMS_PT_Setting__c> ptList = new List<HRMS_PT_Setting__c>();
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 0, Slab_To__c = 21000, PT_Monthly__c = 0, PT_Half_Yearly__c = 0, PT_Annual__c = 0, Is_Active__c = true));
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 21001, Slab_To__c = 30000, PT_Monthly__c = 30, PT_Half_Yearly__c = 180, PT_Annual__c = 360, Is_Active__c = true));
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 30001, Slab_To__c = 45000, PT_Monthly__c = 70.83, PT_Half_Yearly__c = 425, PT_Annual__c = 850, Is_Active__c = true));
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 45001, Slab_To__c = 60000, PT_Monthly__c = 155, PT_Half_Yearly__c = 930, PT_Annual__c = 1860, Is_Active__c = true));
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 60001, Slab_To__c = 75000, PT_Monthly__c = 170.83, PT_Half_Yearly__c = 1025, PT_Annual__c = 2050, Is_Active__c = true));
        ptList.add(new HRMS_PT_Setting__c(Financial_Year__c = fy, State__c = 'Tamil Nadu', Effective_Period__c = 'Full Year', Slab_From__c = 75001, Slab_To__c = null, PT_Monthly__c = 208.33, PT_Half_Yearly__c = 1250, PT_Annual__c = 2500, Is_Active__c = true));
        return ptList;
    }
}
