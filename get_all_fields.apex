Schema.SObjectType targetType = TimesheetEntry__c.SObjectType;
Map<String, Schema.SObjectField> fieldMap = targetType.getDescribe().fields.getMap();
String output = '';
for(String fieldName : fieldMap.keySet()) {
    Schema.DescribeFieldResult dfr = fieldMap.get(fieldName).getDescribe();
    output += 'API: ' + fieldName + ' | Label: ' + dfr.getLabel() + ' | Type: ' + dfr.getType() + '\n';
    if (dfr.getType() == Schema.DisplayType.PICKLIST) {
        output += '  Values: ';
        for(Schema.PicklistEntry ple : dfr.getPicklistValues()) {
            output += ple.getValue() + ', ';
        }
        output += '\n';
    }
}
System.debug('FIELDS_START\n' + output + 'FIELDS_END');
