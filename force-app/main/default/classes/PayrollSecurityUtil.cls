/**
 * @description Centralized server-side role, ownership, and PII masking helper
 * for iBRAVE Payroll Management and Employee Self-Service Portal endpoints.
 */
public without sharing class PayrollSecurityUtil {

    private static Map<Id, Boolean> adminCacheByUser = new Map<Id, Boolean>();

    /**
     * @description Clears per-user cache when switching personas in tests.
     */
    @TestVisible
    private static void clearCache() {
        adminCacheByUser.clear();
    }

    /**
     * @description Returns true if the active caller holds the Payroll_Administrator Custom Permission,
     * System Administrator profile, or HR Manager / HR Team employee category.
     */
    public static Boolean isPayrollAdmin() {
        Id uid = UserInfo.getUserId();
        if (uid == null) return false;
        if (!Test.isRunningTest() && adminCacheByUser.containsKey(uid)) {
            return adminCacheByUser.get(uid);
        }

        Boolean isAdmin = false;
        try {
            if (FeatureManagement.checkPermission('Payroll_Administrator')) {
                isAdmin = true;
            } else {
                List<User> users = [
                    SELECT Profile.Name, Employee_Category__c
                    FROM User
                    WHERE Id = :uid
                    LIMIT 1
                ];
                if (!users.isEmpty()) {
                    User u = users[0];
                    String profName = u.Profile != null ? u.Profile.Name : '';
                    isAdmin = profName == 'System Administrator'
                        || u.Employee_Category__c == 'HR Manager'
                        || u.Employee_Category__c == 'HR Team';
                }
            }
        } catch (Exception ex) {
            isAdmin = false;
        }
        adminCacheByUser.put(uid, isAdmin);
        return isAdmin;
    }

    /**
     * @description Enforces HR/Payroll Admin authorization on privileged Apex endpoints.
     */
    public static void assertPayrollAdmin() {
        if (!isPayrollAdmin()) {
            throw new AuraHandledException('Access Denied: Only authorized HR / Payroll Administrators can perform this action.');
        }
    }

    /**
     * @description Resolves the Contact linked to the current logged-in User.
     */
    public static Contact resolveCurrentEmployeeContact() {
        Id currentUserId = UserInfo.getUserId();
        List<User> users = [SELECT ContactId, Email, Name FROM User WHERE Id = :currentUserId LIMIT 1];
        if (users.isEmpty()) return null;
        User currentUser = users[0];

        if (currentUser.ContactId != null) {
            List<Contact> byId = [
                SELECT Id, Name, FirstName, LastName, Email, Birthdate, Employee_Id__c, Employee_Category__c
                FROM Contact
                WHERE Id = :currentUser.ContactId
                LIMIT 1
            ];
            if (!byId.isEmpty()) return byId[0];
        }

        if (String.isNotBlank(currentUser.Email)) {
            List<Contact> byEmail = [
                SELECT Id, Name, FirstName, LastName, Email, Birthdate, Employee_Id__c, Employee_Category__c
                FROM Contact
                WHERE Email = :currentUser.Email
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
            if (!byEmail.isEmpty()) return byEmail[0];
        }

        if (String.isNotBlank(currentUser.Name)) {
            List<Contact> byName = [
                SELECT Id, Name, FirstName, LastName, Email, Birthdate, Employee_Id__c, Employee_Category__c
                FROM Contact
                WHERE Name = :currentUser.Name
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
            if (!byName.isEmpty()) return byName[0];
        }
        return null;
    }

    /**
     * @description Verifies caller may view/render a Monthly Payslip (Admin OR owning employee with Released/Paid non-held payslip).
     */
    public static Boolean canAccessPayslip(Id payslipId) {
        if (payslipId == null) return false;
        if (isPayrollAdmin()) return true;
        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null) return false;

        List<Monthly_Payslip__c> slips = [
            SELECT Id
            FROM Monthly_Payslip__c
            WHERE Id = :payslipId
              AND Employee__c = :emp.Id
              AND Is_Salary_Held__c != true
              AND (Release_Status__c = 'Released' OR Release_Status__c = 'Paid')
            LIMIT 1
        ];
        return !slips.isEmpty();
    }

    public static void assertPayslipAccess(Id payslipId) {
        if (!canAccessPayslip(payslipId)) {
            throw new AuraHandledException('Access Denied: You do not have permission to view or download this payslip.');
        }
    }

    /**
     * @description Verifies caller may view/render an F&F Settlement (Admin OR owning employee for Approved/Paid settlement).
     */
    public static Boolean canAccessFnF(Id settlementId) {
        if (settlementId == null) return false;
        if (isPayrollAdmin()) return true;
        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null) return false;

        List<Payroll_FnF_Settlement__c> recs = [
            SELECT Id
            FROM Payroll_FnF_Settlement__c
            WHERE Id = :settlementId
              AND Employee__c = :emp.Id
              AND (Status__c = 'Approved' OR Status__c = 'Paid')
            LIMIT 1
        ];
        return !recs.isEmpty();
    }

    public static void assertFnFAccess(Id settlementId) {
        if (!canAccessFnF(settlementId)) {
            throw new AuraHandledException('Access Denied: You do not have permission to access this Full & Final Settlement.');
        }
    }

    /**
     * @description Verifies caller may view/render a Salary Revision letter (Admin OR owning employee).
     */
    public static Boolean canAccessSalaryRevision(Id salaryId) {
        if (salaryId == null) return false;
        if (isPayrollAdmin()) return true;
        Contact emp = resolveCurrentEmployeeContact();
        if (emp == null) return false;

        List<Salary_Details__c> recs = [
            SELECT Id
            FROM Salary_Details__c
            WHERE Id = :salaryId AND Contact__c = :emp.Id
            LIMIT 1
        ];
        return !recs.isEmpty();
    }

    /**
     * @description Masks bank account digits leaving only the last 4 visible (e.g., XXXX7890).
     */
    public static String maskAccountNumber(String accountNumber) {
        if (String.isBlank(accountNumber)) return '';
        String trimmed = accountNumber.trim();
        if (trimmed.length() <= 4) return 'XXXX' + trimmed;
        return 'XXXX' + trimmed.substring(trimmed.length() - 4);
    }

    /**
     * @description Masks statutory tax/ID numbers leaving only the last 4 visible.
     */
    public static String maskIdentifier(String value) {
        if (String.isBlank(value)) return '';
        String trimmed = value.trim();
        if (trimmed.length() <= 4) return 'XXXX';
        return 'XXXXXX' + trimmed.substring(trimmed.length() - 4);
    }
}
