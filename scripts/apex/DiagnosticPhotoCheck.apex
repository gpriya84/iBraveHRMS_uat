// Diagnostic Script to Check User Photo Sync Status

List<User> usersToCheck = [
    SELECT Id, Name, ContactId, FullPhotoUrl, SmallPhotoUrl 
    FROM User 
    WHERE ContactId != NULL 
    AND IsActive = TRUE 
    ORDER BY LastModifiedDate DESC 
    LIMIT 5
];

System.debug('--------------------------------------------------');
System.debug('Checking ' + usersToCheck.size() + ' recent Portal Users...');

for (User u : usersToCheck) {
    System.debug('--------------------------------------------------');
    System.debug('User: ' + u.Name);
    System.debug('Contact ID: ' + u.ContactId);
    System.debug('User Photo URL: ' + u.FullPhotoUrl);
    
    // Check if it is a default photo
    // Default Salesforce photos usually look like: .../profilephoto/005/T
    // Custom photos usually look like: .../profilephoto/729.../F (or different ID) or have a version hash
    Boolean isDefault = u.FullPhotoUrl.contains('profilephoto/005/T') || u.FullPhotoUrl.endsWith('/profilephoto/005/T');
    
    if (isDefault) {
        System.debug('Photo Status: [DEFAULT/MISSING] - This user has the standard placeholder photo.');
    } else {
        System.debug('Photo Status: [CUSTOM] - This user has a custom photo uploaded.');
    }

    // Check for Files on the Contact
    List<ContentDocumentLink> contactFiles = [
        SELECT ContentDocument.Title, ContentDocument.LatestPublishedVersionId, ContentDocument.CreatedDate 
        FROM ContentDocumentLink 
        WHERE LinkedEntityId = :u.ContactId 
        AND ContentDocument.FileExtension IN ('jpg', 'jpeg', 'png', 'gif')
        ORDER BY ContentDocument.CreatedDate DESC 
        LIMIT 1
    ];
    
    if (!contactFiles.isEmpty()) {
        System.debug('Contact File Found: Yes');
        System.debug('Recent File: ' + contactFiles[0].ContentDocument.Title + ' (Created: ' + contactFiles[0].ContentDocument.CreatedDate + ')');
        
        if (isDefault) {
             System.debug('⚠️ SYNC ISSUE DETECTED: Contact has a photo, but User has default photo.');
        } else {
             System.debug('✅ SYNC LIKELY SUCCESSFUL: Contact has photo and User has custom photo.');
        }
    } else {
        System.debug('Contact File Found: No');
        if (!isDefault) {
            System.debug('ℹ️ Note: User has a custom photo, but no file found on Contact (maybe uploaded directly to User or file deleted).');
        }
    }
}
System.debug('--------------------------------------------------');
