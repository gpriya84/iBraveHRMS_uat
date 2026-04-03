String userId = UserInfo.getUserId();
String jsonOutput = VoiceAssistantController.processVoiceCommandJson('Leave balance', userId);
System.debug('JSON_OUTPUT_START');
System.debug(jsonOutput);
System.debug('JSON_OUTPUT_END');
