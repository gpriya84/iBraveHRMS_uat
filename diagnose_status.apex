List<String> values = new List<String>();
for(Schema.PicklistEntry pe : TimesheetEntry__c.Status__c.getDescribe().getPicklistValues()) values.add(pe.getValue());
System.debug('STATUS_VALUES:' + String.join(values, ','));
