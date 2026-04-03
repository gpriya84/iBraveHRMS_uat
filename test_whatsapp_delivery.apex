// DEEP TEST OF WHATSAPP MESSAGE SENDING + PERSISTENT LOGGING
String phone = '919486254604';
String message = '🧪 Token Verification Test (Logged): ' + Datetime.now();

HttpRequest req = new HttpRequest();
req.setEndpoint('https://graph.facebook.com/v20.0/' + System.Label.WHATSAPP_PHONE_ID + '/messages');
req.setMethod('POST');
req.setHeader('Content-Type', 'application/json');
req.setHeader('Authorization', 'Bearer ' + System.Label.WhatsAppToken);

Map<String, Object> body = new Map<String, Object>();
body.put('messaging_product', 'whatsapp');
body.put('to', phone);
body.put('type', 'text');
body.put('text', new Map<String, String>{'body' => message});
req.setBody(JSON.serialize(body));

Http http = new Http();
HttpResponse res = http.send(req);

// SAVE TO SERVICE__C FOR RELIABLE VIEWING
Service__c log = new Service__c();
log.Name = 'Token Test Response';
log.Email_Body__c = 'STATUS: ' + res.getStatus() + '\nCODE: ' + res.getStatusCode() + '\nBODY: ' + res.getBody();
log.Whatsapp__c = true;
insert log;

System.debug('LOG INSERTED: ' + log.Id);
