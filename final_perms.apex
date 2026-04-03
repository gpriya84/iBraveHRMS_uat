Id profileId = [SELECT Id FROM Profile WHERE Name = 'SFWhatsApp Profile' LIMIT 1].Id;
Id permSetId = [SELECT Id FROM PermissionSet WHERE ProfileId = :profileId LIMIT 1].Id;
Set<String> classNames = new Set<String>{'WhatsAppUtils', 'WhatsAppmessage'};
List<ApexClass> classes = [SELECT Id, Name FROM ApexClass WHERE Name IN :classNames];
List<SetupEntityAccess> toInsert = new List<SetupEntityAccess>();
// Map existing access for this permission set
Set<Id> existingIds = new Set<Id>();
for(SetupEntityAccess sea : [SELECT SetupEntityId FROM SetupEntityAccess WHERE ParentId = :permSetId]) {
    existingIds.add(sea.SetupEntityId);
}
for(ApexClass ac : classes) {
    if(!existingIds.contains(ac.Id)) {
        toInsert.add(new SetupEntityAccess(ParentId = permSetId, SetupEntityId = ac.Id));
    }
}
if(!toInsert.isEmpty()) {
    insert toInsert;
    System.debug('Added ' + toInsert.size() + ' more classes');
} else {
    System.debug('Utility classes already have access');
}
