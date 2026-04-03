public class LinkedInOAuthController {

    public Boolean isCode { get; set; }
    public String authCodeFromURL { get; set; }
    public List<LinkedIn_Information__c> linkedInInfoList { get; set; }
    public String BasicInfo { get; set; }
    public String urlToSharedPost { get; set; }
    public String sharedInformation { get; set; }
    
    public Final String consumerKey = LinkedIn_Settings__mdt.getInstance('Default').Client_ID__c;
    public Final String consumerSecret = LinkedIn_Settings__mdt.getInstance('Default').Client_Secret__c;
    public Final String redirect_URI = 'https://innovation-dream-9744--uatsandbox--c.sandbox.vf.force.com/apex/linkedInOauth';
    									
    public String linkedIn_Scope = 'openid%20profile%20email%20w_member_social';
    public Final String linkedIn_AuthUrl = 'https://www.linkedin.com/oauth/v2/authorization?';
    public Final String accessToken_Endpoint = 'https://www.linkedin.com/oauth/v2/accessToken?';
    
    
    public LinkedInOAuthController(){
        authCodeFromURL = ApexPages.currentPage().getParameters().get('code');
        if(authCodeFromURL == null || authCodeFromURL == '')
            isCode = true;
        else
            isCode = false;
            
        linkedInInfoList = [Select Id, Name, Access_Token__c, Expires_In_Seconds__c,
                           Token_Created_Time__c, Token_Expiry_Time__c
                            From LinkedIn_Information__c 
                            Where Name='LinkedlnInfo'];
    }
    
    public PageReference doGetAuthorizationCode(){
        String requestOAuthURL = linkedIn_AuthUrl + 'response_type=code&client_id=' + consumerKey + 
                                 '&redirect_uri=' + redirect_URI +
                                 '&state=12345567dggd' + '&scope=' + linkedIn_Scope;
        PageReference pageRef = new PageReference(requestOAuthURL);
        return pageRef;
    }
    
    public void doGetAccessToken(){
        
        Http http = new Http();
        HttpRequest httpReq = new HttpRequest();
        HttpResponse httpRes = new HttpResponse();
        
        String body = 'grant_type=authorization_code' +
                      '&code=' + EncodingUtil.urlEncode(authCodeFromURL, 'UTF-8') +
                      '&redirect_uri=' + EncodingUtil.urlEncode(redirect_URI, 'UTF-8') +
                      '&client_id=' + EncodingUtil.urlEncode(consumerKey, 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode(consumerSecret, 'UTF-8');
        String errorMessage = '';
        
        System.debug('#### authCodeFromURL: ' + authCodeFromURL);
        System.debug('#### requestTokenBody: ' + body);
        
        httpReq.setMethod('POST');
        httpReq.setEndpoint(accessToken_Endpoint);
        httpReq.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        httpReq.setBody(body);
        
        try{
            httpRes = http.send(httpReq);
            if(httpRes.getStatusCode() == 200){
             
                Map<String, Object> TokenInfo = (Map<String, Object>)JSON.deserializeUntyped(httpRes.getBody());
                System.debug('Access Token: ' + String.valueOf(TokenInfo.get('access_token')));
                
                LinkedIn_Information__c linkedInInfo = new LinkedIn_Information__c();
                linkedInInfo.Access_Token__c = String.valueOf(TokenInfo.get('access_token'));
                linkedInInfo.Expires_In_Seconds__c = Double.valueOf(TokenInfo.get('expires_in'));
                linkedInInfo.Token_Created_Time__c = DateTime.now();
                linkedInInfo.Token_Expiry_Time__c = DateTime.now().addSeconds(Integer.valueOf(TokenInfo.get('expires_in')));
                linkedInInfo.Name = 'LinkedlnInfo';
                
                if(linkedInInfoList != null && linkedInInfoList.size() > 0){
                    linkedInInfo.Id = linkedInInfoList[0].Id;
                }
                
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.CONFIRM, 
                                     'Successfully integrated with LinkedIn!'));
                upsert linkedInInfo;
                
                // Refresh list
                linkedInInfoList = [Select Id, Name, Access_Token__c, Expires_In_Seconds__c,
                                   Token_Created_Time__c, Token_Expiry_Time__c
                                    From LinkedIn_Information__c 
                                    Where Name='LinkedlnInfo'];
                
            } else {
                errorMessage = 'Unexpected Error while communicating with LinkedIn API. ' +
                               'Status ' + httpRes.getStatus() + ' and Status Code ' + httpRes.getStatuscode();
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        } catch(System.Exception e){
            System.debug('#### Exception Executed: ' + e.getStackTraceString() + '  ' + e.getMessage());
            if(String.valueOf(e.getMessage()).startsWith('Unauthorized endpoint')){
                errorMessage = 'Unauthorized endpoint: An Administrator must go to Setup → Security Controls → ' +
                               'Remote Site Settings and add ' + accessToken_Endpoint + ' endpoint';
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            } else {
                errorMessage = 'Unexpected Error while communicating with LinkedIn API. ' +
                               'Status ' + httpRes.getStatus() + ' and Status Code ' + httpRes.getStatuscode();
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        }
    }
    
    // REFRESH TOKEN - Silently re-authorize to get new token
    public PageReference doRefreshToken(){
        // LinkedIn's refresh mechanism: redirect to auth URL
        // If user is logged in to LinkedIn, they won't see auth screen
        String requestOAuthURL = linkedIn_AuthUrl + 'response_type=code&client_id=' + consumerKey + 
                                 '&redirect_uri=' + redirect_URI +
                                 '&state=refresh&scope=' + linkedIn_Scope;
        PageReference pageRef = new PageReference(requestOAuthURL);
        return pageRef;
    }
    
    // Check if token is expired or expiring soon
    public Boolean getIsTokenExpired(){
        if(linkedInInfoList != null && linkedInInfoList.size() > 0 && 
           linkedInInfoList[0].Token_Expiry_Time__c != null){
            return linkedInInfoList[0].Token_Expiry_Time__c < DateTime.now();
        }
        return false;
    }
    
    public Boolean getIsTokenExpiringSoon(){
        if(linkedInInfoList != null && linkedInInfoList.size() > 0 && 
           linkedInInfoList[0].Token_Expiry_Time__c != null){
            DateTime expiryWithBuffer = linkedInInfoList[0].Token_Expiry_Time__c.addDays(-7);
            return DateTime.now() >= expiryWithBuffer;
        }
        return false;
    }
    
    public String getTokenExpiryInfo(){
        if(linkedInInfoList != null && linkedInInfoList.size() > 0 && 
           linkedInInfoList[0].Token_Expiry_Time__c != null){
            DateTime expiry = linkedInInfoList[0].Token_Expiry_Time__c;
            DateTime now = DateTime.now();
            
            if(expiry < now){
                return 'Token Expired';
            } else {
                Long minutesRemaining = (expiry.getTime() - now.getTime()) / (1000 * 60);
                Long hoursRemaining = minutesRemaining / 60;
                Long daysRemaining = hoursRemaining / 24;
                
                if(daysRemaining > 0){
                    return 'Expires in ' + daysRemaining + ' days';
                } else if(hoursRemaining > 0){
                    return 'Expires in ' + hoursRemaining + ' hours';
                } else {
                    return 'Expires in ' + minutesRemaining + ' minutes';
                }
            }
        }
        return 'No token found';
    }
    
    public void doFetchBasicInfo(){
        
        String errorMessage = '';
        Http http = new Http();
        HttpRequest httpReq = new HttpRequest();
        HttpResponse httpRes = new HttpResponse();
        
        List<LinkedIn_Information__c> linkedInInfoListNew = [Select Id, Name, Access_Token__c, Expires_In_Seconds__c,
                                                              Token_Expiry_Time__c
                                                              From LinkedIn_Information__c 
                                                              Where Name='LinkedlnInfo'
                                                              LIMIT 1];
        
        if(linkedInInfoListNew.isEmpty()){
            ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                'No LinkedIn access token found. Please authorize first.'));
            return;
        }
        
        // Check if token is expired
        if(linkedInInfoListNew[0].Token_Expiry_Time__c != null && 
           linkedInInfoListNew[0].Token_Expiry_Time__c < DateTime.now()){
            ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                'Access token has expired. Please click "Refresh Token" to renew.'));
            return;
        }
        
        httpReq.setMethod('GET');
        httpReq.setEndpoint('https://api.linkedin.com/v2/userinfo');
        httpReq.setHeader('Authorization', 'Bearer ' + linkedInInfoListNew[0].Access_Token__c);
        
        try{
            httpRes = http.send(httpReq);
            System.debug('Status Code: ' + httpRes.getStatusCode());
            System.debug('Response Body: ' + httpRes.getBody());
            
            if(httpRes.getStatusCode() == 200){
                Map<String, Object> userInfo = (Map<String, Object>)JSON.deserializeUntyped(httpRes.getBody());
                
                String givenName = userInfo.containsKey('given_name') ? String.valueOf(userInfo.get('given_name')) : '';
                String familyName = userInfo.containsKey('family_name') ? String.valueOf(userInfo.get('family_name')) : '';
                String email = userInfo.containsKey('email') ? String.valueOf(userInfo.get('email')) : '';
                String name = userInfo.containsKey('name') ? String.valueOf(userInfo.get('name')) : '';
                
                if(String.isNotBlank(givenName) && String.isNotBlank(familyName)){
                    BasicInfo = givenName + ' ' + familyName;
                } else if(String.isNotBlank(name)){
                    BasicInfo = name;
                } else {
                    BasicInfo = 'User';
                }
                
                if(String.isNotBlank(email)){
                    BasicInfo += ' (' + email + ')';
                }
                
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.CONFIRM, 
                                     'Successfully retrieved basic info!'));
                
            } else if(httpRes.getStatusCode() == 401){
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                    'Access token is invalid or expired. Please click "Refresh Token".'));
            } else {
                errorMessage = 'Unexpected Error while communicating with LinkedIn API. ' +
                               'Status ' + httpRes.getStatus() + ' and Status Code ' + httpRes.getStatuscode();
                System.debug('Error Response: ' + httpRes.getBody());
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        } catch(System.Exception e){
            System.debug('#### Exception Executed: ' + e.getStackTraceString() + '  ' + e.getMessage());
            if(String.valueOf(e.getMessage()).startsWith('Unauthorized endpoint')){
                errorMessage = 'Unauthorized endpoint: An Administrator must go to Setup → Security → ' +
                               'Remote Site Settings and add https://api.linkedin.com/ endpoint';
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            } else {
                errorMessage = 'Unexpected Error: ' + e.getMessage();
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        }
    }
    
    public void doSharePostOnLinkedIn(){
        
        String errorMessage = '';
        Http http = new Http();
        HttpRequest httpReq = new HttpRequest();
        HttpResponse httpRes = new HttpResponse();
        
        List<LinkedIn_Information__c> linkedInInfoListNew = [Select Id, Name, Access_Token__c, Expires_In_Seconds__c,
                                                              Token_Expiry_Time__c
                                                              From LinkedIn_Information__c 
                                                              Where Name='LinkedlnInfo'
                                                              LIMIT 1];
        
        if(linkedInInfoListNew.isEmpty()){
            ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                'No LinkedIn access token found. Please authorize first.'));
            return;
        }
        
        // Check if token is expired
        if(linkedInInfoListNew[0].Token_Expiry_Time__c != null && 
           linkedInInfoListNew[0].Token_Expiry_Time__c < DateTime.now()){
            ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                'Access token has expired. Please click "Refresh Token" to renew.'));
            return;
        }
        
        String personId = getLinkedInPersonId(linkedInInfoListNew[0].Access_Token__c);
        
        if(String.isBlank(personId)){
            ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                'Could not retrieve LinkedIn Person ID'));
            return;
        }
        
        System.debug('Person ID: ' + personId);
        
        httpReq.setMethod('POST');
        httpReq.setEndpoint('https://api.linkedin.com/v2/ugcPosts');
        httpReq.setHeader('Authorization', 'Bearer ' + linkedInInfoListNew[0].Access_Token__c);
        httpReq.setHeader('Content-Type', 'application/json');
        httpReq.setHeader('X-Restli-Protocol-Version', '2.0.0');
        
        String requestBody = '{' +
            '"author": "urn:li:person:' + personId + '",' +
            '"lifecycleState": "PUBLISHED",' +
            '"specificContent": {' +
                '"com.linkedin.ugc.ShareContent": {' +
                    '"shareCommentary": {' +
                        '"text": "Check out developer.linkedin.com! Great resources for developers."' +
                    '},' +
                    '"shareMediaCategory": "ARTICLE",' +
                    '"media": [' +
                        '{' +
                            '"status": "READY",' +
                            '"description": {' +
                                '"text": "Leverage LinkedIn\'s APIs to maximize engagement"' +
                            '},' +
                            '"originalUrl": "https://developer.linkedin.com",' +
                            '"title": {' +
                                '"text": "LinkedIn Developers Resources"' +
                            '}' +
                        '}' +
                    ']' +
                '}' +
            '},' +
            '"visibility": {' +
                '"com.linkedin.ugc.MemberNetworkVisibility": "PUBLIC"' +
            '}' +
        '}';
        
        httpReq.setBody(requestBody);
        System.debug('Request Body: ' + requestBody);
        
        try{
            httpRes = http.send(httpReq);
            System.debug('Status Code: ' + httpRes.getStatusCode());
            System.debug('Response Body: ' + httpRes.getBody());
            
            if(httpRes.getStatusCode() == 200 || httpRes.getStatusCode() == 201){
                sharedInformation = requestBody;
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.CONFIRM, 
                                     'Post has been shared successfully on LinkedIn!'));
                
                Map<String, Object> responseMap = (Map<String, Object>)JSON.deserializeUntyped(httpRes.getBody());
                String postId = String.valueOf(responseMap.get('id'));
                
                if(String.isNotBlank(postId)){
                    urlToSharedPost = 'https://www.linkedin.com/feed/update/' + postId;
                }
                
            } else if(httpRes.getStatusCode() == 401){
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, 
                                    'Access token is invalid or expired. Please click "Refresh Token".'));
            } else {
                errorMessage = 'Unexpected Error while communicating with LinkedIn API. ' +
                               'Status ' + httpRes.getStatus() + ' and Status Code ' + httpRes.getStatuscode() +
                               ' Response: ' + httpRes.getBody();
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        } catch(System.Exception e){
            System.debug('#### Exception Executed: ' + e.getStackTraceString() + '  ' + e.getMessage());
            if(String.valueOf(e.getMessage()).startsWith('Unauthorized endpoint')){
                errorMessage = 'Unauthorized endpoint: An Administrator must go to Setup → Security → ' +
                               'Remote Site Settings and add https://api.linkedin.com/ endpoint';
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            } else {
                errorMessage = 'Unexpected Error: ' + e.getMessage() + ' - Response Body: ' + httpRes.getBody();
                ApexPages.addMessage(new ApexPages.message(ApexPages.severity.ERROR, errorMessage));
            }
        }
    }

    private String getLinkedInPersonId(String accessToken){
        Http http = new Http();
        HttpRequest httpReq = new HttpRequest();
        HttpResponse httpRes = new HttpResponse();
        
        httpReq.setMethod('GET');
        httpReq.setEndpoint('https://api.linkedin.com/v2/userinfo');
        httpReq.setHeader('Authorization', 'Bearer ' + accessToken);
        
        try{
            httpRes = http.send(httpReq);
            System.debug('Person ID Status Code: ' + httpRes.getStatusCode());
            System.debug('Person ID Response: ' + httpRes.getBody());
            
            if(httpRes.getStatusCode() == 200){
                Map<String, Object> userInfo = (Map<String, Object>)JSON.deserializeUntyped(httpRes.getBody());
                
                if(userInfo.containsKey('sub')){
                    return String.valueOf(userInfo.get('sub'));
                }
            }
        } catch(Exception e){
            System.debug('Error getting person ID: ' + e.getMessage());
        }
        return null;
    }
}