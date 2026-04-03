String apiKey = Label.SarvamAI_API_Key;
String boundary = '--------------------------' + String.valueOf(DateTime.now().getTime());

List<String> endpoints = new List<String>{
    'https://api.sarvam.ai/v1/speech-to-text',
    'https://api.sarvam.ai/speech-to-text',
    'https://api.sarvam.ai/v1/speech/transcribe'
};

for(String url : endpoints) {
    HttpRequest req = new HttpRequest();
    req.setEndpoint(url);
    req.setMethod('POST');
    req.setHeader('api-subscription-key', apiKey);
    req.setHeader('Content-Type', 'multipart/form-data; boundary=' + boundary);
    
    String body = '--' + boundary + '\r\n' +
                  'Content-Disposition: form-data; name="model"\r\n\r\n' +
                  'saaras:v3\r\n' +
                  '--' + boundary + '\r\n' +
                  'Content-Disposition: form-data; name="file"; filename="test.wav"\r\n' +
                  'Content-Type: audio/wav\r\n\r\n' +
                  'DUMMY_DATA' +
                  '\r\n--' + boundary + '--\r\n';
    req.setBody(body);
    
    try {
        HttpResponse res = new Http().send(req);
        System.debug('URL: ' + url + ' | STATUS: ' + res.getStatusCode() + ' | BODY: ' + res.getBody());
    } catch(Exception e) {
        System.debug('URL: ' + url + ' | ERR: ' + e.getMessage());
    }
}
