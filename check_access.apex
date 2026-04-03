Id profileId = [SELECT Id FROM Profile WHERE Name = 'SFWhatsApp Profile' LIMIT 1].Id;
Id permSetId = [SELECT Id FROM PermissionSet WHERE ProfileId = :profileId LIMIT 1].Id;
Id classId = [SELECT Id FROM ApexClass WHERE Name = 'WhatsAppWebhook' LIMIT 1].Id;
Id serviceClassId = [SELECT Id FROM ApexClass WHERE Name = 'WhatsAppIntegrationService' LIMIT 1].Id;

List<SetupEntityAccess> access = [SELECT Id, SetupEntityId FROM SetupEntityAccess WHERE ParentId = :permSetId AND SetupEntityId IN (:classId, :serviceClassId)];
System.debug('Found ' + access.size() + ' access records');
for(SetupEntityAccess sea : access) {
    System.debug('Access for: ' + sea.SetupEntityId);
}
