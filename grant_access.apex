Id profileId = [SELECT Id FROM Profile WHERE Name = 'SFWhatsApp Profile' LIMIT 1].Id;
Id permSetId = [SELECT Id FROM PermissionSet WHERE ProfileId = :profileId LIMIT 1].Id;

Set<String> classNames = new Set<String>{'WhatsAppWebhook', 'WhatsAppIntegrationService', 'HRMS_ActionService', 'VoiceAssistantController', 'WhatsAppMessage'};
List<ApexClass> classes = [SELECT Id, Name FROM ApexClass WHERE Name IN :classNames];

List<SetupEntityAccess> existing = [SELECT SetupEntityId FROM SetupEntityAccess WHERE ParentId = :permSetId AND SetupEntityId IN :classes];
Set<Id> existingIds = new Set<Id>();
for(SetupEntityAccess sea : existing) existingIds.add(sea.SetupEntityId);

List<SetupEntityAccess> toInsert = new List<SetupEntityAccess>();
for(ApexClass ac : classes) {
    if(!existingIds.contains(ac.Id)) {
        toInsert.add(new SetupEntityAccess(
            ParentId = permSetId,
            SetupEntityId = ac.Id
        ));
    }
}

if(!toInsert.isEmpty()) {
    insert toInsert;
    System.debug('Granted access to ' + toInsert.size() + ' classes');
} else {
    System.debug('All classes already have access');
}
