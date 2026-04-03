List<Profile> profiles = [SELECT Name FROM Profile WHERE Name LIKE '%Customer%' OR Name LIKE '%Portal%' OR Name LIKE '%Community%'];
for (Profile p : profiles) {
    System.debug('Profile: ' + p.Name);
}
