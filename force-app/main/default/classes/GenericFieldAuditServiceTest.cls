@isTest
private class GenericFieldAuditServiceTest {

    private static Audit_Tracked_Object__mdt buildMockConfig(
        String objApi, Boolean trackAll, String trackedCsv, String excludedCsv
    ) {
        Map<String, Object> m = new Map<String, Object>{
            'Object_API_Name__c' => objApi,
            'Is_Active__c'       => true,
            'Track_All_Fields__c'=> trackAll,
            'Tracked_Fields__c'  => trackedCsv,
            'Excluded_Fields__c' => excludedCsv,
            'Track_Insert__c'    => true,
            'Track_Update__c'    => true,
            'Track_Delete__c'    => true,
            'Track_Undelete__c'  => true
        };
        return (Audit_Tracked_Object__mdt) JSON.deserialize(JSON.serialize(m), Audit_Tracked_Object__mdt.class);
    }

    @isTest
    static void testInsertUpdateDeleteUndelete_TrackedFields() {
        GenericFieldAuditService.testConfigOverrides = new Map<String, Audit_Tracked_Object__mdt>{
            'Account' => buildMockConfig('Account', false, 'Name,Phone,AnnualRevenue,Description', 'Description')
        };

        Account acc = new Account(Name = 'Audit Test Corp', Phone = '9999999999', AnnualRevenue = 100000);
        insert acc;

        Test.startTest();
        // 1. Simulate AFTER_INSERT
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc }, null, System.TriggerOperation.AFTER_INSERT
        );

        // 2. Simulate AFTER_UPDATE (change Name & AnnualRevenue; keep Phone same; change excluded Description; test Decimal 100000.00 equality)
        Account oldAcc = acc.clone(true, true, true, true);
        acc.Name = 'Audit Test Corp Pvt Ltd';
        acc.AnnualRevenue = 250000;
        acc.Description = 'Excluded change';

        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            new Map<Id, SObject>{ acc.Id => oldAcc },
            System.TriggerOperation.AFTER_UPDATE
        );

        // Numeric scale equality check: 250000 vs 250000.00 must NOT log a diff
        System.assertEquals(true, GenericFieldAuditService.areValuesEqual(250000, 250000.00, Schema.DisplayType.CURRENCY));
        System.assertEquals(true, GenericFieldAuditService.areValuesEqual(null, '   ', Schema.DisplayType.STRING));
        System.assertEquals(false, GenericFieldAuditService.areValuesEqual(true, false, Schema.DisplayType.BOOLEAN));

        // 3. Simulate AFTER_DELETE
        GenericFieldAuditService.captureAuditLogs(
            null,
            new Map<Id, SObject>{ acc.Id => acc },
            System.TriggerOperation.AFTER_DELETE
        );

        // 4. Simulate AFTER_UNDELETE
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            null,
            System.TriggerOperation.AFTER_UNDELETE
        );
        Test.stopTest();

        List<Field_Audit_Log__c> logs = [
            SELECT Action_Type__c, Field_API_Name__c, Old_Value__c, New_Value__c
            FROM Field_Audit_Log__c
            WHERE Record_Id__c = :String.valueOf(acc.Id)
            ORDER BY CreatedDate ASC
        ];

        Boolean hasInsert = false, hasNameUpdate = false, hasRevUpdate = false, hasDelete = false, hasUndelete = false, hasExcluded = false;
        for (Field_Audit_Log__c l : logs) {
            if (l.Action_Type__c == 'Insert') hasInsert = true;
            if (l.Action_Type__c == 'Update' && l.Field_API_Name__c == 'Name') {
                hasNameUpdate = true;
                System.assertEquals('Audit Test Corp', l.Old_Value__c);
                System.assertEquals('Audit Test Corp Pvt Ltd', l.New_Value__c);
            }
            if (l.Action_Type__c == 'Update' && l.Field_API_Name__c == 'AnnualRevenue') {
                hasRevUpdate = true;
                System.assertEquals('100000', l.Old_Value__c);
                System.assertEquals('250000', l.New_Value__c);
            }
            if (l.Action_Type__c == 'Update' && l.Field_API_Name__c == 'Description') hasExcluded = true;
            if (l.Action_Type__c == 'Delete') hasDelete = true;
            if (l.Action_Type__c == 'Undelete') hasUndelete = true;
        }

        System.assert(hasInsert, 'Insert log should be captured');
        System.assert(hasNameUpdate, 'Name update log should be captured');
        System.assert(hasRevUpdate, 'AnnualRevenue update log should be captured');
        System.assertEquals(false, hasExcluded, 'Excluded field must not be logged');
        System.assert(hasDelete, 'Delete log should be captured');
        System.assert(hasUndelete, 'Undelete log should be captured');
    }

    @isTest
    static void testTrackAllFields_And_BypassGuards() {
        GenericFieldAuditService.testConfigOverrides = new Map<String, Audit_Tracked_Object__mdt>{
            'Account' => buildMockConfig('Account', true, null, null)
        };

        Account acc = new Account(Name = 'All Fields Co', Website = 'https://example.com');
        insert acc;
        Account oldAcc = acc.clone(true, true, true, true);
        acc.Website = 'https://quadrobay.com';

        Test.startTest();
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            new Map<Id, SObject>{ acc.Id => oldAcc },
            System.TriggerOperation.AFTER_UPDATE
        );

        // Bypass guard check
        GenericFieldAuditService.bypassAudit = true;
        Account oldAcc2 = acc.clone(true, true, true, true);
        acc.Website = 'https://bypassed.com';
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            new Map<Id, SObject>{ acc.Id => oldAcc2 },
            System.TriggerOperation.AFTER_UPDATE
        );
        GenericFieldAuditService.bypassAudit = false;

        // Self-recursion guard check on Field_Audit_Log__c
        Field_Audit_Log__c dummyLog = new Field_Audit_Log__c(
            Object_API_Name__c = 'Account', Record_Id__c = String.valueOf(acc.Id),
            Action_Type__c = 'Insert', Field_API_Name__c = '__RECORD__', Changed_Date__c = Datetime.now()
        );
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ dummyLog }, null, System.TriggerOperation.AFTER_INSERT
        );
        Test.stopTest();

        List<Field_Audit_Log__c> webLogs = [
            SELECT New_Value__c FROM Field_Audit_Log__c
            WHERE Record_Id__c = :String.valueOf(acc.Id) AND Field_API_Name__c = 'Website'
        ];
        System.assertEquals(1, webLogs.size(), 'Only non-bypassed update should log');
        System.assertEquals('https://quadrobay.com', webLogs[0].New_Value__c);
    }

    @isTest
    static void testRecursionGuard_DeduplicatesSameOpAndField() {
        GenericFieldAuditService.resetTransactionState();
        GenericFieldAuditService.testConfigOverrides = new Map<String, Audit_Tracked_Object__mdt>{
            'Account' => buildMockConfig('Account', false, 'Name,Phone,AnnualRevenue', null)
        };

        Account acc = new Account(Name = 'Recursion Corp', Phone = '1111111111', AnnualRevenue = 50000);
        insert acc;

        Test.startTest();
        // Simulate duplicate AFTER_INSERT trigger re-entry
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc }, null, System.TriggerOperation.AFTER_INSERT
        );
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc }, null, System.TriggerOperation.AFTER_INSERT
        );

        // Simulate duplicate AFTER_UPDATE trigger re-entry on Name
        Account oldAcc1 = acc.clone(true, true, true, true);
        acc.Name = 'Recursion Corp v2';
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            new Map<Id, SObject>{ acc.Id => oldAcc1 },
            System.TriggerOperation.AFTER_UPDATE
        );
        // Re-entry trying to re-log Name again on same record in same transaction
        Account oldAcc2 = acc.clone(true, true, true, true);
        acc.Name = 'Recursion Corp v3';
        // Different field on same record should still log
        acc.Phone = '2222222222';
        GenericFieldAuditService.captureAuditLogs(
            new List<SObject>{ acc },
            new Map<Id, SObject>{ acc.Id => oldAcc2 },
            System.TriggerOperation.AFTER_UPDATE
        );
        Test.stopTest();

        Integer insertCount = [
            SELECT COUNT() FROM Field_Audit_Log__c
            WHERE Record_Id__c = :String.valueOf(acc.Id) AND Action_Type__c = 'Insert'
        ];
        Integer nameUpdateCount = [
            SELECT COUNT() FROM Field_Audit_Log__c
            WHERE Record_Id__c = :String.valueOf(acc.Id) AND Action_Type__c = 'Update' AND Field_API_Name__c = 'Name'
        ];
        Integer phoneUpdateCount = [
            SELECT COUNT() FROM Field_Audit_Log__c
            WHERE Record_Id__c = :String.valueOf(acc.Id) AND Action_Type__c = 'Update' AND Field_API_Name__c = 'Phone'
        ];

        System.assertEquals(1, insertCount, 'Duplicate AFTER_INSERT in same transaction must log only once');
        System.assertEquals(1, nameUpdateCount, 'Duplicate AFTER_UPDATE for same record & field in same transaction must be suppressed');
        System.assertEquals(1, phoneUpdateCount, 'Distinct field edit on same record must still log');
    }

    @isTest
    static void testBulkMigration_200RecordsChunk() {
        GenericFieldAuditService.resetTransactionState();
        GenericFieldAuditService.testConfigOverrides = new Map<String, Audit_Tracked_Object__mdt>{
            'Account' => buildMockConfig('Account', false, 'Name,Phone', null)
        };

        List<Account> bulkAccts = new List<Account>();
        for (Integer i = 0; i < 200; i++) {
            bulkAccts.add(new Account(Name = 'Bulk Co ' + i, Phone = '9000000' + i));
        }
        insert bulkAccts;

        Map<Id, SObject> oldMap = new Map<Id, SObject>();
        for (Account a : bulkAccts) {
            oldMap.put(a.Id, a.clone(true, true, true, true));
            a.Phone = '8000000' + a.Name.substringAfter('Bulk Co ');
        }

        Test.startTest();
        GenericFieldAuditService.captureAuditLogs(bulkAccts, null, System.TriggerOperation.AFTER_INSERT);
        GenericFieldAuditService.captureAuditLogs(bulkAccts, oldMap, System.TriggerOperation.AFTER_UPDATE);
        Test.stopTest();

        Integer totalLogs = [SELECT COUNT() FROM Field_Audit_Log__c WHERE Object_API_Name__c = 'Account'];
        System.assertEquals(400, totalLogs, 'Expected 200 Insert + 200 Update logs for 200-record bulk chunk');
    }

    @isTest
    static void testGovernorGuard_QueueableSpillover() {
        GenericFieldAuditService.resetTransactionState();
        GenericFieldAuditService.testConfigOverrides = new Map<String, Audit_Tracked_Object__mdt>{
            'Account' => buildMockConfig('Account', false, 'Name', null)
        };
        // Force remaining sync DML row budget below reserve so logs offload cleanly to AsyncAuditInsertJob
        GenericFieldAuditService.testMaxSyncDmlRowsOverride = 5;

        List<Account> accts = new List<Account>();
        for (Integer i = 0; i < 15; i++) {
            accts.add(new Account(Name = 'Async Spillover ' + i));
        }
        insert accts;

        Test.startTest();
        GenericFieldAuditService.captureAuditLogs(accts, null, System.TriggerOperation.AFTER_INSERT);
        Test.stopTest();

        Integer asyncLoggedCount = [SELECT COUNT() FROM Field_Audit_Log__c WHERE Object_API_Name__c = 'Account'];
        System.assertEquals(15, asyncLoggedCount, 'AsyncAuditInsertJob must persist all offloaded bulk audit rows');
    }
}
