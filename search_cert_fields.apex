Schema.DescribeSObjectResult dr = Education_Detail__c.SObjectType.getDescribe();
for(Schema.SObjectField f : dr.fields.getMap().values()) {
    Schema.DescribeFieldResult dfr = f.getDescribe();
    if (dfr.getName().containsIgnoreCase('Cert') || dfr.getLabel().containsIgnoreCase('Cert')) {
        System.debug('Match! API: ' + dfr.getName() + ' | Label: ' + dfr.getLabel() + ' | Type: ' + dfr.getType());
        if (dfr.getType() == Schema.DisplayType.PICKLIST) {
            System.debug(' Values:');
            for(Schema.PicklistEntry ple : dfr.getPicklistValues()) {
                System.debug('  - ' + ple.getValue());
            }
        }
    }
}
