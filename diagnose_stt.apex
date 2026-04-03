String apiKey = Label.SarvamAI_API_Key;
String boundary = '--------------------------' + String.valueOf(DateTime.now().getTime());
HttpRequest req = new HttpRequest();
req.setEndpoint('https://api.sarvam.ai/v1/speech-to-text');
req.setMethod('POST');
req.setHeader('api-subscription-key', apiKey);
req.setHeader('Content-Type', 'multipart/form-data; boundary=' + boundary);

String bodyHeader = '--' + boundary + '\r\n' +
                   'Content-Disposition: form-data; name="model"\r\n\r\n' +
                   'saaras:v3\r\n' +
                   '--' + boundary + '\r\n' +
                   'Content-Disposition: form-data; name="file"; filename="test.wav"\r\n' +
                   'Content-Type: audio/wav\r\n\r\n';
String bodyFooter = '\r\n--' + boundary + '--\r\n';

String reqBody = bodyHeader + 'DUMMY_AUDIO_DATA' + bodyFooter;
req.setBody(reqBody);

try {
    HttpResponse res = new Http().send(req);
    System.debug('STATUS: ' + res.getStatusCode());
    System.debug('BODY: ' + res.getBody());
} catch(Exception e) {
    System.debug('EX: ' + e.getMessage());
}
