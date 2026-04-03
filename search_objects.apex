Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
for(String sName : gd.keySet()) {
    if (sName.containsIgnoreCase('Education')) {
        System.debug('Found Object: ' + sName);
    }
}
