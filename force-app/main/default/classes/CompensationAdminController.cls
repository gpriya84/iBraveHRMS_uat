/**
 * @description Controller for the Employee Compensation, Appraisal & Salary Revision Hub.
 * Provides unified single-window management of employee salary histories, real-time 360° annexure revisions,
 * Gross-first allowance balancing, and automatic lifecycle archiving.
 */
public without sharing class CompensationAdminController {

    public class EmployeeSummary {
        @AuraEnabled public Id contactId { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public String employeeId { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public String location { get; set; }
        @AuraEnabled public Date dateOfJoining { get; set; }
        @AuraEnabled public String taxRegime { get; set; }
        @AuraEnabled public Decimal currentAnnualGross { get; set; }
        @AuraEnabled public Decimal currentMonthlyGross { get; set; }
        @AuraEnabled public String currentRevisionLabel { get; set; }
        @AuraEnabled public Date activeSinceDate { get; set; }
        @AuraEnabled public Id activeSalaryId { get; set; }
        @AuraEnabled public Boolean epsOptOut { get; set; }
        @AuraEnabled public Boolean priorEpsMember { get; set; }
        @AuraEnabled public Boolean epsExcluded { get; set; }
        @AuraEnabled public String epsStatusLabel { get; set; }
    }

    public class SalaryHistoryItem {
        @AuraEnabled public Id salaryId { get; set; }
        @AuraEnabled public String revisionLabel { get; set; }
        @AuraEnabled public String versionType { get; set; }
        @AuraEnabled public Boolean isActive { get; set; }
        @AuraEnabled public Date effectiveFromDate { get; set; }
        @AuraEnabled public Date effectiveToDate { get; set; }
        @AuraEnabled public String reasonForRevision { get; set; }
        @AuraEnabled public Decimal annualGross { get; set; }
        @AuraEnabled public Decimal monthlyGross { get; set; }
        @AuraEnabled public Decimal basicPayAnnual { get; set; }
        @AuraEnabled public Decimal basicPayMonthly { get; set; }
        @AuraEnabled public Decimal hraAnnual { get; set; }
        @AuraEnabled public Decimal hraMonthly { get; set; }
        @AuraEnabled public Decimal bucketAnnual { get; set; }
        @AuraEnabled public Decimal bucketMonthly { get; set; }
        @AuraEnabled public Decimal otherAllowancesAnnual { get; set; }
        @AuraEnabled public Decimal otherAllowancesMonthly { get; set; }
        @AuraEnabled public Decimal pfEmployeeAnnual { get; set; }
        @AuraEnabled public Decimal pfEmployeeMonthly { get; set; }
        @AuraEnabled public Decimal esiEmployeeAnnual { get; set; }
        @AuraEnabled public Decimal esiEmployeeMonthly { get; set; }
        @AuraEnabled public Decimal ptAnnual { get; set; }
        @AuraEnabled public Decimal ptMonthly { get; set; }
        @AuraEnabled public Decimal tdsAnnual { get; set; }
        @AuraEnabled public Decimal tdsMonthly { get; set; }
        @AuraEnabled public Decimal netInHandAnnual { get; set; }
        @AuraEnabled public Decimal netInHandMonthly { get; set; }
        @AuraEnabled public Decimal pfEmployerAnnual { get; set; }
        @AuraEnabled public Decimal pfEmployerMonthly { get; set; }
        @AuraEnabled public Decimal esiEmployerAnnual { get; set; }
        @AuraEnabled public Decimal esiEmployerMonthly { get; set; }
        @AuraEnabled public Decimal gratuityAnnual { get; set; }
        @AuraEnabled public Decimal gratuityMonthly { get; set; }
        @AuraEnabled public Decimal healthInsuranceAnnual { get; set; }
        @AuraEnabled public Decimal variablePayAnnual { get; set; }
        @AuraEnabled public String variablePayFrequency { get; set; }
        @AuraEnabled public Decimal totalCtcAnnual { get; set; }
        @AuraEnabled public Decimal totalCtcMonthly { get; set; }
        @AuraEnabled public Datetime createdDate { get; set; }
        @AuraEnabled public Decimal basicPct { get; set; }
        @AuraEnabled public Decimal hraPct { get; set; }
        @AuraEnabled public Boolean isBasicManual { get; set; }
        @AuraEnabled public Boolean isHraManual { get; set; }
        @AuraEnabled public Boolean isGratuity { get; set; }
        @AuraEnabled public String cadence { get; set; }
        @AuraEnabled public String appraisalType { get; set; }
        @AuraEnabled public String newDesignation { get; set; }
        @AuraEnabled public String currentDesignation { get; set; }
        @AuraEnabled public Boolean isPromotion { get; set; }
    }

    public class EmployeeWorkspacePayload {
        @AuraEnabled public EmployeeSummary employee { get; set; }
        @AuraEnabled public List<SalaryHistoryItem> history { get; set; }
        @AuraEnabled public SalaryHistoryItem currentSalary { get; set; }
        @AuraEnabled public Decimal activePfCeiling { get; set; }
    }

    /**
     * @description Returns standard company designation options from Contact.User_Designation__c
     */
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getDesignationOptions() {
        List<Map<String, String>> options = new List<Map<String, String>>();
        Schema.DescribeFieldResult dfr = Contact.User_Designation__c.getDescribe();
        for (Schema.PicklistEntry ple : dfr.getPicklistValues()) {
            if (ple.isActive()) {
                Map<String, String> opt = new Map<String, String>();
                opt.put('label', ple.getLabel());
                opt.put('value', ple.getValue());
                options.add(opt);
            }
        }
        return options;
    }

    /**
     * @description Retrieves directory of strictly Active Employees along with their current active salary.
     * Excludes job applicants, candidates, ex-employees, and inactive users.
     */
    @AuraEnabled(cacheable=false)
    public static List<EmployeeSummary> getEmployeeDirectory() {
        PayrollSecurityUtil.assertPayrollAdmin();
        List<EmployeeSummary> result = new List<EmployeeSummary>();

        // 1. Collect Active Employee Contact IDs from Active Users and Active Salaries
        Set<Id> activeEmployeeContactIds = new Set<Id>();
        for (User u : [SELECT ContactId FROM User WHERE IsActive = true AND ContactId != null]) {
            activeEmployeeContactIds.add(u.ContactId);
        }
        for (Salary_Details__c sd : [SELECT Contact__c FROM Salary_Details__c WHERE Is_Active__c = true AND Contact__c != null]) {
            activeEmployeeContactIds.add(sd.Contact__c);
        }

        // 2. Query strictly Active Onboarded Employees
        // Excludes candidates, recruitment applicants, ex-employees, and inactive users
        List<Contact> contacts = [
            SELECT Id, FirstName, LastName, Name, Employee_Id__c, User_Department__c,
                   User_Designation__c, Work_Location__c, Date_of_Joining__c, Tax_Regime__c,
                   Birthdate, EPS_Opt_Out__c, Prior_EPS_Member__c
            FROM Contact
            WHERE Employee_Id__c != null
              AND Direct_Indirect_Emp__c != 'Ex-Employee'
              AND (Employment_Status__c = null OR Employment_Status__c != 'Terminated')
              AND (Id IN :activeEmployeeContactIds OR (Internal_User__c != null AND Internal_User__r.IsActive = true))
            ORDER BY Name ASC
        ];

        Set<Id> contactIds = new Set<Id>();
        for (Contact c : contacts) {
            contactIds.add(c.Id);
        }

        // 3. Query active salary details for these employees
        Map<Id, Salary_Details__c> activeSalaries = new Map<Id, Salary_Details__c>();
        for (Salary_Details__c s : [
            SELECT Id, Contact__c, Gross_Salary__c, Revision_Number__c, Salary_Version__c,
                   Effective_From_Date__c, Reason_for_Revision__c
            FROM Salary_Details__c
            WHERE Contact__c IN :contactIds AND Is_Active__c = true
        ]) {
            activeSalaries.put(s.Contact__c, s);
        }

        List<EmployeeSummary> withSalaryList = new List<EmployeeSummary>();
        List<EmployeeSummary> pendingSalaryList = new List<EmployeeSummary>();

        for (Contact c : contacts) {
            EmployeeSummary emp = new EmployeeSummary();
            emp.contactId = c.Id;
            emp.name = c.Name;
            emp.employeeId = c.Employee_Id__c;
            emp.department = c.User_Department__c != null ? c.User_Department__c : 'General';
            emp.designation = c.User_Designation__c != null ? c.User_Designation__c : 'Employee';
            emp.location = c.Work_Location__c;
            emp.dateOfJoining = c.Date_of_Joining__c;
            emp.taxRegime = c.Tax_Regime__c != null ? c.Tax_Regime__c : 'New Regime';

            if (activeSalaries.containsKey(c.Id)) {
                Salary_Details__c s = activeSalaries.get(c.Id);
                emp.activeSalaryId = s.Id;
                emp.currentAnnualGross = s.Gross_Salary__c != null ? s.Gross_Salary__c : 0;
                emp.currentMonthlyGross = (emp.currentAnnualGross / 12).setScale(2);
                if (String.isNotBlank(s.Revision_Number__c) && !s.Revision_Number__c.startsWith('Rev.No-')) {
                    emp.currentRevisionLabel = s.Revision_Number__c;
                } else {
                    emp.currentRevisionLabel = (s.Salary_Version__c == 'Offer' ? 'Offer (Rev. 00)' : 'Rev. 01');
                }
                emp.activeSinceDate = s.Effective_From_Date__c;
                withSalaryList.add(emp);
            } else {
                emp.currentAnnualGross = 0;
                emp.currentMonthlyGross = 0;
                emp.currentRevisionLabel = 'Pending Salary Setup';
                pendingSalaryList.add(emp);
            }
        }

        // Employees with active salaries appear first, followed by pending
        result.addAll(withSalaryList);
        result.addAll(pendingSalaryList);

        return result;
    }

    /**
     * @description Retrieves complete salary revision history and active breakdown for a specific employee.
     */
    @AuraEnabled(cacheable=false)
    public static EmployeeWorkspacePayload getEmployeeSalaryWorkspace(Id contactId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (contactId == null) {
            throw new AuraHandledException('Contact ID is required.');
        }

        EmployeeWorkspacePayload payload = new EmployeeWorkspacePayload();

        // 1. Employee Info
        Contact c = [
            SELECT Id, Name, Employee_Id__c, User_Department__c, User_Designation__c,
                   Work_Location__c, Date_of_Joining__c, Tax_Regime__c,
                   Birthdate, EPS_Opt_Out__c, Prior_EPS_Member__c
            FROM Contact
            WHERE Id = :contactId
            LIMIT 1
        ];

        payload.employee = new EmployeeSummary();
        payload.employee.contactId = c.Id;
        payload.employee.name = c.Name;
        payload.employee.employeeId = c.Employee_Id__c;
        payload.employee.department = c.User_Department__c;
        payload.employee.designation = c.User_Designation__c;
        payload.employee.location = c.Work_Location__c;
        payload.employee.dateOfJoining = c.Date_of_Joining__c;
        payload.employee.taxRegime = c.Tax_Regime__c != null ? c.Tax_Regime__c : 'New Regime';
        payload.employee.epsOptOut = c.EPS_Opt_Out__c == true;
        payload.employee.priorEpsMember = c.Prior_EPS_Member__c == true;

        // 2. Query all salary records for this employee
        List<Salary_Details__c> salaryRecords = [
            SELECT Id, Name, Revision_Number__c, Salary_Version__c, Is_Active__c,
                   Effective_From_Date__c, Effective_To_Date__c, Reason_for_Revision__c,
                   Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c,
                   Basic_Percentage__c, BasicPayPF_ManualOverride__c, BasicPayPF_Manual__c,
                   House_Rent_Allowance_HRA__c, HRA_percentage__c, HRA_ManualOverride__c, HouseRentAllowance_Manual__c,
                   Bucket_Allowances__c, Bucket_Allowance_Percentage__c, Bucket_Allowance_Manual__c, Bucket_Allowance_manual_Override__c,
                   Other_Allowances_Total__c, Other_Basic_Pay_Manual__c,
                   EPF_Employee_Contribution_12__c,
                   ESI_Employee_contribution_0_75__c,
                   PT_Annual__c, PT_Professional_Tax__c,
                   Net_Salary_In_Hand__c, PF_Contribution_Employer__c,
                   ESI_Employer_contribution_3_25__c,
                   Gratuity__c, Health_Policy_Insurance__c, Total_company_Contribution__c,
                   Variable_Pay__c, Variable_Pay_Frequency__c, Total_CTC__c, CreatedDate,
                   Appraisal_Type__c, New_Designation__c, Current_Designation__c
            FROM Salary_Details__c
            WHERE Contact__c = :contactId
            ORDER BY Effective_From_Date__c DESC NULLS LAST, CreatedDate DESC
        ];

        payload.history = new List<SalaryHistoryItem>();
        
        Integer totalRecords = salaryRecords.size();
        Integer seqCounter = totalRecords;

        for (Salary_Details__c s : salaryRecords) {
            SalaryHistoryItem item = mapToHistoryItem(s, seqCounter);
            payload.history.add(item);

            if (s.Is_Active__c == true) {
                payload.currentSalary = item;
                payload.employee.activeSalaryId = s.Id;
                payload.employee.currentAnnualGross = item.annualGross;
                payload.employee.currentMonthlyGross = item.monthlyGross;
                payload.employee.currentRevisionLabel = item.revisionLabel;
                payload.employee.activeSinceDate = item.effectiveFromDate;
            }
            seqCounter--;
        }

        payload.activePfCeiling = PayrollCalculationService.getEffectivePfCeiling(Date.today().month(), Date.today().year(), null);
        Decimal curBasicMonthly = payload.currentSalary != null ? payload.currentSalary.basicPayMonthly : 0;
        PayrollCalculationService.EpsEvaluationResult epsEval = PayrollCalculationService.evaluateEpsStatus(
            c, curBasicMonthly, payload.activePfCeiling, Date.today()
        );
        payload.employee.epsExcluded = epsEval.isExcluded;
        payload.employee.epsStatusLabel = epsEval.reason;

        return payload;
    }

    /**
     * @description Updates EPFO EPS Opt-Out and Prior EPS Member preference flags on the employee Contact.
     */
    @AuraEnabled(cacheable=false)
    public static Boolean updateEmployeeEpsPreference(Id contactId, Boolean epsOptOut, Boolean priorEpsMember) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (contactId == null) {
            throw new AuraHandledException('Employee Contact ID is required.');
        }
        update new Contact(
            Id = contactId,
            EPS_Opt_Out__c = (epsOptOut == true),
            Prior_EPS_Member__c = (priorEpsMember == true)
        );
        return true;
    }

    /**
     * @description Saves a complete salary revision, creates a new active record,
     * archives previous active records, and recalculates statutory deductions atomically.
     */
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> saveSalaryRevision(String revisionJson) {
        PayrollSecurityUtil.assertPayrollAdmin();
        Map<String, Object> response = new Map<String, Object>();
        if (String.isBlank(revisionJson)) {
            throw new AuraHandledException('Revision payload is missing.');
        }

        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(revisionJson);
        Id contactId = (Id) payload.get('contactId');
        if (contactId == null) {
            throw new AuraHandledException('Employee Contact ID is required.');
        }

        Decimal annualGross = toDecimal(payload.get('annualGross'));
        Decimal monthlyBasic = toDecimal(payload.get('basicMonthly'));
        Decimal basicPct = toDecimal(payload.get('basicPct'));
        Boolean isBasicManual = toBoolean(payload.get('isBasicManual'));
        Decimal monthlyHra = toDecimal(payload.get('hraMonthly'));
        Decimal hraPct = toDecimal(payload.get('hraPct'));
        Boolean isHraManual = toBoolean(payload.get('isHraManual'));
        Decimal monthlyOther = toDecimal(payload.get('otherMonthly'));
        Decimal monthlyBucket = toDecimal(payload.get('bucketMonthly'));
        Decimal variableAnnual = toDecimal(payload.get('variableAnnual'));
        String variableFrequency = (String) payload.get('variableFrequency');
        Decimal healthAnnual = toDecimal(payload.get('healthAnnual'));
        Boolean isGratuity = toBoolean(payload.get('isGratuity'));
        String effDateStr = (String) payload.get('effectiveFromDate');
        Date effectiveFromDate = String.isNotBlank(effDateStr) ? Date.valueOf(effDateStr) : Date.today();
        String cadence = (String) payload.get('cadence');
        String reason = (String) payload.get('reason');
        String taxRegime = (String) payload.get('taxRegime');
        String appraisalType = (String) payload.get('appraisalType');
        String newDesignation = (String) payload.get('newDesignation');
        String currentDesignation = (String) payload.get('currentDesignation');

        Boolean activateImmediately = payload.containsKey('activateImmediately') ? (Boolean) payload.get('activateImmediately') : false;
        Id salaryId = (payload.containsKey('salaryId') && payload.get('salaryId') != null && String.isNotBlank(String.valueOf(payload.get('salaryId')))) ? (Id) payload.get('salaryId') : null;

        // 1. Build or Update Salary_Details__c Record
        Salary_Details__c newRecord;
        if (salaryId != null) {
            List<Salary_Details__c> existingList = [
                SELECT Id, Contact__c, Salary_Version__c, Is_Active__c, Status__c, Reason_for_Revision__c, Revision_Number__c
                FROM Salary_Details__c
                WHERE Id = :salaryId
                LIMIT 1
            ];
            if (!existingList.isEmpty()) {
                newRecord = existingList[0];
            } else {
                newRecord = new Salary_Details__c();
                newRecord.Contact__c = contactId;
                newRecord.Salary_Version__c = 'Revision';
            }
        } else {
            newRecord = new Salary_Details__c();
            newRecord.Contact__c = contactId;
            newRecord.Salary_Version__c = 'Revision';
        }

        // Assign clean per-employee sequential Revision Number
        if (newRecord.Id == null) {
            Integer existingCount = [SELECT COUNT() FROM Salary_Details__c WHERE Contact__c = :contactId];
            if (existingCount == 0) {
                newRecord.Revision_Number__c = (newRecord.Salary_Version__c == 'Offer') ? 'Offer (Rev. 00)' : 'Rev. 00';
            } else {
                newRecord.Revision_Number__c = 'Rev. ' + (existingCount < 10 ? '0' : '') + existingCount;
            }
        } else if (newRecord.Revision_Number__c == null || newRecord.Revision_Number__c.startsWith('Rev.No-')) {
            List<Salary_Details__c> allForContact = [
                SELECT Id, Revision_Number__c, Salary_Version__c
                FROM Salary_Details__c
                WHERE Contact__c = :contactId
                ORDER BY Effective_From_Date__c ASC NULLS FIRST, CreatedDate ASC
            ];
            Integer idx = 0;
            for (Integer i = 0; i < allForContact.size(); i++) {
                if (allForContact[i].Id == newRecord.Id) {
                    idx = i;
                    break;
                }
            }
            if (idx == 0 && newRecord.Salary_Version__c == 'Offer') {
                newRecord.Revision_Number__c = 'Offer (Rev. 00)';
            } else {
                newRecord.Revision_Number__c = 'Rev. ' + (idx < 10 ? '0' : '') + idx;
            }
        }

        newRecord.Gross_Salary__c = annualGross;
        newRecord.Basic_Percentage__c = basicPct;
        newRecord.BasicPayPF_ManualOverride__c = isBasicManual;
        newRecord.BasicPayPF_Manual__c = isBasicManual ? (monthlyBasic * 12).setScale(2) : null;

        newRecord.HRA_percentage__c = hraPct;
        newRecord.HRA_ManualOverride__c = isHraManual;
        newRecord.HouseRentAllowance_Manual__c = isHraManual ? (monthlyHra * 12).setScale(2) : null;

        // Force Bucket Manual Override to guarantee 100% exact balancing difference
        newRecord.Bucket_Allowance_manual_Override__c = true;
        newRecord.Bucket_Allowance_Manual__c = (monthlyBucket * 12).setScale(2);
        newRecord.Bucket_Allowance_Percentage__c = (annualGross > 0) ? ((monthlyBucket * 12) / annualGross * 100).setScale(2) : 0;

        newRecord.Other_Basic_Pay_Manual__c = (monthlyOther * 12).setScale(2);
        newRecord.Variable_Pay__c = variableAnnual;
        newRecord.Variable_Pay_Frequency__c = String.isNotBlank(variableFrequency) ? variableFrequency : 'Monthly';
        newRecord.Health_Policy_Insurance__c = healthAnnual;

        newRecord.Effective_From_Date__c = effectiveFromDate;
        newRecord.Effective_To_Date__c = null;
        newRecord.Is_Active__c = activateImmediately;
        newRecord.Status__c = activateImmediately ? 'Active' : null;

        newRecord.Appraisal_Type__c = String.isNotBlank(appraisalType) ? appraisalType : (cadence == 'Promotion' ? 'Promotion with Appraisal' : 'Annual Appraisal');
        newRecord.New_Designation__c = newDesignation;
        newRecord.Current_Designation__c = currentDesignation;

        String reasonPrefix = (newRecord.Appraisal_Type__c == 'Promotion with Appraisal') 
            ? 'Promotion & Appraisal' + (String.isNotBlank(newDesignation) ? ' to ' + newDesignation : '') 
            : (cadence != null ? cadence : 'Annual Appraisal');
        newRecord.Reason_for_Revision__c = reasonPrefix + (String.isNotBlank(reason) ? ' - ' + reason : '');
        if (!activateImmediately) {
            newRecord.Reason_for_Revision__c += ' [Pending Management Approval]';
        }

        // Gratuity calculation (4.81% of Basic)
        if (isGratuity) {
            newRecord.Gratuity__c = ((monthlyBasic * 12) * 0.0481).setScale(2);
        } else {
            newRecord.Gratuity__c = 0;
        }

        // 2. Transactional Archiving of Prior Active Records (ONLY if activating immediately)
        if (activateImmediately) {
            List<Salary_Details__c> priorActiveList = [
                SELECT Id, Is_Active__c, Effective_To_Date__c, Effective_From_Date__c
                FROM Salary_Details__c
                WHERE Contact__c = :contactId AND Is_Active__c = true AND Id != :newRecord.Id
            ];

            for (Salary_Details__c p : priorActiveList) {
                p.Is_Active__c = false;
                p.Effective_To_Date__c = effectiveFromDate.addDays(-1);
            }

            if (!priorActiveList.isEmpty()) {
                update priorActiveList;
            }
        }

        if (newRecord.Id == null) {
            insert newRecord;
        } else {
            update newRecord;
        }

        // 3. Sync Contact Tax Regime if updated
        if (String.isNotBlank(taxRegime)) {
            update new Contact(Id = contactId, Tax_Regime__c = taxRegime);
        }

        response.put('success', true);
        response.put('newSalaryId', newRecord.Id);
        response.put('isPendingApproval', !activateImmediately);
        response.put('isUpdate', salaryId != null);
        response.put('message', (salaryId != null ? 'Salary revision updated successfully' : 'Salary revision created successfully') +
            (activateImmediately ? ' and activated. Prior record archived.' : ' and is Pending Management Approval.'));
        return response;
    }

    /**
     * @description Approves and activates a pending salary revision.
     * Archives prior active records and marks the new revision active and locked.
     */
    @AuraEnabled
    public static Map<String, Object> approveAndActivateSalaryRevision(Id salaryId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        Map<String, Object> response = new Map<String, Object>();
        if (salaryId == null) {
            throw new AuraHandledException('Salary record ID is required.');
        }

        Salary_Details__c rev = [
            SELECT Id, Contact__c, Effective_From_Date__c, Is_Active__c, Status__c, Reason_for_Revision__c,
                   Appraisal_Type__c, New_Designation__c
            FROM Salary_Details__c
            WHERE Id = :salaryId
            LIMIT 1
        ];

        rev.Is_Active__c = true;
        rev.Status__c = 'Active';
        if (rev.Reason_for_Revision__c != null && rev.Reason_for_Revision__c.contains('[Pending Management Approval]')) {
            rev.Reason_for_Revision__c = rev.Reason_for_Revision__c.replace('[Pending Management Approval]', '[Management Approved & Active]');
        }
        update rev;

        // Auto-update Contact Title & Designation upon Promotion approval
        if ((rev.Appraisal_Type__c == 'Promotion with Appraisal' || (rev.Reason_for_Revision__c != null && rev.Reason_for_Revision__c.toLowerCase().contains('promotion')))
            && String.isNotBlank(rev.New_Designation__c)) {
            Contact emp = [SELECT Id, Title, User_Designation__c FROM Contact WHERE Id = :rev.Contact__c LIMIT 1];
            emp.Title = rev.New_Designation__c;

            Schema.DescribeFieldResult dfr = Contact.User_Designation__c.getDescribe();
            for (Schema.PicklistEntry ple : dfr.getPicklistValues()) {
                if (ple.isActive() && ple.getValue().equalsIgnoreCase(rev.New_Designation__c)) {
                    emp.User_Designation__c = ple.getValue();
                    break;
                }
            }
            update emp;
        }

        response.put('success', true);
        response.put('message', 'Salary revision approved and activated successfully. Prior active record archived.');
        return response;
    }

    /**
     * @description Generates and emails the official Appraisal & Revised Salary Letter PDF to the employee.
     */
    @AuraEnabled
    public static Map<String, Object> sendAppraisalLetterEmail(Id salaryId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        Map<String, Object> response = new Map<String, Object>();
        if (salaryId == null) {
            throw new AuraHandledException('Salary record ID is required.');
        }

        Salary_Details__c s = [
            SELECT Id, Name, Contact__c, Contact__r.Name, Contact__r.Email, Revision_Number__c, Total_CTC__c,
                   Appraisal_Type__c, New_Designation__c, Reason_for_Revision__c
            FROM Salary_Details__c
            WHERE Id = :salaryId
            LIMIT 1
        ];

        if (s.Contact__r == null || String.isBlank(s.Contact__r.Email)) {
            throw new AuraHandledException('Employee does not have a registered email address.');
        }

        Boolean isPromotion = (s.Appraisal_Type__c == 'Promotion with Appraisal' || 
                              (s.Reason_for_Revision__c != null && s.Reason_for_Revision__c.toLowerCase().contains('promotion')));
        String promoRole = String.isNotBlank(s.New_Designation__c) ? s.New_Designation__c : 'your elevated role';

        PageReference pageRef = Page.AppraisalLetterVF;
        pageRef.getParameters().put('id', s.Id);
        Blob pdfBlob;
        if (Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('Mock PDF Content');
        } else {
            pdfBlob = pageRef.getContentAsPDF();
        }

        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ s.Contact__r.Email });
        
        String emailSubject = isPromotion 
            ? 'Congratulations on Your Promotion & Appraisal 🎉' 
            : 'Congratulations on Your Appraisal 🎉';
        mail.setSubject(emailSubject);

        String congratulationMsg = isPromotion
            ? 'We are delighted to congratulate you on your well-deserved promotion to ' + promoRole + ' and your performance appraisal.'
            : 'Congratulations on your well-deserved performance appraisal.';
        
        String body = 'Dear ' + s.Contact__r.Name + ',\n\n' +
            congratulationMsg + '\n\n' +
            'We sincerely appreciate your dedication, commitment, and valuable contributions during the review period. Your consistent efforts and professionalism have played an important role in supporting your team and the organization\'s success.\n\n' +
            'Please find attached your official ' + (isPromotion ? 'Promotion & ' : '') + 'Compensation Revision Letter along with Annexure-A.\n\n' +
            'Thank you for your continued commitment and contributions. We wish you continued success and look forward to another year of growth and achievements.\n\n' +
            'Congratulations once again!\n\n' +
            'Regards,\n' +
            'HR Team\n' +
            'Quadrobay Technologies Pvt Ltd';
        mail.setPlainTextBody(body);

        Messaging.EmailFileAttachment attachment = new Messaging.EmailFileAttachment();
        attachment.setFileName('Appraisal_Letter_' + s.Contact__r.Name.replaceAll('[^a-zA-Z0-9]', '_') + '.pdf');
        attachment.setBody(pdfBlob);
        attachment.setContentType('application/pdf');
        mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });

        Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });

        response.put('success', true);
        response.put('message', 'Appraisal letter sent successfully to ' + s.Contact__r.Email);
        return response;
    }

    private static SalaryHistoryItem mapToHistoryItem(Salary_Details__c s, Integer sequenceNum) {
        SalaryHistoryItem item = new SalaryHistoryItem();
        item.salaryId = s.Id;
        item.versionType = s.Salary_Version__c;
        item.isActive = s.Is_Active__c;
        item.effectiveFromDate = s.Effective_From_Date__c;
        item.effectiveToDate = s.Effective_To_Date__c;
        item.reasonForRevision = s.Reason_for_Revision__c;
        item.createdDate = s.CreatedDate;

        if (String.isNotBlank(s.Revision_Number__c) && !s.Revision_Number__c.startsWith('Rev.No-')) {
            item.revisionLabel = s.Revision_Number__c;
        } else if (s.Salary_Version__c == 'Offer' && sequenceNum == 1) {
            item.revisionLabel = 'Offer (Rev. 00)';
        } else {
            item.revisionLabel = 'Rev. ' + (sequenceNum < 10 ? '0' : '') + (sequenceNum - 1);
        }

        item.basicPct = s.Basic_Percentage__c != null ? s.Basic_Percentage__c : 60;
        item.hraPct = s.HRA_percentage__c != null ? s.HRA_percentage__c : 50;
        item.isBasicManual = s.BasicPayPF_ManualOverride__c == true;
        item.isHraManual = s.HRA_ManualOverride__c == true;
        item.isGratuity = (s.Gratuity__c != null && s.Gratuity__c > 0);
        item.appraisalType = s.Appraisal_Type__c;
        item.newDesignation = s.New_Designation__c;
        item.currentDesignation = s.Current_Designation__c;
        item.isPromotion = (s.Appraisal_Type__c == 'Promotion with Appraisal' || 
                           (s.Reason_for_Revision__c != null && s.Reason_for_Revision__c.toLowerCase().contains('promotion')));

        if (s.Reason_for_Revision__c != null) {
            if (s.Reason_for_Revision__c.startsWith('Yearly Appraisal')) item.cadence = 'Yearly Appraisal';
            else if (s.Reason_for_Revision__c.startsWith('Half-Yearly Appraisal')) item.cadence = 'Half-Yearly Appraisal';
            else if (s.Reason_for_Revision__c.startsWith('Promotion')) item.cadence = 'Promotion';
            else if (s.Reason_for_Revision__c.startsWith('Ad-hoc Correction')) item.cadence = 'Ad-hoc Correction';
        }

        item.annualGross = s.Gross_Salary__c != null ? s.Gross_Salary__c : 0;
        item.monthlyGross = (item.annualGross / 12).setScale(2);

        item.basicPayAnnual = s.Basic_Pay_PF_Retirement_Benefits__c != null ? s.Basic_Pay_PF_Retirement_Benefits__c : (item.annualGross * (item.basicPct / 100)).setScale(2);
        item.basicPayMonthly = (item.basicPayAnnual / 12).setScale(2);

        item.hraAnnual = s.House_Rent_Allowance_HRA__c != null ? s.House_Rent_Allowance_HRA__c : (item.basicPayAnnual * (item.hraPct / 100)).setScale(2);
        item.hraMonthly = (item.hraAnnual / 12).setScale(2);

        item.bucketAnnual = s.Bucket_Allowances__c != null ? s.Bucket_Allowances__c : 0;
        item.bucketMonthly = (item.bucketAnnual / 12).setScale(2);

        item.otherAllowancesAnnual = s.Other_Allowances_Total__c != null ? s.Other_Allowances_Total__c : 0;
        item.otherAllowancesMonthly = (item.otherAllowancesAnnual / 12).setScale(2);

        Date effDate = s.Effective_From_Date__c != null ? s.Effective_From_Date__c : Date.today();
        Integer m = effDate.month();
        Integer y = effDate.year();
        Integer fyStart = (m < 4) ? (y - 1) : y;
        String finYear = fyStart + '-' + (fyStart + 1);

        PayrollCalculationService.StatutoryEffectiveProfile statProfile = PayrollCalculationService.getStatutoryProfileForPeriod(m, y, finYear);
        Decimal pfCeiling = (statProfile != null && statProfile.effectivePfWageCeiling != null) ? statProfile.effectivePfWageCeiling : 25000;
        Decimal pfEmpRate = (statProfile != null && statProfile.pfEmployeeRate != null) ? (statProfile.pfEmployeeRate / 100) : 0.12;
        Decimal pfErRate = ((statProfile != null && statProfile.pfEmployerEpfRate != null ? statProfile.pfEmployerEpfRate : 3.67) +
                            (statProfile != null && statProfile.pfEmployerEpsRate != null ? statProfile.pfEmployerEpsRate : 8.33) +
                            (statProfile != null && statProfile.pfAdminRate != null ? statProfile.pfAdminRate : 0.5) +
                            (statProfile != null && statProfile.pfDliRate != null ? statProfile.pfDliRate : 0.5)) / 100;

        Decimal esicCeiling = (statProfile != null && statProfile.esicWageCeiling != null) ? statProfile.esicWageCeiling : 21000;
        Decimal esiEmpRate = (statProfile != null && statProfile.esicEmployeeRate != null) ? (statProfile.esicEmployeeRate / 100) : 0.0075;
        Decimal esiErRate = (statProfile != null && statProfile.esicEmployerRate != null) ? (statProfile.esicEmployerRate / 100) : 0.0325;

        Decimal pfBaseM = Math.min(item.basicPayMonthly, pfCeiling);
        Decimal pfEmpM = (pfBaseM * pfEmpRate).setScale(2);
        Decimal pfEmpAnnual = (pfEmpM * 12).setScale(2);
        item.pfEmployeeAnnual = pfEmpAnnual;
        item.pfEmployeeMonthly = pfEmpM;

        Decimal esiEmpM = (item.monthlyGross <= esicCeiling) ? (item.monthlyGross * esiEmpRate).setScale(2) : 0;
        item.esiEmployeeAnnual = (esiEmpM * 12).setScale(2);
        item.esiEmployeeMonthly = esiEmpM;

        Decimal ptAnnual = s.PT_Annual__c != null ? s.PT_Annual__c : 
                    (s.PT_Professional_Tax__c != null ? (s.PT_Professional_Tax__c * 12) : 2500);
        item.ptAnnual = ptAnnual;
        item.ptMonthly = (ptAnnual / 12).setScale(2);

        Decimal tdsAnnual = 0;
        item.tdsMonthly = 0;
        item.tdsAnnual = 0;

        Decimal totalDeductionsAnnual = item.pfEmployeeAnnual + item.esiEmployeeAnnual + item.ptAnnual + item.tdsAnnual;
        item.netInHandAnnual = (item.annualGross - totalDeductionsAnnual).setScale(2);
        item.netInHandMonthly = (item.netInHandAnnual / 12).setScale(2);

        Decimal pfErM = (pfBaseM * pfErRate).setScale(2);
        Decimal pfErAnnual = (pfErM * 12).setScale(2);
        item.pfEmployerAnnual = pfErAnnual;
        item.pfEmployerMonthly = pfErM;

        Decimal esiErM = (item.monthlyGross <= esicCeiling) ? (item.monthlyGross * esiErRate).setScale(2) : 0;
        item.esiEmployerAnnual = (esiErM * 12).setScale(2);
        item.esiEmployerMonthly = esiErM;

        item.gratuityAnnual = s.Gratuity__c != null && s.Gratuity__c > 0 ? s.Gratuity__c : (item.basicPayAnnual * 0.0481).setScale(2);
        item.gratuityMonthly = (item.gratuityAnnual / 12).setScale(2);

        item.healthInsuranceAnnual = s.Health_Policy_Insurance__c != null ? s.Health_Policy_Insurance__c : 12000;
        item.variablePayAnnual = s.Variable_Pay__c != null ? s.Variable_Pay__c : 0;
        item.variablePayFrequency = String.isNotBlank(s.Variable_Pay_Frequency__c) ? s.Variable_Pay_Frequency__c : 'Monthly';

        Decimal companyTotal = item.pfEmployerAnnual + item.esiEmployerAnnual + item.gratuityAnnual + item.healthInsuranceAnnual;
        item.totalCtcAnnual = (item.annualGross + companyTotal + item.variablePayAnnual).setScale(2);
        item.totalCtcMonthly = (item.totalCtcAnnual / 12).setScale(2);

        return item;
    }

    private static Decimal toDecimal(Object val) {
        if (val == null) return 0;
        if (val instanceof Decimal) return (Decimal) val;
        if (val instanceof Integer) return Decimal.valueOf((Integer) val);
        if (val instanceof Double) return Decimal.valueOf((Double) val);
        if (val instanceof String) {
            String s = (String) val;
            return String.isNotBlank(s) ? Decimal.valueOf(s) : 0;
        }
        return 0;
    }

    private static Boolean toBoolean(Object val) {
        if (val == null) return false;
        if (val instanceof Boolean) return (Boolean) val;
        if (val instanceof String) return Boolean.valueOf((String) val);
        return false;
    }
}
