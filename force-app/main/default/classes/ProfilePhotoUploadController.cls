public with sharing class ProfilePhotoUploadController {
    
    // Method to get the User Record linked to the Contact
    @AuraEnabled(cacheable=true)
    public static User getUserRecordId(Id contactId) {
        if (contactId == null) return null;
        List<User> users = [SELECT Id, Name, SmallPhotoUrl, FullPhotoUrl FROM User WHERE ContactId = :contactId LIMIT 1];
        if (!users.isEmpty()) {
            return users[0];
        }
        return null;
    }

    // Method to get the latest profile picture (ContentVersion) for a record (Contact)
    @AuraEnabled(cacheable=true)
    public static String getProfilePicture(Id parentId) {
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId, ContentDocument.LatestPublishedVersionId 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId = :parentId 
            AND ContentDocument.FileType IN ('JPG', 'JPEG', 'PNG')
            ORDER BY ContentDocument.CreatedDate DESC 
            LIMIT 1
        ];

        if (!links.isEmpty()) {
            return links[0].ContentDocument.LatestPublishedVersionId;
        }
        return null;
    }

    // Method to force update User Photo from a specific ContentVersion
    // Use @future to avoid Mixed DML if called from contexts that need it, 
    // though for LWC controller it can be direct if we don't mix Setup/Non-Setup in same transaction.
    // ConnectApi requires 'SeeAllData=true' in tests usually, but handles DML internally.
    @AuraEnabled
    public static String updateUserPhoto(Id contactId, Id fileId) {
        try {
            User u = getUserRecordId(contactId);
            if (u != null) {
                // Determine if fileId is ContentVersion or ContentDocument
                Id contentVersionId = fileId;
                String idStr = (String)fileId;
                
                // If ID starts with 069, it is ContentDocument. We need ContentVersion (068).
                if (idStr.startsWith('069')) {
                    ContentDocument cd = [SELECT LatestPublishedVersionId FROM ContentDocument WHERE Id = :fileId LIMIT 1];
                    contentVersionId = cd.LatestPublishedVersionId;
                }
                
                // call @future method to do the actual ConnectApi call to be safe and async
                setPhotoAsync(u.Id, contentVersionId);
                return 'Success: User photo update queued.';
            } else {
                return 'No linked User found for this Contact.';
            }
        } catch (Exception e) {
            throw new AuraHandledException('Error updating user photo: ' + e.getMessage());
        }
    }

    @future(callout=true)
    public static void setPhotoAsync(Id userId, Id contentVersionId) {
        try {
            // Fetch the VersionData (Blob) from the ContentVersion
            ContentVersion cv = [SELECT VersionData, FileType, Title FROM ContentVersion WHERE Id = :contentVersionId LIMIT 1];
            
            // Map FileType to MimeType
            String contentType = 'image/jpeg'; // Default
            if (cv.FileType == 'PNG') contentType = 'image/png';
            else if (cv.FileType == 'JPG' || cv.FileType == 'JPEG') contentType = 'image/jpeg';
            
            // Set the photo using ConnectApi
            ConnectApi.BinaryInput fileInput = new ConnectApi.BinaryInput(cv.VersionData, contentType, cv.Title);
            ConnectApi.UserProfiles.setPhoto(null, userId, fileInput);
            
        } catch (Exception e) {
            System.debug('Error in setPhotoAsync: ' + e.getMessage());
        }
    }

    // Bulk Sync for Trigger
    @InvocableMethod(label='Sync Contact Photo to User' description='Syncs profile photo from Contact to User upon creation')
    public static void syncContactPhotoToUser(List<Id> userIds) {
        if (userIds.isEmpty()) return;
        syncPhotosFuture(userIds);
    }

    @future(callout=true)
    public static void syncPhotosFuture(List<Id> userIds) {
        List<User> users = [SELECT Id, ContactId FROM User WHERE Id IN :userIds AND ContactId != NULL];
        Set<Id> contactIds = new Set<Id>();
        for (User u : users) contactIds.add(u.ContactId);

        if (contactIds.isEmpty()) return;

        // Query Latest Profile Pictures for these Contacts
        List<ContentDocumentLink> links = [
            SELECT LinkedEntityId, ContentDocument.LatestPublishedVersionId 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId IN :contactIds 
            AND ContentDocument.FileType IN ('JPG', 'JPEG', 'PNG')
            ORDER BY ContentDocument.CreatedDate ASC // We want DESC but query per parent is hard. 
            // We'll process all and put in Map, last one wins (mimicking DESC creation)
        ];

        Map<Id, Id> contactToVersionMap = new Map<Id, Id>();
        for (ContentDocumentLink cdl : links) {
            contactToVersionMap.put(cdl.LinkedEntityId, cdl.ContentDocument.LatestPublishedVersionId);
        }

        // Process updates
        // Note: ConnectApi might have limits on number of calls per transaction. 
        // 100 max callouts? setPhoto might be 1.
        // If list is large, this might fail. Assuming low volume (manual conversion).
        for (User u : users) {
            if (contactToVersionMap.containsKey(u.ContactId)) {
                Id versionId = contactToVersionMap.get(u.ContactId);
                try {
                    // Reuse logic - but we can't call another future from future.
                    // Inline logic here.
                    ContentVersion cv = [SELECT VersionData, FileType, Title FROM ContentVersion WHERE Id = :versionId LIMIT 1];
                    String contentType = 'image/jpeg';
                    if (cv.FileType == 'PNG') contentType = 'image/png';
                    
                    ConnectApi.BinaryInput fileInput = new ConnectApi.BinaryInput(cv.VersionData, contentType, cv.Title);
                    ConnectApi.UserProfiles.setPhoto(null, u.Id, fileInput);
                } catch (Exception e) {
                    System.debug('Error syncing photo for User ' + u.Id + ': ' + e.getMessage());
                }
            }
        }
    }
}
