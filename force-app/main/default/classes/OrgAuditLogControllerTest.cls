@isTest
private class OrgAuditLogControllerTest {

    @testSetup
    static void setupLogs() {
        List<Field_Audit_Log__c> logs = new List<Field_Audit_Log__c>{
            new Field_Audit_Log__c(
                Object_API_Name__c = 'Salary_Details__c',
                Object_Label__c = 'Salary Details',
                Record_Id__c = 'a01000000000001AAA',
                Record_Name__c = 'SAL-001',
                Action_Type__c = 'Update',
                Field_API_Name__c = 'Gross_Salary__c',
                Field_Label__c = 'Gross Salary',
                Old_Value__c = '500000',
                New_Value__c = '600000',
                Changed_By__c = UserInfo.getUserId(),
                Changed_Date__c = Datetime.now(),
                Transaction_Id__c = 'TX-AUDIT-001'
            ),
            new Field_Audit_Log__c(
                Object_API_Name__c = 'Salary_Details__c',
                Object_Label__c = 'Salary Details',
                Record_Id__c = 'a01000000000001AAA',
                Record_Name__c = 'SAL-001',
                Action_Type__c = 'Update',
                Field_API_Name__c = 'Basic_Pay__c',
                Field_Label__c = 'Basic Pay',
                Old_Value__c = '250000',
                New_Value__c = '300000',
                Changed_By__c = UserInfo.getUserId(),
                Changed_Date__c = Datetime.now(),
                Transaction_Id__c = 'TX-AUDIT-001'
            ),
            new Field_Audit_Log__c(
                Object_API_Name__c = 'Employee_Loan__c',
                Object_Label__c = 'Employee Loan',
                Record_Id__c = 'a02000000000002AAA',
                Record_Name__c = 'LN-009',
                Action_Type__c = 'Insert',
                Field_API_Name__c = '__RECORD__',
                Field_Label__c = 'Record Created',
                New_Value__c = 'Loan Amount: 30000 | Status: Active',
                Changed_By__c = UserInfo.getUserId(),
                Changed_Date__c = Datetime.now().addDays(-2),
                Transaction_Id__c = 'TX-AUDIT-002'
            )
        };
        insert logs;
    }

    @isTest
    static void testFilterMetadataAndFieldLookup() {
        Test.startTest();
        Map<String, Object> meta = OrgAuditLogController.getFilterMetadata();
        List<Map<String, String>> fields = OrgAuditLogController.getFieldsForObject('Contact');
        Test.stopTest();

        System.assertNotEquals(null, meta.get('objectOptions'));
        System.assertNotEquals(null, meta.get('userOptions'));
        System.assertNotEquals(null, meta.get('orgObjects'));
        System.assert(!fields.isEmpty(), 'Contact fields should load dynamically');
    }

    @isTest
    static void testGetAuditLogsCsvAndSiblings() {
        Test.startTest();
        Map<String, Object> allRes = OrgAuditLogController.getAuditLogs(
            null, null, null, null, null, null, null, null, 25, 1
        );
        System.assertEquals(3, (Integer) allRes.get('totalCount'));
        System.assertEquals(2, (Integer) allRes.get('distinctObjects'));

        Map<String, Object> filteredRes = OrgAuditLogController.getAuditLogs(
            'Salary_Details__c', 'Gross_Salary__c', 'Update',
            String.valueOf(UserInfo.getUserId()), 'a01000000000001AAA', 'SAL-001',
            Date.today().addDays(-1), Date.today().addDays(1), 10, 1
        );
        System.assertEquals(1, (Integer) filteredRes.get('totalCount'));

        List<Field_Audit_Log__c> csvRows = OrgAuditLogController.exportAuditLogsCsvData(
            'Salary_Details__c', null, null, null, null, null, null, null
        );
        System.assertEquals(2, csvRows.size());

        List<Field_Audit_Log__c> siblings = OrgAuditLogController.getTransactionSiblings('TX-AUDIT-001');
        System.assertEquals(2, siblings.size());
        Test.stopTest();
    }
}
