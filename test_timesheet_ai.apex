// TEST AI MAPPING FOR TIMESHEET + LOGGING
String transcript = 'I worked 4 hours on iBrave Project today coding a new feature';
Id userId = [SELECT Id FROM User WHERE Name = 'Raghul Sekar' LIMIT 1].Id;

String resultJson = VoiceAssistantController.processVoiceCommandJson(transcript, userId);

Service__c log = new Service__c();
log.Name = 'AI Timesheet Test';
log.Email_Body__c = 'TRANSCRIPT: ' + transcript + '\nRESULT: ' + resultJson;
insert log;

System.debug('LOG INSERTED: ' + log.Id);
