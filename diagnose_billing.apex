List<String> values = new List<String>();
for(Schema.PicklistEntry pe : TimesheetEntry__c.Billing_Status__c.getDescribe().getPicklistValues()) values.add(pe.getValue());
System.debug('BILLING_VALUES:' + String.join(values, ','));
