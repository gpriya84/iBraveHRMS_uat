Id parentId = '0PSfs0000002521GAA'; // SFWhatsApp Profile PermSet

// 1. Grant Object Permissions
ObjectPermissions op = new ObjectPermissions();
op.ParentId = parentId;
op.SobjectType = 'Service__c';
op.PermissionsRead = true;
op.PermissionsCreate = true;
insert op;

// 2. Grant Field Permissions
String[] fields = new String[]{'Email_Body__c', 'Whatsapp__c', 'whatsappfrom__c'};
List<FieldPermissions> fpList = new List<FieldPermissions>();
for(String f : fields) {
    FieldPermissions fp = new FieldPermissions();
    fp.ParentId = parentId;
    fp.SobjectType = 'Service__c';
    fp.Field = 'Service__c.' + f;
    fp.PermissionsRead = true;
    fp.PermissionsEdit = true;
    fpList.add(fp);
}
insert fpList;

System.debug('Permissions granted to Service__c for Guest User');
