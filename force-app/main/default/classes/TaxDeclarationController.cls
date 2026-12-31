/**
 * @description Controller for Employee Tax Declarations and Admin Review/Approval Portal.
 */
public WITHOUT SHARING class TaxDeclarationController {
    
    public class DeclarationSummaryMetrics {
        @AuraEnabled public Integer totalCount { get; set; }
        @AuraEnabled public Integer pendingCount { get; set; }
        @AuraEnabled public Integer approvedCount { get; set; }
        @AuraEnabled public Integer rejectedCount { get; set; }
        @AuraEnabled public Integer draftCount { get; set; }
        @AuraEnabled public Decimal total80CClaimed { get; set; }
        @AuraEnabled public Decimal total80DClaimed { get; set; }
    }

    public class AdminDeclarationWrapper {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public Tax_Declaration__c declaration { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String employeeEmail { get; set; }
        @AuraEnabled public String employeeId { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public String financialYear { get; set; }
        @AuraEnabled public String taxRegime { get; set; }
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public String statusBadgeClass { get; set; }
        @AuraEnabled public Decimal sec80CTotal { get; set; }
        @AuraEnabled public Decimal sec80DTotal { get; set; }
        @AuraEnabled public Decimal otherExemptionsTotal { get; set; }
        @AuraEnabled public Integer proofCount { get; set; }
        @AuraEnabled public String reviewerComments { get; set; }
        @AuraEnabled public String reviewedByName { get; set; }
        @AuraEnabled public Datetime reviewedDate { get; set; }
        @AuraEnabled public Datetime lastModifiedDate { get; set; }
        @AuraEnabled public Boolean adminAdjusted { get; set; }
        @AuraEnabled public Boolean adminOverrideUnlocked { get; set; }
    }

    public class ProofFileWrapper {
        @AuraEnabled public Id documentId { get; set; }
        @AuraEnabled public Id versionId { get; set; }
        @AuraEnabled public String title { get; set; }
        @AuraEnabled public String fileExtension { get; set; }
        @AuraEnabled public String downloadUrl { get; set; }
        @AuraEnabled public Long contentSize { get; set; }
        @AuraEnabled public String category { get; set; }
    }

    public class CutoffPolicyWrapper {
        @AuraEnabled public String financialYear { get; set; }
        @AuraEnabled public Date cutoffDate { get; set; }
        @AuraEnabled public Boolean isCustomOverride { get; set; }
        @AuraEnabled public Boolean isCutoffPassed { get; set; }
    }

    public class EmployeeDeclarationContext {
        @AuraEnabled public Tax_Declaration__c declaration { get; set; }
        @AuraEnabled public CutoffPolicyWrapper cutoffPolicy { get; set; }
        @AuraEnabled public Boolean isLockedForEmployee { get; set; }
        @AuraEnabled public String lockReason { get; set; }
        @AuraEnabled public List<ProofFileWrapper> proofs { get; set; }
        @AuraEnabled public List<ProofFileWrapper> reusableDocs { get; set; }
    }

    public class DeclarationDetailWrapper {
        @AuraEnabled public Tax_Declaration__c declaration { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String employeeEmail { get; set; }
        @AuraEnabled public String employeeId { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String designation { get; set; }
        @AuraEnabled public List<ProofFileWrapper> proofs { get; set; }
        @AuraEnabled public String reviewerComments { get; set; }
        @AuraEnabled public String reviewedByName { get; set; }
        @AuraEnabled public Datetime reviewedDate { get; set; }
        @AuraEnabled public CutoffPolicyWrapper cutoffPolicy { get; set; }
    }

    // ==========================================
    // Dynamic Financial Year Utilities
    // ==========================================

    @AuraEnabled(cacheable=true)
    public static List<String> getAvailableFinancialYears() {
        return PayrollCalculationService.getAvailableFinancialYears();
    }

    private static String normalizeFinancialYear(String fy) {
        if (String.isBlank(fy)) {
            return PayrollCalculationService.getCurrentFinancialYear();
        }
        if (fy.startsWith('FY ')) {
            return fy.substring(3).trim();
        }
        return fy.trim();
    }

    private static Decimal nz(Decimal d) {
        return d != null ? d : 0;
    }

    private static Date getDefaultCutoffDateForFy(String fy) {
        Integer endYear = Date.today().year() + 1;
        if (String.isNotBlank(fy) && fy.contains('-')) {
            List<String> parts = fy.split('-');
            if (parts.size() >= 1 && parts[0].trim().isNumeric()) {
                endYear = Integer.valueOf(parts[0].trim()) + 1;
            }
        }
        return Date.newInstance(endYear, 1, 10);
    }

    @AuraEnabled(cacheable=false)
    public static CutoffPolicyWrapper getCutoffPolicy(String financialYear) {
        String fy = normalizeFinancialYear(financialYear);
        CutoffPolicyWrapper cp = new CutoffPolicyWrapper();
        cp.financialYear = fy;
        cp.cutoffDate = getDefaultCutoffDateForFy(fy);
        cp.isCustomOverride = false;

        List<HRMS_Statutory_Setting__c> settings = [
            SELECT Id, Tax_Proof_Cutoff_Date__c
            FROM HRMS_Statutory_Setting__c
            WHERE Financial_Year__c = :fy AND Is_Active__c = true
            LIMIT 1
        ];
        if (!settings.isEmpty() && settings[0].Tax_Proof_Cutoff_Date__c != null) {
            cp.cutoffDate = settings[0].Tax_Proof_Cutoff_Date__c;
            cp.isCustomOverride = true;
        }
        cp.isCutoffPassed = Date.today() > cp.cutoffDate;
        return cp;
    }

    @AuraEnabled
    public static CutoffPolicyWrapper updateProofCutoffDate(String financialYear, Date customCutoffDate) {
        PayrollSecurityUtil.assertPayrollAdmin();
        String fy = normalizeFinancialYear(financialYear);
        List<HRMS_Statutory_Setting__c> settings = [
            SELECT Id, Tax_Proof_Cutoff_Date__c, Is_Active__c
            FROM HRMS_Statutory_Setting__c
            WHERE Financial_Year__c = :fy
            ORDER BY Is_Active__c DESC
            LIMIT 1
        ];
        if (!settings.isEmpty()) {
            settings[0].Tax_Proof_Cutoff_Date__c = customCutoffDate;
            update settings[0];
        } else {
            insert new HRMS_Statutory_Setting__c(
                Name = 'FY ' + fy,
                Financial_Year__c = fy,
                Is_Active__c = true,
                Tax_Proof_Cutoff_Date__c = customCutoffDate
            );
        }
        return getCutoffPolicy(fy);
    }

    private static Id resolveEmployeeContactId(Id userId) {
        if (userId == null) return null;
        List<User> users = [SELECT ContactId, Name FROM User WHERE Id = :userId LIMIT 1];
        if (users.isEmpty()) return null;
        if (users[0].ContactId != null) return users[0].ContactId;
        List<Contact> fallback = [SELECT Id FROM Contact WHERE Name = :users[0].Name LIMIT 1];
        return fallback.isEmpty() ? null : fallback[0].Id;
    }

    // ==========================================
    // Employee Self-Service Operations
    // ==========================================

    @AuraEnabled(cacheable=true)
    public static Tax_Declaration__c getDeclaration(String financialYear) {
        try {
            financialYear = normalizeFinancialYear(financialYear);
            Id currentUserId = UserInfo.getUserId();

            List<Tax_Declaration__c> declarations = [
                SELECT Id, Name, Employee__c, Financial_Year__c, Status__c, Tax_Regime__c,
                       ELSS__c, PPF__c, LIC__c, Other_80C_Investments__c, Section_80C_Total__c,
                       Mediclaim_Self__c, Mediclaim_Parents__c, Section_80D_Total__c,
                       NPS_80CCD_1B__c, Rent_Paid_Annual__c, Landlord_PAN__c, Home_Loan_Interest__c,
                       Reviewer_Comments__c, Reviewed_By__r.Name, Reviewed_Date__c,
                       Admin_Override_Unlocked__c, Admin_Adjusted__c, Original_Claimed_Snapshot__c,
                       CreatedDate, LastModifiedDate
                FROM Tax_Declaration__c
                WHERE Employee__c = :currentUserId AND Financial_Year__c = :financialYear
                LIMIT 1
            ];

            if (declarations.isEmpty()) {
                return new Tax_Declaration__c(
                    Employee__c = currentUserId,
                    Financial_Year__c = financialYear,
                    Status__c = 'Draft'
                );
            }
            return declarations[0];
        } catch (Exception e) {
            throw new AuraHandledException('Error fetching declaration: ' + e.getMessage() + ' (Line ' + e.getLineNumber() + ')');
        }
    }

    @AuraEnabled(cacheable=false)
    public static EmployeeDeclarationContext getEmployeeDeclarationContext(String financialYear) {
        String fy = normalizeFinancialYear(financialYear);
        Tax_Declaration__c td = getDeclaration(fy);
        CutoffPolicyWrapper cp = getCutoffPolicy(fy);

        Boolean isApproved = (td.Status__c == 'Approved');
        Boolean overrideUnlocked = (td.Admin_Override_Unlocked__c == true);

        EmployeeDeclarationContext ctx = new EmployeeDeclarationContext();
        ctx.declaration = td;
        ctx.cutoffPolicy = cp;
        ctx.isLockedForEmployee = (isApproved || (cp.isCutoffPassed && !overrideUnlocked));
        if (isApproved) {
            ctx.lockReason = 'Declaration has been verified & approved by HR (Read-Only).';
        } else if (cp.isCutoffPassed && !overrideUnlocked) {
            ctx.lockReason = 'Proof submission deadline (' + cp.cutoffDate.format() + ') has passed. Contact HR/Admin to reopen if an exception is required.';
        }
        ctx.proofs = td.Id != null ? getCategorizedProofs(td.Id) : new List<ProofFileWrapper>();
        ctx.reusableDocs = getEmployeeReusableDocuments(td.Id);
        return ctx;
    }

    @AuraEnabled
    public static Id saveDeclaration(Tax_Declaration__c dec) {
        try {
            if (dec == null) throw new AuraHandledException('Declaration record cannot be null');
            if (String.isBlank(dec.Financial_Year__c)) {
                dec.Financial_Year__c = PayrollCalculationService.getCurrentFinancialYear();
            } else {
                dec.Financial_Year__c = normalizeFinancialYear(dec.Financial_Year__c);
            }
            if (dec.Employee__c == null) {
                dec.Employee__c = UserInfo.getUserId();
            }

            // Check cutoff & approval locks against existing DB state
            Tax_Declaration__c existing = null;
            List<Tax_Declaration__c> existingList = [
                SELECT Id, Status__c, Admin_Override_Unlocked__c
                FROM Tax_Declaration__c
                WHERE Employee__c = :dec.Employee__c AND Financial_Year__c = :dec.Financial_Year__c
                LIMIT 1
            ];
            if (!existingList.isEmpty()) {
                existing = existingList[0];
                dec.Id = existing.Id;
                if (existing.Status__c == 'Approved') {
                    throw new AuraHandledException('This declaration has already been approved by HR and is locked.');
                }
            }

            CutoffPolicyWrapper cp = getCutoffPolicy(dec.Financial_Year__c);
            Boolean overrideUnlocked = (existing != null && existing.Admin_Override_Unlocked__c == true);
            if (cp.isCutoffPassed && !overrideUnlocked) {
                throw new AuraHandledException('Tax proof submission window closed on ' + cp.cutoffDate.format() + '. Contact HR/Admin to unlock your declaration.');
            }

            // Cleanly compute 80C/80D totals without double-counting when Other_80C_Investments__c is supplied
            if (dec.Other_80C_Investments__c != null) {
                dec.Section_80C_Total__c = nz(dec.ELSS__c) + nz(dec.PPF__c) + nz(dec.LIC__c) + nz(dec.Other_80C_Investments__c);
            }
            if (dec.Mediclaim_Self__c != null || dec.Mediclaim_Parents__c != null) {
                dec.Section_80D_Total__c = nz(dec.Mediclaim_Self__c) + nz(dec.Mediclaim_Parents__c);
            }

            upsert dec;

            // If Tax Regime is chosen, sync to Contact
            if (String.isNotBlank(dec.Tax_Regime__c)) {
                Id cId = resolveEmployeeContactId(dec.Employee__c);
                if (cId != null) {
                    update new Contact(Id = cId, Tax_Regime__c = dec.Tax_Regime__c);
                }
            }

            return dec.Id;
        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw new AuraHandledException('Error saving declaration: ' + e.getMessage());
        }
    }

    // Alias methods for compatibility with taxDeclarationPortal LWC
    @AuraEnabled
    public static Tax_Declaration__c saveTaxDeclaration(Tax_Declaration__c declaration) {
        saveDeclaration(declaration);
        return declaration;
    }

    @AuraEnabled(cacheable=true)
    public static Tax_Declaration__c getMyTaxDeclaration(String year) {
        return getDeclaration(year);
    }

    @AuraEnabled(cacheable=true)
    public static Salary_Details__c getActiveSalaryDetails() {
        Id currentUserId = UserInfo.getUserId();
        User u = [SELECT ContactId, Name FROM User WHERE Id = :currentUserId LIMIT 1];
        Id contactId = u.ContactId;
        if (contactId == null) {
            List<Contact> fallback = [SELECT Id FROM Contact WHERE Name = :u.Name LIMIT 1];
            if (!fallback.isEmpty()) contactId = fallback[0].Id;
        }
        if (contactId == null) return null;

        List<Salary_Details__c> salaries = [
            SELECT Id, Gross_Salary__c, Gross_Salary_Annual__c, Total_CTC__c, PT_Annual__c,
                   Basic_Pay_PF_Retirement_Benefits__c, House_Rent_Allowance_HRA__c
            FROM Salary_Details__c
            WHERE Contact__c = :contactId AND Is_Active__c = true
            LIMIT 1
        ];
        return salaries.isEmpty() ? null : salaries[0];
    }

    @AuraEnabled(cacheable=true)
    public static List<ContentVersion> getProofs(Id declarationId) {
        if (declarationId == null) return new List<ContentVersion>();
        
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId = :declarationId
        ];
        
        if (links.isEmpty()) return new List<ContentVersion>();
        
        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink link : links) docIds.add(link.ContentDocumentId);
        
        return [
            SELECT Id, Title, FileExtension, ContentDocumentId, ContentSize, Tax_Proof_Category__c, CreatedDate 
            FROM ContentVersion 
            WHERE ContentDocumentId IN :docIds AND IsLatest = true
            ORDER BY CreatedDate DESC
        ];
    }

    @AuraEnabled(cacheable=false)
    public static List<ProofFileWrapper> getCategorizedProofs(Id declarationId) {
        List<ProofFileWrapper> result = new List<ProofFileWrapper>();
        for (ContentVersion cv : getProofs(declarationId)) {
            result.add(toProofWrapper(cv));
        }
        return result;
    }

    private static ProofFileWrapper toProofWrapper(ContentVersion cv) {
        ProofFileWrapper p = new ProofFileWrapper();
        p.documentId = cv.ContentDocumentId;
        p.versionId = cv.Id;
        p.title = cv.Title;
        p.fileExtension = cv.FileExtension;
        p.contentSize = cv.ContentSize;
        p.category = String.isNotBlank(cv.Tax_Proof_Category__c) ? cv.Tax_Proof_Category__c : 'GENERAL';
        p.downloadUrl = '/sfc/servlet.shepherd/document/download/' + cv.ContentDocumentId;
        return p;
    }

    private static Tax_Declaration__c assertDeclarationEditableByEmployee(Id declarationId) {
        if (declarationId == null) throw new AuraHandledException('Declaration ID is required.');
        Tax_Declaration__c td = [
            SELECT Id, Employee__c, Financial_Year__c, Status__c, Admin_Override_Unlocked__c
            FROM Tax_Declaration__c
            WHERE Id = :declarationId
            LIMIT 1
        ];
        if (td.Status__c == 'Approved') {
            throw new AuraHandledException('Approved declarations cannot be modified.');
        }
        CutoffPolicyWrapper cp = getCutoffPolicy(td.Financial_Year__c);
        if (cp.isCutoffPassed && td.Admin_Override_Unlocked__c != true) {
            throw new AuraHandledException('Proof submission deadline (' + cp.cutoffDate.format() + ') has passed.');
        }
        return td;
    }

    @AuraEnabled
    public static Map<String, Object> tagAndLinkProofs(Id declarationId, String categoryKey, List<Id> contentDocumentIds) {
        Tax_Declaration__c td = assertDeclarationEditableByEmployee(declarationId);
        if (contentDocumentIds == null || contentDocumentIds.isEmpty()) {
            return new Map<String, Object>{
                'proofs' => getCategorizedProofs(declarationId),
                'skippedDuplicates' => 0
            };
        }

        String cat = String.isNotBlank(categoryKey) ? categoryKey.trim() : 'GENERAL';

        // Gather existing titles under same category to block duplicate uploads
        Set<Id> newDocSet = new Set<Id>(contentDocumentIds);
        Set<String> existingKeys = new Set<String>();
        for (ContentVersion ex : getProofs(declarationId)) {
            if (!newDocSet.contains(ex.ContentDocumentId)) {
                String exCat = String.isNotBlank(ex.Tax_Proof_Category__c) ? ex.Tax_Proof_Category__c : 'GENERAL';
                existingKeys.add((exCat + '|' + (ex.Title != null ? ex.Title.toLowerCase() : '')).trim());
            }
        }

        List<ContentVersion> uploadedVersions = [
            SELECT Id, ContentDocumentId, Title, Tax_Proof_Category__c
            FROM ContentVersion
            WHERE ContentDocumentId IN :newDocSet AND IsLatest = true
            ORDER BY CreatedDate ASC, Id ASC
        ];

        List<ContentVersion> toTag = new List<ContentVersion>();
        Set<Id> duplicateDocIds = new Set<Id>();
        Set<Id> uniqueNewDocIds = new Set<Id>();

        for (ContentVersion cv : uploadedVersions) {
            String key = (cat + '|' + (cv.Title != null ? cv.Title.toLowerCase() : '')).trim();
            if (existingKeys.contains(key)) {
                duplicateDocIds.add(cv.ContentDocumentId);
            } else {
                existingKeys.add(key);
                cv.Tax_Proof_Category__c = cat;
                toTag.add(cv);
                uniqueNewDocIds.add(cv.ContentDocumentId);
            }
        }

        if (!toTag.isEmpty()) {
            update toTag;
        }
        if (!duplicateDocIds.isEmpty()) {
            delete [SELECT Id FROM ContentDocument WHERE Id IN :duplicateDocIds];
        }

        // Also link unique uploaded documents to the Employee Contact record for single-source storage
        Id contactId = resolveEmployeeContactId(td.Employee__c);
        if (contactId != null && !uniqueNewDocIds.isEmpty()) {
            Set<Id> alreadyLinkedOnContact = new Set<Id>();
            for (ContentDocumentLink cdl : [
                SELECT ContentDocumentId FROM ContentDocumentLink
                WHERE LinkedEntityId = :contactId AND ContentDocumentId IN :uniqueNewDocIds
            ]) {
                alreadyLinkedOnContact.add(cdl.ContentDocumentId);
            }
            List<ContentDocumentLink> contactLinks = new List<ContentDocumentLink>();
            for (Id docId : uniqueNewDocIds) {
                if (!alreadyLinkedOnContact.contains(docId)) {
                    contactLinks.add(new ContentDocumentLink(
                        LinkedEntityId = contactId,
                        ContentDocumentId = docId,
                        ShareType = 'V',
                        Visibility = 'AllUsers'
                    ));
                }
            }
            if (!contactLinks.isEmpty()) {
                insert contactLinks;
            }
        }

        return new Map<String, Object>{
            'proofs' => getCategorizedProofs(declarationId),
            'skippedDuplicates' => duplicateDocIds.size()
        };
    }

    @AuraEnabled(cacheable=false)
    public static List<ProofFileWrapper> getEmployeeReusableDocuments(Id declarationId) {
        Id contactId = resolveEmployeeContactId(UserInfo.getUserId());
        if (contactId == null) return new List<ProofFileWrapper>();

        Set<Id> alreadyOnDeclaration = new Set<Id>();
        if (declarationId != null) {
            for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :declarationId]) {
                alreadyOnDeclaration.add(l.ContentDocumentId);
            }
        }

        Set<Id> contactDocIds = new Set<Id>();
        for (ContentDocumentLink cdl : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :contactId]) {
            if (!alreadyOnDeclaration.contains(cdl.ContentDocumentId)) {
                contactDocIds.add(cdl.ContentDocumentId);
            }
        }
        if (contactDocIds.isEmpty()) return new List<ProofFileWrapper>();

        List<ProofFileWrapper> result = new List<ProofFileWrapper>();
        for (ContentVersion cv : [
            SELECT Id, Title, FileExtension, ContentDocumentId, ContentSize, Tax_Proof_Category__c
            FROM ContentVersion
            WHERE ContentDocumentId IN :contactDocIds AND IsLatest = true
            ORDER BY CreatedDate DESC
            LIMIT 30
        ]) {
            result.add(toProofWrapper(cv));
        }
        return result;
    }

    @AuraEnabled
    public static List<ProofFileWrapper> linkExistingContactDocument(Id declarationId, Id contentDocumentId, String categoryKey) {
        assertDeclarationEditableByEmployee(declarationId);
        if (contentDocumentId == null) throw new AuraHandledException('Document ID is required.');

        List<ContentDocumentLink> existing = [
            SELECT Id FROM ContentDocumentLink
            WHERE LinkedEntityId = :declarationId AND ContentDocumentId = :contentDocumentId
            LIMIT 1
        ];
        if (existing.isEmpty()) {
            insert new ContentDocumentLink(
                LinkedEntityId = declarationId,
                ContentDocumentId = contentDocumentId,
                ShareType = 'V',
                Visibility = 'AllUsers'
            );
        }

        List<ContentVersion> cvs = [
            SELECT Id, Tax_Proof_Category__c
            FROM ContentVersion
            WHERE ContentDocumentId = :contentDocumentId AND IsLatest = true
            LIMIT 1
        ];
        if (!cvs.isEmpty()) {
            cvs[0].Tax_Proof_Category__c = String.isNotBlank(categoryKey) ? categoryKey.trim() : 'GENERAL';
            update cvs[0];
        }
        return getCategorizedProofs(declarationId);
    }

    @AuraEnabled
    public static List<ProofFileWrapper> removeProofLink(Id declarationId, Id contentDocumentId) {
        assertDeclarationEditableByEmployee(declarationId);
        if (contentDocumentId == null) return getCategorizedProofs(declarationId);

        List<ContentDocumentLink> links = [
            SELECT Id FROM ContentDocumentLink
            WHERE LinkedEntityId = :declarationId AND ContentDocumentId = :contentDocumentId
        ];
        if (!links.isEmpty()) {
            delete links;
        }
        return getCategorizedProofs(declarationId);
    }

    // ==========================================
    // Admin Review & Approval Operations
    // ==========================================

    @AuraEnabled(cacheable=true)
    public static DeclarationSummaryMetrics getDeclarationSummaryMetrics(String financialYear) {
        PayrollSecurityUtil.assertPayrollAdmin();
        financialYear = normalizeFinancialYear(financialYear);
        
        DeclarationSummaryMetrics metrics = new DeclarationSummaryMetrics();
        metrics.totalCount = 0;
        metrics.pendingCount = 0;
        metrics.approvedCount = 0;
        metrics.rejectedCount = 0;
        metrics.draftCount = 0;
        metrics.total80CClaimed = 0;
        metrics.total80DClaimed = 0;

        List<Tax_Declaration__c> declarations = [
            SELECT Id, Status__c, Section_80C_Total__c, Section_80D_Total__c
            FROM Tax_Declaration__c
            WHERE Financial_Year__c = :financialYear
        ];

        for (Tax_Declaration__c td : declarations) {
            metrics.totalCount++;
            if (td.Status__c == 'Submitted') metrics.pendingCount++;
            else if (td.Status__c == 'Approved') metrics.approvedCount++;
            else if (td.Status__c == 'Rejected') metrics.rejectedCount++;
            else metrics.draftCount++;

            if (td.Section_80C_Total__c != null) metrics.total80CClaimed += td.Section_80C_Total__c;
            if (td.Section_80D_Total__c != null) metrics.total80DClaimed += td.Section_80D_Total__c;
        }

        return metrics;
    }

    @AuraEnabled(cacheable=true)
    public static List<AdminDeclarationWrapper> getDeclarationsForAdmin(String financialYear, String statusFilter, String searchKey) {
        PayrollSecurityUtil.assertPayrollAdmin();
        financialYear = normalizeFinancialYear(financialYear);
        
        String query = 'SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Email, Employee__r.ContactId, ' +
                       'Employee__r.Contact.Employee_Id__c, Employee__r.Contact.User_Department__c, ' +
                       'Employee__r.Contact.User_Designation__c, Financial_Year__c, Status__c, Tax_Regime__c, ' +
                       'Section_80C_Total__c, ELSS__c, PPF__c, LIC__c, Other_80C_Investments__c, ' +
                       'Section_80D_Total__c, Mediclaim_Self__c, Mediclaim_Parents__c, ' +
                       'NPS_80CCD_1B__c, Rent_Paid_Annual__c, Home_Loan_Interest__c, ' +
                       'Reviewer_Comments__c, Reviewed_By__r.Name, Reviewed_Date__c, ' +
                       'Admin_Adjusted__c, Admin_Override_Unlocked__c, Original_Claimed_Snapshot__c, LastModifiedDate ' +
                       'FROM Tax_Declaration__c ' +
                       'WHERE Financial_Year__c = :financialYear ';

        if (String.isNotBlank(statusFilter) && statusFilter != 'All') {
            query += 'AND Status__c = :statusFilter ';
        }

        if (String.isNotBlank(searchKey)) {
            String term = '%' + searchKey.trim() + '%';
            query += 'AND (Employee__r.Name LIKE :term OR Employee__r.Contact.Employee_Id__c LIKE :term OR Employee__r.Contact.User_Department__c LIKE :term) ';
        }

        query += 'ORDER BY LastModifiedDate DESC LIMIT 200';

        List<Tax_Declaration__c> rawList = Database.query(query);
        if (rawList.isEmpty()) return new List<AdminDeclarationWrapper>();

        Set<Id> decIds = new Set<Id>();
        for (Tax_Declaration__c td : rawList) decIds.add(td.Id);

        // Fetch Proof counts in batch
        Map<Id, Integer> proofCountMap = new Map<Id, Integer>();
        for (AggregateResult ar : [
            SELECT LinkedEntityId decId, COUNT(Id) cnt 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId IN :decIds 
            GROUP BY LinkedEntityId
        ]) {
            proofCountMap.put((Id)ar.get('decId'), (Integer)ar.get('cnt'));
        }

        List<AdminDeclarationWrapper> wrappers = new List<AdminDeclarationWrapper>();
        for (Tax_Declaration__c td : rawList) {
            AdminDeclarationWrapper w = new AdminDeclarationWrapper();
            w.id = td.Id;
            w.declaration = td;
            w.employeeName = td.Employee__r != null ? td.Employee__r.Name : 'Unknown';
            w.employeeEmail = td.Employee__r != null ? td.Employee__r.Email : '';
            w.employeeId = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.Employee_Id__c : '-';
            w.department = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.User_Department__c : '-';
            w.designation = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.User_Designation__c : '-';
            w.financialYear = td.Financial_Year__c;
            w.taxRegime = td.Tax_Regime__c != null ? td.Tax_Regime__c : 'New Regime';
            w.status = td.Status__c != null ? td.Status__c : 'Draft';
            
            // Badge styles
            if (w.status == 'Approved') w.statusBadgeClass = 'slds-badge slds-theme_success';
            else if (w.status == 'Rejected') w.statusBadgeClass = 'slds-badge slds-theme_error';
            else if (w.status == 'Submitted') w.statusBadgeClass = 'slds-badge slds-theme_warning';
            else w.statusBadgeClass = 'slds-badge';

            w.sec80CTotal = td.Section_80C_Total__c != null ? td.Section_80C_Total__c : 0;
            w.sec80DTotal = td.Section_80D_Total__c != null ? td.Section_80D_Total__c : 0;
            
            Decimal nps = td.NPS_80CCD_1B__c != null ? td.NPS_80CCD_1B__c : 0;
            Decimal rent = td.Rent_Paid_Annual__c != null ? td.Rent_Paid_Annual__c : 0;
            Decimal home = td.Home_Loan_Interest__c != null ? td.Home_Loan_Interest__c : 0;
            w.otherExemptionsTotal = nps + rent + home;

            w.proofCount = proofCountMap.containsKey(td.Id) ? proofCountMap.get(td.Id) : 0;
            w.reviewerComments = td.Reviewer_Comments__c;
            w.reviewedByName = td.Reviewed_By__r != null ? td.Reviewed_By__r.Name : '';
            w.reviewedDate = td.Reviewed_Date__c;
            w.lastModifiedDate = td.LastModifiedDate;
            w.adminAdjusted = td.Admin_Adjusted__c == true;
            w.adminOverrideUnlocked = td.Admin_Override_Unlocked__c == true;

            wrappers.add(w);
        }

        return wrappers;
    }

    @AuraEnabled
    public static DeclarationDetailWrapper getDeclarationDetails(Id declarationId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (declarationId == null) return null;

        Tax_Declaration__c td = [
            SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Email,
                   Employee__r.Contact.Employee_Id__c, Employee__r.Contact.User_Department__c,
                   Employee__r.Contact.User_Designation__c, Financial_Year__c, Status__c, Tax_Regime__c,
                   ELSS__c, PPF__c, LIC__c, Other_80C_Investments__c, Section_80C_Total__c,
                   Mediclaim_Self__c, Mediclaim_Parents__c, Section_80D_Total__c,
                   NPS_80CCD_1B__c, Rent_Paid_Annual__c, Landlord_PAN__c, Home_Loan_Interest__c,
                   Reviewer_Comments__c, Reviewed_By__r.Name, Reviewed_Date__c,
                   Admin_Adjusted__c, Admin_Override_Unlocked__c, Original_Claimed_Snapshot__c,
                   CreatedDate, LastModifiedDate
            FROM Tax_Declaration__c
            WHERE Id = :declarationId
            LIMIT 1
        ];

        DeclarationDetailWrapper wrapper = new DeclarationDetailWrapper();
        wrapper.declaration = td;
        wrapper.employeeName = td.Employee__r != null ? td.Employee__r.Name : '';
        wrapper.employeeEmail = td.Employee__r != null ? td.Employee__r.Email : '';
        wrapper.employeeId = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.Employee_Id__c : '-';
        wrapper.department = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.User_Department__c : '-';
        wrapper.designation = (td.Employee__r != null && td.Employee__r.Contact != null) ? td.Employee__r.Contact.User_Designation__c : '-';
        wrapper.reviewerComments = td.Reviewer_Comments__c;
        wrapper.reviewedByName = td.Reviewed_By__r != null ? td.Reviewed_By__r.Name : '';
        wrapper.reviewedDate = td.Reviewed_Date__c;
        wrapper.cutoffPolicy = getCutoffPolicy(td.Financial_Year__c);

        wrapper.proofs = getCategorizedProofs(declarationId);

        return wrapper;
    }

    @AuraEnabled
    public static Boolean toggleEmployeeSubmissionUnlock(Id declarationId, Boolean unlock) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (declarationId == null) throw new AuraHandledException('Declaration ID is required.');
        Tax_Declaration__c td = [SELECT Id, Status__c FROM Tax_Declaration__c WHERE Id = :declarationId LIMIT 1];
        td.Admin_Override_Unlocked__c = (unlock == true);
        if (td.Admin_Override_Unlocked__c && td.Status__c == 'Approved') {
            td.Status__c = 'Submitted';
        }
        update td;
        return td.Admin_Override_Unlocked__c;
    }

    @AuraEnabled
    public static Boolean reviewAndApproveDeclaration(
        Id declarationId,
        String newStatus,
        String comments,
        Decimal elss,
        Decimal ppf,
        Decimal lic,
        Decimal other80C,
        Decimal medSelf,
        Decimal medParents,
        Decimal nps,
        Decimal rentPaid,
        Decimal homeLoanInt
    ) {
        PayrollSecurityUtil.assertPayrollAdmin();
        try {
            if (declarationId == null) throw new AuraHandledException('Declaration ID is required');
            if (newStatus != 'Approved' && newStatus != 'Rejected' && newStatus != 'Draft' && newStatus != 'Submitted') {
                throw new AuraHandledException('Invalid status: ' + newStatus);
            }

            Tax_Declaration__c existing = [
                SELECT Id, ELSS__c, PPF__c, LIC__c, Other_80C_Investments__c, Section_80C_Total__c,
                       Mediclaim_Self__c, Mediclaim_Parents__c, Section_80D_Total__c,
                       NPS_80CCD_1B__c, Rent_Paid_Annual__c, Home_Loan_Interest__c,
                       Admin_Adjusted__c, Original_Claimed_Snapshot__c
                FROM Tax_Declaration__c
                WHERE Id = :declarationId
                LIMIT 1
            ];

            Decimal prevOther = existing.Other_80C_Investments__c != null
                ? existing.Other_80C_Investments__c
                : Math.max(0, nz(existing.Section_80C_Total__c) - (nz(existing.ELSS__c) + nz(existing.PPF__c) + nz(existing.LIC__c)));

            Decimal newElss = nz(elss);
            Decimal newPpf = nz(ppf);
            Decimal newLic = nz(lic);
            Decimal newOther80c = nz(other80C);
            Decimal newMedSelf = nz(medSelf);
            Decimal newMedParents = nz(medParents);
            Decimal newNps = nz(nps);
            Decimal newRent = nz(rentPaid);
            Decimal newHome = nz(homeLoanInt);

            Boolean changed = (
                nz(existing.ELSS__c) != newElss ||
                nz(existing.PPF__c) != newPpf ||
                nz(existing.LIC__c) != newLic ||
                prevOther != newOther80c ||
                nz(existing.Mediclaim_Self__c) != newMedSelf ||
                nz(existing.Mediclaim_Parents__c) != newMedParents ||
                nz(existing.NPS_80CCD_1B__c) != newNps ||
                nz(existing.Rent_Paid_Annual__c) != newRent ||
                nz(existing.Home_Loan_Interest__c) != newHome
            );

            if (changed && String.isBlank(existing.Original_Claimed_Snapshot__c)) {
                existing.Original_Claimed_Snapshot__c =
                    'Original Employee Claim — ELSS: ₹' + nz(existing.ELSS__c).setScale(0) +
                    ', PPF: ₹' + nz(existing.PPF__c).setScale(0) +
                    ', LIC: ₹' + nz(existing.LIC__c).setScale(0) +
                    ', Other 80C: ₹' + prevOther.setScale(0) +
                    ', 80D Self: ₹' + nz(existing.Mediclaim_Self__c).setScale(0) +
                    ', 80D Parents: ₹' + nz(existing.Mediclaim_Parents__c).setScale(0) +
                    ', NPS: ₹' + nz(existing.NPS_80CCD_1B__c).setScale(0) +
                    ', Rent: ₹' + nz(existing.Rent_Paid_Annual__c).setScale(0) +
                    ', Home Loan Int: ₹' + nz(existing.Home_Loan_Interest__c).setScale(0);
            }
            if (changed) {
                existing.Admin_Adjusted__c = true;
            }

            existing.ELSS__c = newElss;
            existing.PPF__c = newPpf;
            existing.LIC__c = newLic;
            existing.Other_80C_Investments__c = newOther80c;
            existing.Section_80C_Total__c = newElss + newPpf + newLic + newOther80c;
            existing.Mediclaim_Self__c = newMedSelf;
            existing.Mediclaim_Parents__c = newMedParents;
            existing.Section_80D_Total__c = newMedSelf + newMedParents;
            existing.NPS_80CCD_1B__c = newNps;
            existing.Rent_Paid_Annual__c = newRent;
            existing.Home_Loan_Interest__c = newHome;
            existing.Status__c = newStatus;
            existing.Reviewer_Comments__c = comments;
            existing.Reviewed_By__c = UserInfo.getUserId();
            existing.Reviewed_Date__c = System.now();
            if (newStatus == 'Approved') {
                existing.Admin_Override_Unlocked__c = false;
            }

            update existing;
            return true;
        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw new AuraHandledException('Error saving reviewed declaration: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Boolean updateDeclarationStatus(Id declarationId, String newStatus, String comments) {
        PayrollSecurityUtil.assertPayrollAdmin();
        try {
            if (declarationId == null) throw new AuraHandledException('Declaration ID is required');
            if (newStatus != 'Approved' && newStatus != 'Rejected' && newStatus != 'Draft' && newStatus != 'Submitted') {
                throw new AuraHandledException('Invalid status: ' + newStatus);
            }

            Tax_Declaration__c td = new Tax_Declaration__c(
                Id = declarationId,
                Status__c = newStatus,
                Reviewer_Comments__c = comments,
                Reviewed_By__c = UserInfo.getUserId(),
                Reviewed_Date__c = System.now()
            );
            update td;
            return true;
        } catch (Exception e) {
            throw new AuraHandledException('Error updating status: ' + e.getMessage());
        }
    }
}
