@isTest
private class StatutoryConfigAdminControllerTest {

    @isTest
    static void testGetAndSaveConfiguration() {
        Test.startTest();
        // 1. Get configuration for 2026-27 (should return pre-populated default values)
        StatutoryConfigAdminController.ConfigPayload payload = StatutoryConfigAdminController.getConfiguration('2026-27');
        System.assertNotEquals(null, payload, 'Payload should not be null');
        System.assertNotEquals(null, payload.setting, 'Setting should be pre-populated');
        System.assertEquals('2026-27', payload.setting.Financial_Year__c, 'FY should match');
        System.assert(payload.taxSlabsNew.size() > 0, 'New regime slabs should exist');
        System.assert(payload.taxSlabsOld.size() > 0, 'Old regime slabs should exist');
        System.assert(payload.ptSlabs.size() > 0, 'PT slabs should exist');

        // 2. Modify a setting and save
        payload.setting.PF_Wage_Ceiling__c = 15000;
        payload.setting.Revised_PF_Ceiling__c = 25000;
        payload.setting.Effective_From_Date__c = Date.newInstance(2026, 9, 17);
        payload.setting.Revised_PF_Employee_Rate__c = 12.50;
        payload.setting.PF_Rate_Revision_Effective_Date__c = Date.newInstance(2026, 10, 1);
        payload.setting.Revised_ESIC_Wage_Ceiling__c = 25000;
        payload.setting.Revised_ESIC_Employee_Rate__c = 1.00;
        payload.setting.Revised_ESIC_Employer_Rate__c = 4.00;
        payload.setting.ESIC_Revision_Effective_Date__c = Date.newInstance(2026, 10, 1);
        payload.setting.Is_Active__c = true;

        StatutoryConfigAdminController.SaveResult res = StatutoryConfigAdminController.saveConfiguration(
            payload.setting, payload.taxSlabsNew, payload.taxSlabsOld, payload.ptSlabs
        );
        System.assertEquals(true, res.success, 'Save should succeed: ' + res.message);

        // 3. Verify it retrieves from CustomObject
        StatutoryConfigAdminController.ConfigPayload reloaded = StatutoryConfigAdminController.getConfiguration('2026-27');
        System.assertEquals('CustomObject', reloaded.source, 'Source should now be CustomObject');
        System.assertEquals(15000, reloaded.setting.PF_Wage_Ceiling__c, 'PF Ceiling should match saved value');
        System.assertEquals(12.50, reloaded.setting.Revised_PF_Employee_Rate__c, 'Revised PF rate should match');
        System.assertEquals(25000, reloaded.setting.Revised_ESIC_Wage_Ceiling__c, 'Revised ESIC ceiling should match');
        System.assertNotEquals(0, reloaded.ptSlabs.size(), 'PT slabs should be present');
        System.assertEquals(180, reloaded.ptSlabs[1].PT_Half_Yearly__c, 'Half-yearly PT should be 180 for 30/mo');

        // Test dynamic metadata
        List<StatutoryConfigAdminController.DynamicFieldDto> dynamicFields = StatutoryConfigAdminController.getDynamicTaxFieldMetadata();
        System.assertNotEquals(null, dynamicFields, 'Dynamic fields list should not be null');

        // 4. Test initialize from standards
        StatutoryConfigAdminController.SaveResult initRes = StatutoryConfigAdminController.initializeFromGovernmentStandards('2027-28');
        System.assertEquals(true, initRes.success, 'Initialize should succeed');

        List<String> years = StatutoryConfigAdminController.getAvailableFinancialYears();
        System.assert(years.size() >= 2, 'Should have multiple FYs');
        Test.stopTest();
    }
}
