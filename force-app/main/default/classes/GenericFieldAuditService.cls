/**
 * @description Generic, dynamic, org-portable field audit logging engine.
 * Reads configuration from Audit_Tracked_Object__mdt and resolves object/field
 * metadata dynamically via Schema.getGlobalDescribe() so it works in any org
 * without hardcoded object or field references.
 *
 * Includes per-transaction recursion deduplication, Schema describe caching,
 * CPU/Heap/DML governor limit guards, and Queueable bulk spillover so bulk
 * triggers and data migrations never fail due to audit logging.
 */
public without sharing class GenericFieldAuditService {

    public static Boolean bypassAudit = false;

    @TestVisible
    private static Map<String, Audit_Tracked_Object__mdt> testConfigOverrides;

    @TestVisible
    private static Integer testMaxSyncDmlRowsOverride;

    private static String transactionUuid;

    @TestVisible
    private static Set<String> processedOperationKeys = new Set<String>();

    @TestVisible
    private static Map<String, CachedObjectMeta> objectMetaCache = new Map<String, CachedObjectMeta>();

    private static final Integer SAFE_DML_STMT_RESERVE = 5;
    private static final Integer SAFE_DML_ROW_RESERVE = 50;
    private static final Integer MAX_ASYNC_CHUNK_SIZE = 9000;
    private static final Integer MAX_TRACKED_KEYS = 20000;

    private class CachedObjectMeta {
        public String objLabel;
        public String nameFieldApi;
        public List<Schema.DescribeFieldResult> trackedFields;
    }

    private static final Set<String> GLOBAL_SKIP_FIELDS = new Set<String>{
        'id', 'createddate', 'createdbyid', 'lastmodifieddate',
        'lastmodifiedbyid', 'systemmodstamp', 'isdeleted',
        'lastvieweddate', 'lastreferenceddate', 'lastactivitydate',
        'userrecordaccessid', 'currencyisocode'
    };

    private static String getTransactionUuid() {
        if (String.isBlank(transactionUuid)) {
            transactionUuid = EncodingUtil.convertToHex(Crypto.generateAesKey(128)).left(16);
        }
        return transactionUuid;
    }

    @TestVisible
    private static void resetTransactionState() {
        processedOperationKeys.clear();
        objectMetaCache.clear();
        transactionUuid = null;
        testMaxSyncDmlRowsOverride = null;
    }

    private static Boolean isGovernorHeadroomLow() {
        Integer cpuLimit = Limits.getLimitCpuTime();
        if (cpuLimit > 0 && Limits.getCpuTime() >= (cpuLimit * 80) / 100) {
            return true;
        }
        Integer heapLimit = Limits.getLimitHeapSize();
        if (heapLimit > 0 && Limits.getHeapSize() >= (heapLimit * 80) / 100) {
            return true;
        }
        return false;
    }

    /**
     * @description Entry point called from any object trigger (after insert, after update, after delete, after undelete).
     */
    public static void captureAuditLogs(
        List<SObject> newList,
        Map<Id, SObject> oldMap,
        System.TriggerOperation operationType
    ) {
        if (bypassAudit || operationType == null || isGovernorHeadroomLow()) {
            return;
        }

        List<SObject> sourceRecords = (operationType == System.TriggerOperation.AFTER_DELETE)
            ? (oldMap != null ? oldMap.values() : null)
            : newList;

        if (sourceRecords == null || sourceRecords.isEmpty()) {
            return;
        }

        Schema.SObjectType sObjType = sourceRecords[0].getSObjectType();
        Schema.DescribeSObjectResult objDesc = sObjType.getDescribe();
        String objApiName = objDesc.getName();

        // Never audit the audit log object itself
        if (objApiName == 'Field_Audit_Log__c') {
            return;
        }

        Audit_Tracked_Object__mdt cfg = getActiveConfig(objApiName);
        if (cfg == null || !isOperationTracked(cfg, operationType)) {
            return;
        }

        try {
            CachedObjectMeta meta = getCachedObjectMeta(objDesc, objApiName, cfg);
            List<Schema.DescribeFieldResult> trackedFields = meta.trackedFields;
            if (trackedFields.isEmpty()) {
                return;
            }

            String nameFieldApi = meta.nameFieldApi;
            String objLabel = meta.objLabel;
            String txId = getTransactionUuid();
            Datetime nowDt = Datetime.now();
            Id actorId = UserInfo.getUserId();
            String opKeyPrefix = String.valueOf(operationType) + ':';

            List<Field_Audit_Log__c> logsToInsert = new List<Field_Audit_Log__c>();
            Integer loopCheckCounter = 0;

            if (operationType == System.TriggerOperation.AFTER_UPDATE && oldMap != null) {
                for (SObject newRec : newList) {
                    if (Math.mod(loopCheckCounter++, 25) == 0 && (isGovernorHeadroomLow() || logsToInsert.size() >= MAX_ASYNC_CHUNK_SIZE)) {
                        break;
                    }
                    SObject oldRec = oldMap.get(newRec.Id);
                    if (oldRec == null) continue;

                    String recIdStr = String.valueOf(newRec.Id);
                    String recName = extractRecordName(newRec, nameFieldApi);
                    for (Schema.DescribeFieldResult fDesc : trackedFields) {
                        String fApi = fDesc.getName();
                        String opKey = opKeyPrefix + recIdStr + ':' + fApi;
                        if (processedOperationKeys.contains(opKey)) {
                            continue;
                        }
                        Object oldVal = oldRec.get(fApi);
                        Object newVal = newRec.get(fApi);
                        if (!areValuesEqual(oldVal, newVal, fDesc.getType())) {
                            if (processedOperationKeys.size() < MAX_TRACKED_KEYS) {
                                processedOperationKeys.add(opKey);
                            }
                            logsToInsert.add(buildLogRow(
                                objApiName, objLabel, newRec.Id, recName,
                                'Update', fApi, fDesc.getLabel(),
                                formatValue(oldVal, fDesc.getType()),
                                formatValue(newVal, fDesc.getType()),
                                actorId, nowDt, txId
                            ));
                        }
                    }
                }
            } else if (operationType == System.TriggerOperation.AFTER_INSERT) {
                for (SObject newRec : newList) {
                    if (Math.mod(loopCheckCounter++, 25) == 0 && isGovernorHeadroomLow()) {
                        break;
                    }
                    String opKey = opKeyPrefix + String.valueOf(newRec.Id);
                    if (processedOperationKeys.contains(opKey)) {
                        continue;
                    }
                    if (processedOperationKeys.size() < MAX_TRACKED_KEYS) {
                        processedOperationKeys.add(opKey);
                    }
                    String recName = extractRecordName(newRec, nameFieldApi);
                    String snapshot = buildRecordSnapshot(newRec, trackedFields);
                    logsToInsert.add(buildLogRow(
                        objApiName, objLabel, newRec.Id, recName,
                        'Insert', '__RECORD__', 'Record Created',
                        null, snapshot, actorId, nowDt, txId
                    ));
                }
            } else if (operationType == System.TriggerOperation.AFTER_DELETE && oldMap != null) {
                for (SObject oldRec : oldMap.values()) {
                    if (Math.mod(loopCheckCounter++, 25) == 0 && isGovernorHeadroomLow()) {
                        break;
                    }
                    String opKey = opKeyPrefix + String.valueOf(oldRec.Id);
                    if (processedOperationKeys.contains(opKey)) {
                        continue;
                    }
                    if (processedOperationKeys.size() < MAX_TRACKED_KEYS) {
                        processedOperationKeys.add(opKey);
                    }
                    String recName = extractRecordName(oldRec, nameFieldApi);
                    String snapshot = buildRecordSnapshot(oldRec, trackedFields);
                    logsToInsert.add(buildLogRow(
                        objApiName, objLabel, oldRec.Id, recName,
                        'Delete', '__RECORD__', 'Record Deleted',
                        snapshot, null, actorId, nowDt, txId
                    ));
                }
            } else if (operationType == System.TriggerOperation.AFTER_UNDELETE) {
                for (SObject newRec : newList) {
                    if (Math.mod(loopCheckCounter++, 25) == 0 && isGovernorHeadroomLow()) {
                        break;
                    }
                    String opKey = opKeyPrefix + String.valueOf(newRec.Id);
                    if (processedOperationKeys.contains(opKey)) {
                        continue;
                    }
                    if (processedOperationKeys.size() < MAX_TRACKED_KEYS) {
                        processedOperationKeys.add(opKey);
                    }
                    String recName = extractRecordName(newRec, nameFieldApi);
                    String snapshot = buildRecordSnapshot(newRec, trackedFields);
                    logsToInsert.add(buildLogRow(
                        objApiName, objLabel, newRec.Id, recName,
                        'Undelete', '__RECORD__', 'Record Restored',
                        null, snapshot, actorId, nowDt, txId
                    ));
                }
            }

            if (!logsToInsert.isEmpty()) {
                persistAuditLogs(logsToInsert, objApiName);
            }
        } catch (Exception ex) {
            System.debug('GenericFieldAuditService warning (' + objApiName + '): ' + ex.getMessage());
        }
    }

    private static void persistAuditLogs(List<Field_Audit_Log__c> logsToInsert, String objApiName) {
        Integer dmlStmtsLeft = Limits.getLimitDmlStatements() - Limits.getDmlStatements();
        Integer rawDmlRowsLeft = Limits.getLimitDmlRows() - Limits.getDmlRows();
        Integer dmlRowsLeft = (testMaxSyncDmlRowsOverride != null)
            ? Math.min(rawDmlRowsLeft, testMaxSyncDmlRowsOverride)
            : rawDmlRowsLeft;
        Integer usableRowBudget = Math.max(0, dmlRowsLeft - SAFE_DML_ROW_RESERVE);

        // Normal path: enough synchronous DML statement and row headroom
        if (dmlStmtsLeft > SAFE_DML_STMT_RESERVE && logsToInsert.size() <= usableRowBudget) {
            Database.insert(logsToInsert, false);
            return;
        }

        // Bulk / Data Migration spillover: offload via Queueable so the triggering transaction never hits 10k DML rows
        if (Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
            System.enqueueJob(new AsyncAuditInsertJob(logsToInsert));
            return;
        }

        // Final fallback if Queueable budget is also exhausted: insert only what safely fits
        if (dmlStmtsLeft > 1 && usableRowBudget > 0) {
            List<Field_Audit_Log__c> safeSlice = new List<Field_Audit_Log__c>();
            Integer limitCount = Math.min(usableRowBudget, logsToInsert.size());
            for (Integer i = 0; i < limitCount; i++) {
                safeSlice.add(logsToInsert[i]);
            }
            Database.insert(safeSlice, false);
        } else {
            System.debug('GenericFieldAuditService skipped insert for ' + objApiName + ' due to low governor headroom.');
        }
    }

    public class AsyncAuditInsertJob implements Queueable {
        private List<Field_Audit_Log__c> pendingLogs;

        public AsyncAuditInsertJob(List<Field_Audit_Log__c> logs) {
            this.pendingLogs = logs != null ? logs : new List<Field_Audit_Log__c>();
        }

        public void execute(QueueableContext ctx) {
            if (pendingLogs.isEmpty()) {
                return;
            }
            Integer dmlRowsAvailable = Math.max(0, Limits.getLimitDmlRows() - Limits.getDmlRows() - SAFE_DML_ROW_RESERVE);
            Integer batchLimit = Math.min(MAX_ASYNC_CHUNK_SIZE, dmlRowsAvailable);
            if (batchLimit <= 0) {
                return;
            }

            List<Field_Audit_Log__c> currentBatch = new List<Field_Audit_Log__c>();
            List<Field_Audit_Log__c> overflow = new List<Field_Audit_Log__c>();
            for (Integer i = 0; i < pendingLogs.size(); i++) {
                if (i < batchLimit) {
                    currentBatch.add(pendingLogs[i]);
                } else {
                    overflow.add(pendingLogs[i]);
                }
            }

            if (!currentBatch.isEmpty()) {
                Database.insert(currentBatch, false);
            }
            if (!overflow.isEmpty() && !Test.isRunningTest() && Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
                System.enqueueJob(new AsyncAuditInsertJob(overflow));
            }
        }
    }

    private static CachedObjectMeta getCachedObjectMeta(
        Schema.DescribeSObjectResult objDesc,
        String objApiName,
        Audit_Tracked_Object__mdt cfg
    ) {
        String cacheKey = objApiName + '|' + cfg.Track_All_Fields__c + '|' + cfg.Tracked_Fields__c
            + '|' + cfg.Field_Set_Name__c + '|' + cfg.Excluded_Fields__c;
        if (objectMetaCache.containsKey(cacheKey)) {
            return objectMetaCache.get(cacheKey);
        }

        Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();
        CachedObjectMeta meta = new CachedObjectMeta();
        meta.objLabel = objDesc.getLabel();
        meta.nameFieldApi = resolveNameFieldApi(fieldMap);
        meta.trackedFields = resolveTrackedFields(objDesc, fieldMap, cfg);
        objectMetaCache.put(cacheKey, meta);
        return meta;
    }

    @TestVisible
    private static Audit_Tracked_Object__mdt getActiveConfig(String objApiName) {
        if (testConfigOverrides != null && testConfigOverrides.containsKey(objApiName)) {
            Audit_Tracked_Object__mdt ov = testConfigOverrides.get(objApiName);
            return (ov != null && ov.Is_Active__c) ? ov : null;
        }
        for (Audit_Tracked_Object__mdt item : Audit_Tracked_Object__mdt.getAll().values()) {
            if (item.Is_Active__c == true
                && String.isNotBlank(item.Object_API_Name__c)
                && item.Object_API_Name__c.equalsIgnoreCase(objApiName)) {
                return item;
            }
        }
        return null;
    }

    private static Boolean isOperationTracked(Audit_Tracked_Object__mdt cfg, System.TriggerOperation op) {
        if (op == System.TriggerOperation.AFTER_INSERT) return cfg.Track_Insert__c == true;
        if (op == System.TriggerOperation.AFTER_UPDATE) return cfg.Track_Update__c == true;
        if (op == System.TriggerOperation.AFTER_DELETE) return cfg.Track_Delete__c == true;
        if (op == System.TriggerOperation.AFTER_UNDELETE) return cfg.Track_Undelete__c == true;
        return false;
    }

    private static List<Schema.DescribeFieldResult> resolveTrackedFields(
        Schema.DescribeSObjectResult objDesc,
        Map<String, Schema.SObjectField> fieldMap,
        Audit_Tracked_Object__mdt cfg
    ) {
        Set<String> excludeSet = new Set<String>(GLOBAL_SKIP_FIELDS);
        if (String.isNotBlank(cfg.Excluded_Fields__c)) {
            for (String exField : cfg.Excluded_Fields__c.split('[,\\n\\r;]+')) {
                if (String.isNotBlank(exField)) {
                    excludeSet.add(exField.trim().toLowerCase());
                }
            }
        }

        Set<String> targetFieldNames = new Set<String>();
        if (cfg.Track_All_Fields__c == true) {
            targetFieldNames.addAll(fieldMap.keySet());
        } else {
            if (String.isNotBlank(cfg.Field_Set_Name__c)) {
                Schema.FieldSet fs = objDesc.fieldSets.getMap().get(cfg.Field_Set_Name__c.trim());
                if (fs != null) {
                    for (Schema.FieldSetMember fsm : fs.getFields()) {
                        String fp = fsm.getFieldPath();
                        if (String.isNotBlank(fp) && !fp.contains('.')) {
                            targetFieldNames.add(fp.toLowerCase());
                        }
                    }
                }
            }
            if (String.isNotBlank(cfg.Tracked_Fields__c)) {
                for (String tf : cfg.Tracked_Fields__c.split('[,\\n\\r;]+')) {
                    if (String.isNotBlank(tf)) {
                        targetFieldNames.add(tf.trim().toLowerCase());
                    }
                }
            }
        }

        List<Schema.DescribeFieldResult> resolved = new List<Schema.DescribeFieldResult>();
        for (String lowerKey : targetFieldNames) {
            if (excludeSet.contains(lowerKey) || !fieldMap.containsKey(lowerKey)) {
                continue;
            }
            Schema.DescribeFieldResult fDesc = fieldMap.get(lowerKey).getDescribe();
            if (fDesc.isCalculated() || fDesc.getType() == Schema.DisplayType.BASE64) {
                continue;
            }
            resolved.add(fDesc);
        }
        return resolved;
    }

    private static String resolveNameFieldApi(Map<String, Schema.SObjectField> fieldMap) {
        for (Schema.SObjectField f : fieldMap.values()) {
            Schema.DescribeFieldResult fd = f.getDescribe();
            if (fd.isNameField()) {
                return fd.getName();
            }
        }
        if (fieldMap.containsKey('name')) return 'Name';
        if (fieldMap.containsKey('subject')) return 'Subject';
        return null;
    }

    private static String extractRecordName(SObject rec, String nameFieldApi) {
        String nameVal = null;
        if (String.isNotBlank(nameFieldApi)) {
            try {
                Object raw = rec.get(nameFieldApi);
                if (raw != null) nameVal = String.valueOf(raw);
            } catch (Exception ignore) {}
        }
        if (String.isBlank(nameVal) && rec.Id != null) {
            nameVal = String.valueOf(rec.Id);
        }
        return nameVal != null ? nameVal.left(255) : null;
    }

    private static String buildRecordSnapshot(SObject rec, List<Schema.DescribeFieldResult> fields) {
        List<String> parts = new List<String>();
        for (Schema.DescribeFieldResult fd : fields) {
            Object val = rec.get(fd.getName());
            if (val != null) {
                String strVal = formatValue(val, fd.getType());
                if (String.isNotBlank(strVal)) {
                    parts.add(fd.getLabel() + ': ' + strVal);
                }
            }
            if (parts.size() >= 25) {
                break;
            }
        }
        String joined = String.join(parts, ' | ');
        return joined.length() > 31900 ? joined.left(31900) : joined;
    }

    private static Field_Audit_Log__c buildLogRow(
        String objApi, String objLabel, Id recId, String recName,
        String actionType, String fieldApi, String fieldLabel,
        String oldVal, String newVal, Id actorId, Datetime whenDt, String txId
    ) {
        return new Field_Audit_Log__c(
            Object_API_Name__c = objApi.left(100),
            Object_Label__c = objLabel != null ? objLabel.left(100) : objApi.left(100),
            Record_Id__c = String.valueOf(recId),
            Record_Name__c = recName != null ? recName.left(255) : String.valueOf(recId),
            Action_Type__c = actionType,
            Field_API_Name__c = fieldApi.left(100),
            Field_Label__c = fieldLabel != null ? fieldLabel.left(120) : fieldApi.left(120),
            Old_Value__c = oldVal != null ? oldVal.left(32000) : null,
            New_Value__c = newVal != null ? newVal.left(32000) : null,
            Changed_By__c = actorId,
            Changed_Date__c = whenDt,
            Transaction_Id__c = txId
        );
    }

    @TestVisible
    private static Boolean areValuesEqual(Object oldVal, Object newVal, Schema.DisplayType dtype) {
        if (oldVal == null && newVal == null) return true;
        if (oldVal == null || newVal == null) {
            String sOld = oldVal == null ? '' : String.valueOf(oldVal).trim();
            String sNew = newVal == null ? '' : String.valueOf(newVal).trim();
            return sOld == sNew;
        }
        if (dtype == Schema.DisplayType.CURRENCY || dtype == Schema.DisplayType.DOUBLE || dtype == Schema.DisplayType.PERCENT) {
            return Decimal.valueOf(String.valueOf(oldVal)) == Decimal.valueOf(String.valueOf(newVal));
        }
        if (dtype == Schema.DisplayType.INTEGER) {
            return Integer.valueOf(String.valueOf(oldVal)) == Integer.valueOf(String.valueOf(newVal));
        }
        if (dtype == Schema.DisplayType.BOOLEAN) {
            return Boolean.valueOf(oldVal) == Boolean.valueOf(newVal);
        }
        return String.valueOf(oldVal) == String.valueOf(newVal);
    }

    @TestVisible
    private static String formatValue(Object val, Schema.DisplayType dtype) {
        if (val == null) return null;
        if (dtype == Schema.DisplayType.CURRENCY || dtype == Schema.DisplayType.DOUBLE || dtype == Schema.DisplayType.PERCENT) {
            Decimal d = Decimal.valueOf(String.valueOf(val));
            return d.stripTrailingZeros().toPlainString();
        }
        if (dtype == Schema.DisplayType.DATE && val instanceof Date) {
            return ((Date) val).format();
        }
        if (dtype == Schema.DisplayType.DATETIME && val instanceof Datetime) {
            return ((Datetime) val).format('dd-MMM-yyyy hh:mm a');
        }
        return String.valueOf(val);
    }
}
