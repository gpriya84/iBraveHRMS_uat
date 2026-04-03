// Test Sarvam AI API connectivity
String apiKey = Label.SarvamAI_API_Key;
System.debug('API Key exists: ' + String.isNotBlank(apiKey));
System.debug('Key starts with: ' + (String.isNotBlank(apiKey) ? apiKey.substring(0, Math.min(8, apiKey.length())) + '...' : 'EMPTY'));

if (String.isNotBlank(apiKey)) {
    Map<String, Object> reqBody = new Map<String, Object>{
        'model' => 'sarvam-m',
        'messages' => new List<Object>{
            new Map<String, String>{'role' => 'system', 'content' => 'Respond only with valid JSON: {"intent":"check_in","data":{"workLocation":"Work from Home"},"entries":[],"message":"ok"}'},
            new Map<String, String>{'role' => 'user', 'content' => 'I started my work from home today'}
        },
        'temperature' => 0.1,
        'max_tokens' => 100
    };
    Http http = new Http();
    HttpRequest req = new HttpRequest();
    req.setEndpoint('https://api.sarvam.ai/v1/chat/completions');
    req.setMethod('POST');
    req.setHeader('Content-Type', 'application/json');
    req.setHeader('Authorization', 'Bearer ' + apiKey);
    req.setBody(JSON.serialize(reqBody));
    req.setTimeout(10000);
    HttpResponse res = http.send(req);
    System.debug('Status: ' + res.getStatusCode());
    System.debug('Response: ' + res.getBody().substring(0, Math.min(500, res.getBody().length())));
}
