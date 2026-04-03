// MANUALLY TRIGGER THE ASYNC PROCESSOR TO SEE THE LOGS
String fromPhone = '919486254604';
String type = 'text';
String rawJson = '{"text":{"body":"Test record"}}';

System.debug('--- START ASYNC DIAGNOSTIC ---');
Id userId = WhatsAppIntegrationService.identifyUser(fromPhone);
System.debug('IDENTIFIED USER: ' + userId);

if (userId == null) {
    System.debug('❌ CRITICAL: User not found for phone ' + fromPhone);
} else {
    User u = [SELECT Name FROM User WHERE Id = :userId];
    System.debug('✅ SUCCESS: Found User ' + u.Name);
}

// Simulated processing
try {
    WhatsAppIntegrationService.sendWhatsAppText(fromPhone, '🧪 Diagnostic: System at work...');
    System.debug('✅ SUCCESS: Attempted to send text back');
} catch(Exception e) {
    System.debug('❌ FAIL: Error sending text: ' + e.getMessage());
}
System.debug('--- END ASYNC DIAGNOSTIC ---');
