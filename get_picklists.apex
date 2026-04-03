Schema.DescribeFieldResult dfr = Education_Detail__c.Certificate_Type__c.getDescribe();
System.debug('Field: Certificate_Type__c Label: ' + dfr.getLabel() + ' Type: ' + dfr.getType());
if (dfr.getType() == Schema.DisplayType.PICKLIST) {
    for(Schema.PicklistEntry ple : dfr.getPicklistValues()) {
        System.debug(' - ' + ple.getValue());
    }
}
