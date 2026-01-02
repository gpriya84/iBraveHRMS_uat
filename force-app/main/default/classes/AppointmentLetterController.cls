/*public with sharing class AppointmentLetterController {
    public Contact contact { get; private set; }
    public Salary_Details__c salaryDetail { get; private set; }

    public AppointmentLetterController(ApexPages.StandardController controller) {
        Id contactId = ApexPages.currentPage().getParameters().get('id') != null 
            ? ApexPages.currentPage().getParameters().get('id')
            : null;

        if (contactId != null) {
            // Query Contact with related Salary Detail record. 
            // Assuming Salary_Details__c has a lookup Contact__c.
            contact = [
                SELECT Id, Name, Email,Manager__c, MailingStreet, MailingCity, MailingState, MailingPostalCode,
                       Hire_Date__c, Designation__c
                FROM Contact WHERE Id = :contactId LIMIT 1
            ];

            List<Salary_Details__c> salaryList = [
                SELECT Id, Basic_Pay_PF_Retirement_Benefits__c,House_Rent_Allowance_HRA__c, Other_Basic__c, Gross_Salary_Annual__c, Annual_CTC__c
                FROM Salary_Details__c WHERE Contact__c = :contactId LIMIT 1
            ];
            if (!salaryList.isEmpty()) {
                salaryDetail = salaryList[0];
            } else {
                salaryDetail = new Salary_Details__c();
            }
        } else {
            contact = new Contact();
            salaryDetail = new Salary_Details__c();
        }
    }
}*/
public with sharing class AppointmentLetterController {
    public Contact contact { get; private set; }
    public Salary_Details__c salaryDetail { get; private set; }
    public Boolean hasError { get; private set; }
    public String errorMessage { get; private set; }

    public AppointmentLetterController(ApexPages.StandardController controller) {
        
        hasError = false;

        Id contactId = ApexPages.currentPage().getParameters().get('id');

        if (contactId == null) {
            hasError = true;
            errorMessage = 'Invalid Contact ID.';
            return;
        }

        // Get Contact
        contact = [
            SELECT Id, Name, Email, Manager__c, MailingStreet, MailingCity, MailingState,
                   MailingPostalCode, Hire_Date__c, Designation__c
            FROM Contact
            WHERE Id = :contactId
            LIMIT 1
        ];

        // Get Salary Details
        List<Salary_Details__c> salaryList = [
            SELECT Id, Basic_Pay_PF_Retirement_Benefits__c,
                   House_Rent_Allowance_HRA__c, Other_Basic__c,
                   Gross_Salary_Annual__c, Annual_CTC__c
            FROM Salary_Details__c
            WHERE Contact__c = :contactId
            LIMIT 1
        ];

        if (salaryList.isEmpty()) {
            hasError = true;
            errorMessage = 'Salary Details are missing for this employee. Please complete Salary Details before generating the Appointment Letter.';
            return;
        }

        salaryDetail = salaryList[0];
    }
}