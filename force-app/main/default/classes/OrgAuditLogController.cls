/**
 * @description Controller for the generic Org-Wide Audit Log Console LWC.
 * Dynamically discovers tracked metadata configs, org SObjects, fields,
 * and queries Field_Audit_Log__c across the entire org or for a single record.
 */
public with sharing class OrgAuditLogController {

    public class OptionItem implements Comparable {
        @AuraEnabled public String label;
        @AuraEnabled public String value;

        public OptionItem(String label, String value) {
            this.label = label;
            this.value = value;
        }

        public Integer compareTo(Object other) {
            OptionItem o = (OptionItem) other;
            String a = this.label != null ? this.label : '';
            String b = o != null && o.label != null ? o.label : '';
            return a.toLowerCase().compareTo(b.toLowerCase());
        }
    }

    public class OrgObjectSummary implements Comparable {
        @AuraEnabled public String apiName;
        @AuraEnabled public String label;
        @AuraEnabled public Boolean isCustom;
        @AuraEnabled public Boolean isConfigured;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public String trackingMode;
        @AuraEnabled public String trackedFields;
        @AuraEnabled public Boolean trackInsert;
        @AuraEnabled public Boolean trackUpdate;
        @AuraEnabled public Boolean trackDelete;
        @AuraEnabled public Boolean trackUndelete;
        @AuraEnabled public String triggerSnippet;

        public Integer compareTo(Object other) {
            OrgObjectSummary o = (OrgObjectSummary) other;
            Boolean thisAct = this.isActive == true;
            Boolean otherAct = o.isActive == true;
            if (thisAct != otherAct) return thisAct ? -1 : 1;
            String a = this.label != null ? this.label : '';
            String b = o.label != null ? o.label : '';
            return a.toLowerCase().compareTo(b.toLowerCase());
        }
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getFilterMetadata() {
        Map<String, Object> result = new Map<String, Object>();

        Map<String, Audit_Tracked_Object__mdt> cfgByApi = new Map<String, Audit_Tracked_Object__mdt>();
        for (Audit_Tracked_Object__mdt cfg : Audit_Tracked_Object__mdt.getAll().values()) {
            if (String.isNotBlank(cfg.Object_API_Name__c)) {
                cfgByApi.put(cfg.Object_API_Name__c.toLowerCase(), cfg);
            }
        }

        Map<String, String> objectLabelMap = new Map<String, String>();
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();

        List<OrgObjectSummary> orgObjects = new List<OrgObjectSummary>();
        for (String lowerKey : gd.keySet()) {
            if (lowerKey.endsWith('share') || lowerKey.endsWith('history') || lowerKey.endsWith('feed')
                || lowerKey.endsWith('changeevent') || lowerKey.endsWith('__tag') || lowerKey == 'field_audit_log__c') {
                continue;
            }
            Schema.DescribeSObjectResult d = gd.get(lowerKey).getDescribe();
            if (!d.isQueryable() || !d.isCreateable() || d.isCustomSetting()) {
                continue;
            }
            String apiName = d.getName();
            Audit_Tracked_Object__mdt cfg = cfgByApi.get(apiName.toLowerCase());
            Boolean isConfigured = (cfg != null);

            if (isConfigured || d.isCustom() || apiName == 'Contact' || apiName == 'Account'
                || apiName == 'User' || apiName == 'Opportunity' || apiName == 'Case' || apiName == 'Lead') {
                OrgObjectSummary s = new OrgObjectSummary();
                s.apiName = apiName;
                s.label = d.getLabel();
                s.isCustom = d.isCustom();
                s.isConfigured = isConfigured;
                s.isActive = isConfigured && cfg.Is_Active__c == true;
                if (isConfigured) {
                    s.trackingMode = cfg.Track_All_Fields__c == true
                        ? 'All Fields'
                        : (String.isNotBlank(cfg.Field_Set_Name__c) ? 'Field Set: ' + cfg.Field_Set_Name__c : 'Specific Fields CSV');
                    s.trackedFields = cfg.Tracked_Fields__c;
                    s.trackInsert = cfg.Track_Insert__c == true;
                    s.trackUpdate = cfg.Track_Update__c == true;
                    s.trackDelete = cfg.Track_Delete__c == true;
                    s.trackUndelete = cfg.Track_Undelete__c == true;
                } else {
                    s.trackingMode = 'Not Configured';
                }
                String cleanTrig = apiName.replaceAll('[^A-Za-z0-9]', '') + 'AuditTrigger';
                s.triggerSnippet = 'trigger ' + cleanTrig + ' on ' + apiName
                    + ' (after insert, after update, after delete, after undelete) {\n'
                    + '    GenericFieldAuditService.captureAuditLogs(Trigger.new, Trigger.oldMap, Trigger.operationType);\n}';
                orgObjects.add(s);
            }

            if (isConfigured && cfg.Is_Active__c == true) {
                objectLabelMap.put(apiName, d.getLabel() + ' (' + apiName + ')');
            }
        }
        orgObjects.sort();

        // Also include any objects that already have historical audit rows even if later deactivated
        for (AggregateResult ar : [
            SELECT Object_API_Name__c api, MAX(Object_Label__c) lbl
            FROM Field_Audit_Log__c
            GROUP BY Object_API_Name__c
            LIMIT 200
        ]) {
            String api = (String) ar.get('api');
            String lbl = (String) ar.get('lbl');
            if (String.isNotBlank(api) && !objectLabelMap.containsKey(api)) {
                objectLabelMap.put(api, (String.isNotBlank(lbl) ? lbl : api) + ' (' + api + ')');
            }
        }

        List<OptionItem> objectOptions = new List<OptionItem>();
        for (String api : objectLabelMap.keySet()) {
            objectOptions.add(new OptionItem(objectLabelMap.get(api), api));
        }
        objectOptions.sort();

        List<OptionItem> userOptions = new List<OptionItem>();
        for (AggregateResult ar : [
            SELECT Changed_By__c uid, MAX(Changed_By__r.Name) uname
            FROM Field_Audit_Log__c
            WHERE Changed_By__c != null
            GROUP BY Changed_By__c
            LIMIT 200
        ]) {
            String uid = String.valueOf(ar.get('uid'));
            String uname = (String) ar.get('uname');
            if (String.isNotBlank(uid) && String.isNotBlank(uname)) {
                userOptions.add(new OptionItem(uname, uid));
            }
        }
        userOptions.sort();

        result.put('objectOptions', objectOptions);
        result.put('userOptions', userOptions);
        result.put('orgObjects', orgObjects);
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getFieldsForObject(String objectApiName) {
        List<Map<String, String>> fieldsOut = new List<Map<String, String>>();
        if (String.isBlank(objectApiName)) return fieldsOut;

        Schema.SObjectType sType = Schema.getGlobalDescribe().get(objectApiName);
        if (sType == null) return fieldsOut;

        List<OptionItem> items = new List<OptionItem>();
        Map<String, String> typeByApi = new Map<String, String>();
        Map<String, Schema.SObjectField> fMap = sType.getDescribe().fields.getMap();
        for (Schema.SObjectField f : fMap.values()) {
            Schema.DescribeFieldResult fd = f.getDescribe();
            if (!fd.isCalculated() && fd.getType() != Schema.DisplayType.BASE64) {
                items.add(new OptionItem(fd.getLabel() + ' (' + fd.getName() + ')', fd.getName()));
                typeByApi.put(fd.getName(), String.valueOf(fd.getType()));
            }
        }
        items.sort();

        for (OptionItem it : items) {
            fieldsOut.add(new Map<String, String>{
                'label' => it.label,
                'value' => it.value,
                'type'  => typeByApi.get(it.value)
            });
        }
        return fieldsOut;
    }

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getAuditLogs(
        String objectApiName,
        String fieldApiName,
        String actionType,
        String changedById,
        String recordIdFilter,
        String searchTerm,
        Date fromDate,
        Date toDate,
        Integer pageSize,
        Integer pageNumber
    ) {
        Integer safeSize = (pageSize != null && pageSize > 0 && pageSize <= 200) ? pageSize : 25;
        Integer safePage = (pageNumber != null && pageNumber > 0) ? pageNumber : 1;
        Integer offsetVal = (safePage - 1) * safeSize;

        String whereClause = buildWhereClause(
            objectApiName, fieldApiName, actionType, changedById, recordIdFilter, searchTerm, fromDate, toDate
        );

        String likeTerm = String.isNotBlank(searchTerm) ? '%' + String.escapeSingleQuotes(searchTerm.trim()) + '%' : null;
        Datetime fromDt = fromDate != null ? Datetime.newInstance(fromDate, Time.newInstance(0, 0, 0, 0)) : null;
        Datetime toDt = toDate != null ? Datetime.newInstance(toDate, Time.newInstance(23, 59, 59, 999)) : null;

        Integer totalCount = Database.countQuery('SELECT COUNT() FROM Field_Audit_Log__c ' + whereClause);

        String dataQuery = 'SELECT Id, Name, Object_API_Name__c, Object_Label__c, Record_Id__c, Record_Name__c, '
            + 'Action_Type__c, Field_API_Name__c, Field_Label__c, Old_Value__c, New_Value__c, '
            + 'Changed_By__c, Changed_By__r.Name, Changed_Date__c, Transaction_Id__c '
            + 'FROM Field_Audit_Log__c ' + whereClause
            + ' ORDER BY Changed_Date__c DESC, CreatedDate DESC LIMIT :safeSize OFFSET :offsetVal';

        List<Field_Audit_Log__c> rows = Database.query(dataQuery);

        // Action breakdown KPIs for current filter
        Map<String, Integer> actionCounts = new Map<String, Integer>{
            'Insert' => 0, 'Update' => 0, 'Delete' => 0, 'Undelete' => 0
        };
        for (AggregateResult ar : Database.query(
            'SELECT Action_Type__c act, COUNT(Id) cnt FROM Field_Audit_Log__c ' + whereClause + ' GROUP BY Action_Type__c'
        )) {
            String act = (String) ar.get('act');
            Integer cnt = (Integer) ar.get('cnt');
            if (act != null && actionCounts.containsKey(act)) {
                actionCounts.put(act, cnt);
            }
        }

        Integer distinctObjects = 0;
        for (AggregateResult ar : Database.query(
            'SELECT Object_API_Name__c obj FROM Field_Audit_Log__c ' + whereClause + ' GROUP BY Object_API_Name__c'
        )) {
            distinctObjects++;
        }

        return new Map<String, Object>{
            'records'         => rows,
            'totalCount'      => totalCount,
            'pageSize'        => safeSize,
            'pageNumber'      => safePage,
            'actionCounts'    => actionCounts,
            'distinctObjects' => distinctObjects
        };
    }

    @AuraEnabled(cacheable=false)
    public static List<Field_Audit_Log__c> exportAuditLogsCsvData(
        String objectApiName,
        String fieldApiName,
        String actionType,
        String changedById,
        String recordIdFilter,
        String searchTerm,
        Date fromDate,
        Date toDate
    ) {
        String whereClause = buildWhereClause(
            objectApiName, fieldApiName, actionType, changedById, recordIdFilter, searchTerm, fromDate, toDate
        );
        String likeTerm = String.isNotBlank(searchTerm) ? '%' + String.escapeSingleQuotes(searchTerm.trim()) + '%' : null;
        Datetime fromDt = fromDate != null ? Datetime.newInstance(fromDate, Time.newInstance(0, 0, 0, 0)) : null;
        Datetime toDt = toDate != null ? Datetime.newInstance(toDate, Time.newInstance(23, 59, 59, 999)) : null;

        return Database.query(
            'SELECT Name, Changed_Date__c, Changed_By__r.Name, Object_Label__c, Object_API_Name__c, '
            + 'Record_Name__c, Record_Id__c, Action_Type__c, Field_Label__c, Field_API_Name__c, '
            + 'Old_Value__c, New_Value__c, Transaction_Id__c '
            + 'FROM Field_Audit_Log__c ' + whereClause
            + ' ORDER BY Changed_Date__c DESC, CreatedDate DESC LIMIT 2000'
        );
    }

    @AuraEnabled(cacheable=true)
    public static List<Field_Audit_Log__c> getTransactionSiblings(String transactionId) {
        if (String.isBlank(transactionId)) return new List<Field_Audit_Log__c>();
        return [
            SELECT Id, Name, Object_Label__c, Record_Name__c, Record_Id__c, Action_Type__c,
                   Field_Label__c, Field_API_Name__c, Old_Value__c, New_Value__c, Changed_Date__c, Changed_By__r.Name
            FROM Field_Audit_Log__c
            WHERE Transaction_Id__c = :transactionId
            ORDER BY Field_Label__c ASC
            LIMIT 200
        ];
    }

    private static String buildWhereClause(
        String objectApiName,
        String fieldApiName,
        String actionType,
        String changedById,
        String recordIdFilter,
        String searchTerm,
        Date fromDate,
        Date toDate
    ) {
        List<String> clauses = new List<String>();
        if (String.isNotBlank(objectApiName)) clauses.add('Object_API_Name__c = :objectApiName');
        if (String.isNotBlank(fieldApiName)) clauses.add('Field_API_Name__c = :fieldApiName');
        if (String.isNotBlank(actionType)) clauses.add('Action_Type__c = :actionType');
        if (String.isNotBlank(changedById)) clauses.add('Changed_By__c = :changedById');
        if (String.isNotBlank(recordIdFilter)) clauses.add('Record_Id__c = :recordIdFilter');
        if (fromDate != null) clauses.add('Changed_Date__c >= :fromDt');
        if (toDate != null) clauses.add('Changed_Date__c <= :toDt');
        if (String.isNotBlank(searchTerm)) {
            clauses.add('(Record_Name__c LIKE :likeTerm OR Record_Id__c LIKE :likeTerm '
                + 'OR Field_Label__c LIKE :likeTerm OR Field_API_Name__c LIKE :likeTerm '
                + 'OR Object_Label__c LIKE :likeTerm OR Changed_By__r.Name LIKE :likeTerm)');
        }
        return clauses.isEmpty() ? '' : 'WHERE ' + String.join(clauses, ' AND ');
    }
}
