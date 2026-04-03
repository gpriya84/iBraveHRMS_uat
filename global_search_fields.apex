for(Schema.SObjectType st : Schema.getGlobalDescribe().values()) {
    String objName = st.getDescribe().getName();
    if (objName.endsWith('__c')) {
        Map<String, Schema.SObjectField> fields = st.getDescribe().fields.getMap();
        if (fields.containsKey('certificate_type__c') || fields.containsKey('certificate_name__c')) {
            System.debug('FOUND! Fields on object: ' + objName);
        }
    }
}
