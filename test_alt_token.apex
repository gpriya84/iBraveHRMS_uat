// TEST ALTERNATIVE WHATSAPP TOKEN
String phone = '919486254604';
String message = '🧪 Alt Token Test: ' + Datetime.now();

HttpRequest req = new HttpRequest();
req.setEndpoint('https://graph.facebook.com/v20.0/' + System.Label.WHATSAPP_PHONE_ID + '/messages');
req.setMethod('POST');
req.setHeader('Content-Type', 'application/json');
req.setHeader('Authorization', 'Bearer ' + System.Label.WHATSAPPACCESSTOKEN);

Map<String, Object> body = new Map<String, Object>();
body.put('messaging_product', 'whatsapp');
body.put('to', phone);
body.put('type', 'text');
body.put('text', new Map<String, String>{'body' => message});
req.setBody(JSON.serialize(body));

Http http = new Http();
HttpResponse res = http.send(req);

System.debug('STATUS: ' + res.getStatus());
System.debug('CODE: ' + res.getStatusCode());
System.debug('RESPONSE: ' + res.getBody());
