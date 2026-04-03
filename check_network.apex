List<Network> networks = [SELECT Id, Name FROM Network LIMIT 1];
if (networks.isEmpty()) {
    System.debug('No Network found in this org.');
} else {
    System.debug('Found Network: ' + networks[0].Name + ' Id: ' + networks[0].Id);
}
