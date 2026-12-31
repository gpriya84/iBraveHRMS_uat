@isTest
public class RegimeSwitcherControllerTest {
    
    @testSetup
    static void setup() {
        Profile p = [SELECT Id FROM Profile WHERE Name='Standard User' LIMIT 1];
        String unique = String.valueOf(DateTime.now().getTime());

        User u = new User(
            Alias = 'regu', 
            Email = 'regimeuser' + unique + '@qbay.com', 
            EmailEncodingKey = 'UTF-8', 
            FirstName = 'Regime',
            LastName = 'Tester', 
            LanguageLocaleKey = 'en_US', 
            LocaleSidKey = 'en_US', 
            ProfileId = p.Id, 
            TimeZoneSidKey = 'Asia/Kolkata', 
            UserName = 'regimeuser' + unique + '@qbay.com'
        );
        insert u;

        Account acc = new Account(Name = 'Regime Account');
        insert acc;

        Contact con = new Contact(
            FirstName = 'Regime', 
            LastName = 'Tester', 
            AccountId = acc.Id, 
            Email = u.Email,
            Employee_Id__c = 'Q-REG-01',
            User_Department__c = 'Salesforce',
            Employee_Category__c = 'On-Role(Team Member)',
            Professional_Tax_State__c = 'Tamil Nadu',
            Tax_Regime__c = 'New Regime'
        );
        insert con;

        Salary_Details__c sd = new Salary_Details__c(
            Contact__c = con.Id,
            Gross_Salary__c = 1500000,
            Basic_Percentage__c = 40,
            HRA_percentage__c = 20,
            Is_Active__c = true
        );
        insert sd;
    }

    @isTest
    static void testGetInitialDataAndSwitchRegime() {
        User u = [SELECT Id, Name FROM User WHERE FirstName = 'Regime' AND LastName = 'Tester' LIMIT 1];

        Test.startTest();
        System.runAs(u) {
            Map<String, Object> data = RegimeSwitcherController.getInitialData();
            System.assertEquals(true, data.get('success'), 'Initial data should load successfully: ' + data.get('error'));
            System.assertNotEquals(null, data.get('financialYear'));
            System.assertNotEquals(null, data.get('newRegime'));
            System.assertNotEquals(null, data.get('oldRegime'));

            // Switch Regime to Old Regime
            RegimeSwitcherController.updateRegime('Old Regime');
        }
        Test.stopTest();

        Contact updatedCon = [SELECT Tax_Regime__c FROM Contact WHERE FirstName = 'Regime' AND LastName = 'Tester' LIMIT 1];
        System.assertEquals('Old Regime', updatedCon.Tax_Regime__c);
    }

    @isTest
    static void testClearTaxExampleFromImage2() {
        // Replicating exactly Ms. Neha's numbers from user's image 2:
        // Salary: 15,00,000 | Freelance: 50,000 | Savings: 7,000 | Home loan interest: 1,50,000
        Test.startTest();
        RegimeSwitcherController.ClearTaxComparison comp = 
            RegimeSwitcherController.computeClearTaxComparison(
                1500000, 600000, 300000, '2026-27',
                0, 0, 150000, 0, 0, 50000, 7000
            );
        Test.stopTest();

        System.assertNotEquals(null, comp);
        // Taxable income old: 15,00,000 - 50k + 50k + 7k - 1.5L (home) - 7k (80TTA) = 13,50,000
        System.assertEquals(1350000, comp.taxableIncomeOld);
        // Old Tax payable: ₹2,26,200
        System.assertEquals(226200.00, comp.totalTaxOld);

        // Taxable income new: 15,00,000 - 75k + 50k + 7k = 14,82,000
        System.assertEquals(1482000, comp.taxableIncomeNew);
        // New Tax payable: ₹1,06,392
        System.assertEquals(106392.00, comp.totalTaxNew);

        // Recommendation is New Regime
        System.assertEquals('New Regime', comp.recommendedRegime);
        // Savings = 2,26,200 - 1,06,392 = 1,19,808
        System.assertEquals(119808.00, comp.annualSavings);
    }

    @isTest
    static void testConfirmAndLockRegime() {
        User u = [SELECT Id, Name FROM User WHERE FirstName = 'Regime' AND LastName = 'Tester' LIMIT 1];

        Test.startTest();
        System.runAs(u) {
            // Confirm and lock New Regime
            Map<String, Object> lockResult = RegimeSwitcherController.confirmAndLockRegime(
                'New Regime', '2026-27', 150000, 25000, 100000, 50000, 120000
            );
            System.assertEquals(true, lockResult.get('success'));

            // Fetch portal data to verify locked status
            RegimeSwitcherController.PortalDataResult portalData = 
                RegimeSwitcherController.getPortalTaxData('2026-27', null, null, null, null, null, null, null);
            System.assertEquals(true, portalData.success);
            System.assertEquals(true, portalData.isRegimeLocked);
            System.assertEquals('New Regime', portalData.currentRegime);
            System.assert(portalData.lockBannerMessage.contains('Locked'));
        }
        Test.stopTest();
    }

    @isTest
    static void testErrorScenarios() {
        Profile p = [SELECT Id FROM Profile WHERE Name='Standard User' LIMIT 1];
        String unique = String.valueOf(DateTime.now().getTime()) + 'no';
        User noContactUser = new User(
            Alias = 'nocon', 
            Email = 'nocontact' + unique + '@qbay.com', 
            EmailEncodingKey = 'UTF-8', 
            FirstName = 'NoContact',
            LastName = 'User', 
            LanguageLocaleKey = 'en_US', 
            LocaleSidKey = 'en_US', 
            ProfileId = p.Id, 
            TimeZoneSidKey = 'Asia/Kolkata', 
            UserName = 'nocontact' + unique + '@qbay.com'
        );
        insert noContactUser;

        Test.startTest();
        System.runAs(noContactUser) {
            Map<String, Object> data = RegimeSwitcherController.getInitialData();
            System.assertEquals(false, data.get('success'));
        }
        Test.stopTest();
    }
}
