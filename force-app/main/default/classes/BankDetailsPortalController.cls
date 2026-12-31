/**
 * @description Controller managing Employee Self-Service Bank Account updates (e.g. Onboarding Personal
 * Account -> Corporate HDFC Salary Account) and HR/Payroll Admin verification & Primary Activation.
 * Enforces strict UserInfo/Contact isolation under Private Bank_Details__c OWD.
 */
public without sharing class BankDetailsPortalController {

    public class BankRow {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public Id employeeId { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public String employeeCode { get; set; }
        @AuraEnabled public String department { get; set; }
        @AuraEnabled public String bankName { get; set; }
        @AuraEnabled public String branchName { get; set; }
        @AuraEnabled public String accountHolderName { get; set; }
        @AuraEnabled public String accountNumber { get; set; }
        @AuraEnabled public String maskedAccountNumber { get; set; }
        @AuraEnabled public String ifscCode { get; set; }
        @AuraEnabled public String accountType { get; set; }
        @AuraEnabled public Boolean primaryAccount { get; set; }
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public String remarks { get; set; }
        @AuraEnabled public Datetime lastModifiedDate { get; set; }
        @AuraEnabled public List<ProofFileDto> proofFiles { get; set; }
    }

    public class ProofFileDto {
        @AuraEnabled public Id contentDocumentId { get; set; }
        @AuraEnabled public String title { get; set; }
        @AuraEnabled public String fileExtension { get; set; }
        @AuraEnabled public String previewUrl { get; set; }
    }

    public class ProofFileContent {
        @AuraEnabled public Id contentDocumentId { get; set; }
        @AuraEnabled public String title { get; set; }
        @AuraEnabled public String fileName { get; set; }
        @AuraEnabled public String fileExtension { get; set; }
        @AuraEnabled public String mimeType { get; set; }
        @AuraEnabled public Boolean isImage { get; set; }
        @AuraEnabled public Boolean isPdf { get; set; }
        @AuraEnabled public String base64Data { get; set; }
    }

    public class EmployeeBankWorkspace {
        @AuraEnabled public Id contactId { get; set; }
        @AuraEnabled public String employeeName { get; set; }
        @AuraEnabled public BankRow activeAccount { get; set; }
        @AuraEnabled public Boolean hasPendingRequest { get; set; }
        @AuraEnabled public List<BankRow> history { get; set; }
        @AuraEnabled public List<String> accountTypeOptions { get; set; }
    }

    public class AdminBankWorkspace {
        @AuraEnabled public Integer pendingCount { get; set; }
        @AuraEnabled public Integer activeCount { get; set; }
        @AuraEnabled public Integer totalCount { get; set; }
        @AuraEnabled public List<BankRow> records { get; set; }
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Employee Self-Service Methods (Strictly scoped via UserInfo.getUserId())
    // ──────────────────────────────────────────────────────────────────────────

    @AuraEnabled(cacheable=false)
    public static EmployeeBankWorkspace getMyBankWorkspace() {
        EmployeeBankWorkspace ws = new EmployeeBankWorkspace();
        ws.hasPendingRequest = false;
        ws.history = new List<BankRow>();
        ws.accountTypeOptions = getAccountTypeOptions();

        Contact emp = PayrollSecurityUtil.resolveCurrentEmployeeContact();
        if (emp == null) {
            return ws;
        }
        ws.contactId = emp.Id;
        ws.employeeName = emp.Name;

        List<Bank_Details__c> myBanks = [
            SELECT Id, Contact__c, Contact__r.Name, Contact__r.Employee_Id__c, Contact__r.User_Department__c,
                   Bank_Name__c, Branch_Name__c, Account_Holder_Name__c, Account_Number__c,
                   IFSC_Code__c, Account_Type__c, Primary_Account__c, Status__c, Remarks__c, LastModifiedDate
            FROM Bank_Details__c
            WHERE Contact__c = :emp.Id
            ORDER BY Primary_Account__c DESC, LastModifiedDate DESC
        ];

        Map<Id, List<ProofFileDto>> filesByBankId = loadProofFiles(myBanks);
        for (Bank_Details__c bd : myBanks) {
            BankRow row = mapRow(bd, false, filesByBankId.get(bd.Id));
            ws.history.add(row);
            if (bd.Status__c == 'Pending Verification') {
                ws.hasPendingRequest = true;
            }
            if (ws.activeAccount == null && bd.Status__c == 'Active') {
                ws.activeAccount = row;
            }
        }
        if (ws.activeAccount != null) {
            for (BankRow r : ws.history) {
                if (r.status == 'Active' && r.primaryAccount == true) {
                    ws.activeAccount = r;
                    break;
                }
            }
        }
        return ws;
    }

    @AuraEnabled
    public static Id submitBankChangeRequest(
        String bankName,
        String branchName,
        String accountHolderName,
        String accountNumber,
        String ifscCode,
        String accountType,
        String remarks,
        List<Id> proofDocumentIds,
        String proofFileName,
        String proofBase64
    ) {
        Contact emp = PayrollSecurityUtil.resolveCurrentEmployeeContact();
        if (emp == null) {
            throw new AuraHandledException('Unable to identify your employee profile. Please contact HR.');
        }

        if (String.isBlank(bankName) || String.isBlank(accountHolderName) || String.isBlank(accountNumber) || String.isBlank(ifscCode)) {
            throw new AuraHandledException('Bank Name, Account Holder Name, Account Number, and IFSC Code are required.');
        }

        String cleanAcct = accountNumber.trim().replaceAll('\\s+', '');
        String cleanIfsc = ifscCode.trim().toUpperCase();
        if (cleanAcct.length() < 6) {
            throw new AuraHandledException('Please enter a valid Bank Account Number (minimum 6 characters).');
        }
        if (!Pattern.matches('^[A-Z]{4}0[A-Z0-9]{6}$', cleanIfsc)) {
            throw new AuraHandledException('Invalid IFSC Code format (expected 11 characters, e.g., HDFC0001234).');
        }

        List<Bank_Details__c> existingPending = [
            SELECT Id
            FROM Bank_Details__c
            WHERE Contact__c = :emp.Id AND Status__c = 'Pending Verification'
            LIMIT 1
        ];
        if (!existingPending.isEmpty()) {
            throw new AuraHandledException('You already have a Pending Verification bank update request. Please wait for HR approval or cancel the pending request first.');
        }

        Bank_Details__c newBank = new Bank_Details__c(
            Contact__c = emp.Id,
            Bank_Name__c = bankName.trim(),
            Branch_Name__c = String.isNotBlank(branchName) ? branchName.trim() : '',
            Account_Holder_Name__c = accountHolderName.trim(),
            Account_Number__c = cleanAcct,
            IFSC_Code__c = cleanIfsc,
            Account_Type__c = String.isNotBlank(accountType) ? accountType.trim() : 'Savings',
            Primary_Account__c = false,
            Status__c = 'Pending Verification',
            Remarks__c = String.isNotBlank(remarks) ? remarks.trim() : 'Employee self-service salary account update'
        );
        insert newBank;

        if (proofDocumentIds != null && !proofDocumentIds.isEmpty()) {
            Id uid = UserInfo.getUserId();
            List<ContentDocumentLink> toLink = new List<ContentDocumentLink>();
            for (ContentDocument doc : [
                SELECT Id
                FROM ContentDocument
                WHERE Id IN :proofDocumentIds AND OwnerId = :uid
            ]) {
                toLink.add(new ContentDocumentLink(
                    LinkedEntityId = newBank.Id,
                    ContentDocumentId = doc.Id,
                    ShareType = 'V',
                    Visibility = 'AllUsers'
                ));
            }
            if (!toLink.isEmpty()) {
                insert toLink;
            }
        }
        attachProofFile(newBank.Id, proofFileName, proofBase64);
        return newBank.Id;
    }

    @AuraEnabled
    public static Id updateMyPendingBankRequest(
        Id bankId,
        String bankName,
        String branchName,
        String accountHolderName,
        String accountNumber,
        String ifscCode,
        String accountType,
        String remarks,
        String proofFileName,
        String proofBase64
    ) {
        if (bankId == null) {
            throw new AuraHandledException('Bank record ID is required.');
        }
        Contact emp = PayrollSecurityUtil.resolveCurrentEmployeeContact();
        if (emp == null) {
            throw new AuraHandledException('Unable to identify your employee profile. Please contact HR.');
        }

        List<Bank_Details__c> recs = [
            SELECT Id, Contact__c, Status__c, Account_Number__c
            FROM Bank_Details__c
            WHERE Id = :bankId AND Contact__c = :emp.Id
            LIMIT 1
        ];
        if (recs.isEmpty()) {
            throw new AuraHandledException('Access Denied: Bank request not found for your profile.');
        }
        Bank_Details__c existing = recs[0];
        if (existing.Status__c != 'Pending Verification') {
            throw new AuraHandledException('Only Pending Verification requests can be edited. Approved or closed records cannot be modified.');
        }

        if (String.isBlank(bankName) || String.isBlank(accountHolderName) || String.isBlank(ifscCode)) {
            throw new AuraHandledException('Bank Name, Account Holder Name, and IFSC Code are required.');
        }

        String cleanIfsc = ifscCode.trim().toUpperCase();
        if (!Pattern.matches('^[A-Z]{4}0[A-Z0-9]{6}$', cleanIfsc)) {
            throw new AuraHandledException('Invalid IFSC Code format (expected 11 characters, e.g., HDFC0001234).');
        }

        // Preserve existing account number when left blank (prevents exposing unmasked number to portal UI)
        if (String.isNotBlank(accountNumber)) {
            String cleanAcct = accountNumber.trim().replaceAll('\\s+', '');
            if (cleanAcct.length() < 6) {
                throw new AuraHandledException('Please enter a valid Bank Account Number (minimum 6 characters).');
            }
            existing.Account_Number__c = cleanAcct;
        }

        existing.Bank_Name__c = bankName.trim();
        existing.Branch_Name__c = String.isNotBlank(branchName) ? branchName.trim() : '';
        existing.Account_Holder_Name__c = accountHolderName.trim();
        existing.IFSC_Code__c = cleanIfsc;
        existing.Account_Type__c = String.isNotBlank(accountType) ? accountType.trim() : 'Savings';
        if (remarks != null) {
            existing.Remarks__c = String.isNotBlank(remarks) ? remarks.trim() : existing.Remarks__c;
        }
        update existing;

        attachProofFile(existing.Id, proofFileName, proofBase64);
        return existing.Id;
    }

    private static void attachProofFile(Id bankId, String proofFileName, String proofBase64) {
        if (bankId == null || String.isBlank(proofBase64) || String.isBlank(proofFileName)) {
            return;
        }
        Id netId = Network.getNetworkId();
        if (netId == null && UserInfo.getUserType() != 'Standard') {
            List<NetworkMember> members = [
                SELECT NetworkId
                FROM NetworkMember
                WHERE MemberId = :UserInfo.getUserId()
                LIMIT 1
            ];
            if (!members.isEmpty()) {
                netId = members[0].NetworkId;
            }
        }
        ContentVersion cv = new ContentVersion(
            Title = proofFileName.trim(),
            PathOnClient = proofFileName.trim(),
            VersionData = EncodingUtil.base64Decode(proofBase64),
            IsMajorVersion = true
        );
        if (netId != null) {
            cv.NetworkId = netId;
        }
        insert cv;
        cv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1];
        insert new ContentDocumentLink(
            ContentDocumentId = cv.ContentDocumentId,
            LinkedEntityId = bankId,
            ShareType = 'V',
            Visibility = 'AllUsers'
        );
    }

    @AuraEnabled
    public static Boolean cancelMyPendingBankRequest(Id bankId) {
        if (bankId == null) {
            throw new AuraHandledException('Bank record ID is required.');
        }
        Contact emp = PayrollSecurityUtil.resolveCurrentEmployeeContact();
        if (emp == null) {
            throw new AuraHandledException('Access Denied: Unable to verify employee profile.');
        }

        List<Bank_Details__c> recs = [
            SELECT Id, Status__c, Contact__c
            FROM Bank_Details__c
            WHERE Id = :bankId AND Contact__c = :emp.Id AND Status__c = 'Pending Verification'
            LIMIT 1
        ];
        if (recs.isEmpty()) {
            throw new AuraHandledException('Only your own Pending Verification requests can be cancelled.');
        }
        delete recs[0];
        return true;
    }

    @AuraEnabled(cacheable=false)
    public static ProofFileContent getBankProofPreview(Id bankId, Id contentDocumentId) {
        if (bankId == null || contentDocumentId == null) {
            throw new AuraHandledException('Bank record ID and document ID are required.');
        }

        List<Bank_Details__c> banks = [
            SELECT Id, Contact__c
            FROM Bank_Details__c
            WHERE Id = :bankId
            LIMIT 1
        ];
        if (banks.isEmpty()) {
            throw new AuraHandledException('Bank record not found.');
        }

        Boolean isAdmin = PayrollSecurityUtil.isPayrollAdmin();
        if (!isAdmin) {
            Contact emp = PayrollSecurityUtil.resolveCurrentEmployeeContact();
            if (emp == null || banks[0].Contact__c != emp.Id) {
                throw new AuraHandledException('Access Denied: You can only view proofs attached to your own bank records.');
            }
        }

        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :bankId AND ContentDocumentId = :contentDocumentId
            LIMIT 1
        ];
        if (links.isEmpty()) {
            throw new AuraHandledException('Proof document is not linked to this bank record.');
        }

        List<ContentVersion> cvs = [
            SELECT Title, FileExtension, VersionData
            FROM ContentVersion
            WHERE ContentDocumentId = :contentDocumentId AND IsLatest = true
            LIMIT 1
        ];
        if (cvs.isEmpty()) {
            throw new AuraHandledException('Proof document version not found.');
        }

        ContentVersion cv = cvs[0];
        String ext = String.isNotBlank(cv.FileExtension) ? cv.FileExtension.trim().toLowerCase() : '';
        ProofFileContent out = new ProofFileContent();
        out.contentDocumentId = contentDocumentId;
        out.title = String.isNotBlank(cv.Title) ? cv.Title : 'Proof Document';
        out.fileExtension = ext;
        out.fileName = (String.isNotBlank(ext) && !out.title.toLowerCase().endsWith('.' + ext))
            ? out.title + '.' + ext
            : out.title;
        if (ext == 'jpg' || ext == 'jpeg') {
            out.mimeType = 'image/jpeg';
            out.isImage = true;
            out.isPdf = false;
        } else if (ext == 'png') {
            out.mimeType = 'image/png';
            out.isImage = true;
            out.isPdf = false;
        } else if (ext == 'gif') {
            out.mimeType = 'image/gif';
            out.isImage = true;
            out.isPdf = false;
        } else if (ext == 'webp') {
            out.mimeType = 'image/webp';
            out.isImage = true;
            out.isPdf = false;
        } else if (ext == 'pdf') {
            out.mimeType = 'application/pdf';
            out.isImage = false;
            out.isPdf = true;
        } else {
            out.mimeType = 'application/octet-stream';
            out.isImage = false;
            out.isPdf = false;
        }
        out.base64Data = EncodingUtil.base64Encode(cv.VersionData);
        return out;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // HR / Payroll Admin Approval Methods (Strictly guarded by PayrollSecurityUtil)
    // ──────────────────────────────────────────────────────────────────────────

    @AuraEnabled(cacheable=false)
    public static AdminBankWorkspace getAdminBankWorkspace(String statusFilter, String searchKey) {
        PayrollSecurityUtil.assertPayrollAdmin();

        AdminBankWorkspace ws = new AdminBankWorkspace();
        ws.pendingCount = 0;
        ws.activeCount = 0;
        ws.totalCount = 0;
        ws.records = new List<BankRow>();

        List<Bank_Details__c> allRows = [
            SELECT Id, Contact__c, Contact__r.Name, Contact__r.Employee_Id__c, Contact__r.User_Department__c,
                   Bank_Name__c, Branch_Name__c, Account_Holder_Name__c, Account_Number__c,
                   IFSC_Code__c, Account_Type__c, Primary_Account__c, Status__c, Remarks__c, LastModifiedDate
            FROM Bank_Details__c
            WHERE Contact__c != null
            ORDER BY LastModifiedDate DESC
            LIMIT 500
        ];

        List<Bank_Details__c> filtered = new List<Bank_Details__c>();
        String term = String.isNotBlank(searchKey) ? searchKey.trim().toLowerCase() : '';
        String st = String.isNotBlank(statusFilter) ? statusFilter.trim() : 'Pending Verification';

        for (Bank_Details__c bd : allRows) {
            ws.totalCount++;
            if (bd.Status__c == 'Pending Verification') ws.pendingCount++;
            if (bd.Status__c == 'Active' && bd.Primary_Account__c == true) ws.activeCount++;

            if (st != 'ALL' && bd.Status__c != st) {
                continue;
            }
            if (String.isNotBlank(term)) {
                String haystack = (
                    (bd.Contact__r != null ? String.valueOf(bd.Contact__r.Name) + ' ' + String.valueOf(bd.Contact__r.Employee_Id__c) : '') + ' ' +
                    String.valueOf(bd.Bank_Name__c) + ' ' + String.valueOf(bd.IFSC_Code__c)
                ).toLowerCase();
                if (!haystack.contains(term)) {
                    continue;
                }
            }
            filtered.add(bd);
        }

        Map<Id, List<ProofFileDto>> filesByBankId = loadProofFiles(filtered);
        for (Bank_Details__c bd : filtered) {
            ws.records.add(mapRow(bd, true, filesByBankId.get(bd.Id)));
        }
        return ws;
    }

    @AuraEnabled
    public static Boolean approveAndActivateBankAccount(Id bankId, String adminRemarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (bankId == null) {
            throw new AuraHandledException('Bank record ID is required.');
        }

        List<Bank_Details__c> targets = [
            SELECT Id, Contact__c, Status__c, Primary_Account__c, Remarks__c
            FROM Bank_Details__c
            WHERE Id = :bankId
            LIMIT 1
        ];
        if (targets.isEmpty()) {
            throw new AuraHandledException('Bank record not found.');
        }

        Bank_Details__c target = targets[0];
        if (target.Contact__c == null) {
            throw new AuraHandledException('Bank record must be linked to an Employee Contact before activation.');
        }

        List<Bank_Details__c> toUpdate = new List<Bank_Details__c>();
        for (Bank_Details__c other : [
            SELECT Id, Status__c, Primary_Account__c
            FROM Bank_Details__c
            WHERE Contact__c = :target.Contact__c
              AND Id != :target.Id
              AND (Status__c = 'Active' OR Primary_Account__c = true)
        ]) {
            other.Primary_Account__c = false;
            other.Status__c = 'Inactive';
            toUpdate.add(other);
        }

        target.Status__c = 'Active';
        target.Primary_Account__c = true;
        if (String.isNotBlank(adminRemarks)) {
            target.Remarks__c = adminRemarks.trim();
        } else {
            target.Remarks__c = 'Approved & Activated as Primary Payroll Account by ' + UserInfo.getName();
        }
        toUpdate.add(target);

        update toUpdate;
        return true;
    }

    @AuraEnabled
    public static Boolean rejectBankRequest(Id bankId, String adminRemarks) {
        PayrollSecurityUtil.assertPayrollAdmin();
        if (bankId == null || String.isBlank(adminRemarks)) {
            throw new AuraHandledException('Bank record ID and rejection remarks are required.');
        }

        List<Bank_Details__c> targets = [
            SELECT Id, Status__c, Primary_Account__c, Remarks__c
            FROM Bank_Details__c
            WHERE Id = :bankId
            LIMIT 1
        ];
        if (targets.isEmpty()) {
            throw new AuraHandledException('Bank record not found.');
        }
        Bank_Details__c target = targets[0];
        if (target.Status__c == 'Active' && target.Primary_Account__c == true) {
            throw new AuraHandledException('Cannot reject the currently Active Primary account. Approve another account first.');
        }

        target.Status__c = 'Rejected';
        target.Primary_Account__c = false;
        target.Remarks__c = adminRemarks.trim();
        update target;
        return true;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Helpers
    // ──────────────────────────────────────────────────────────────────────────

    private static List<String> getAccountTypeOptions() {
        List<String> opts = new List<String>();
        for (Schema.PicklistEntry ple : Bank_Details__c.Account_Type__c.getDescribe().getPicklistValues()) {
            if (ple.isActive()) {
                opts.add(ple.getValue());
            }
        }
        return opts;
    }

    private static Map<Id, List<ProofFileDto>> loadProofFiles(List<Bank_Details__c> banks) {
        Map<Id, List<ProofFileDto>> res = new Map<Id, List<ProofFileDto>>();
        if (banks == null || banks.isEmpty()) return res;

        Set<Id> bankIds = new Set<Id>();
        for (Bank_Details__c bd : banks) bankIds.add(bd.Id);

        for (ContentDocumentLink cdl : [
            SELECT LinkedEntityId, ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :bankIds
            ORDER BY SystemModstamp DESC
        ]) {
            if (!res.containsKey(cdl.LinkedEntityId)) {
                res.put(cdl.LinkedEntityId, new List<ProofFileDto>());
            }
            ProofFileDto dto = new ProofFileDto();
            dto.contentDocumentId = cdl.ContentDocumentId;
            dto.title = cdl.ContentDocument != null ? cdl.ContentDocument.Title : 'Proof Document';
            dto.fileExtension = cdl.ContentDocument != null ? cdl.ContentDocument.FileExtension : '';
            dto.previewUrl = '/sfc/servlet.shepherd/document/download/' + cdl.ContentDocumentId;
            res.get(cdl.LinkedEntityId).add(dto);
        }
        return res;
    }

    private static BankRow mapRow(Bank_Details__c bd, Boolean includeFullAccountNumber, List<ProofFileDto> files) {
        BankRow r = new BankRow();
        r.id = bd.Id;
        r.employeeId = bd.Contact__c;
        r.employeeName = bd.Contact__r != null ? bd.Contact__r.Name : '';
        r.employeeCode = bd.Contact__r != null ? bd.Contact__r.Employee_Id__c : '';
        r.department = bd.Contact__r != null ? bd.Contact__r.User_Department__c : '';
        r.bankName = bd.Bank_Name__c;
        r.branchName = bd.Branch_Name__c;
        r.accountHolderName = bd.Account_Holder_Name__c;
        r.maskedAccountNumber = PayrollSecurityUtil.maskAccountNumber(bd.Account_Number__c);
        r.accountNumber = includeFullAccountNumber ? bd.Account_Number__c : r.maskedAccountNumber;
        r.ifscCode = bd.IFSC_Code__c;
        r.accountType = bd.Account_Type__c;
        r.primaryAccount = bd.Primary_Account__c == true;
        r.status = bd.Status__c;
        r.remarks = bd.Remarks__c;
        r.lastModifiedDate = bd.LastModifiedDate;
        r.proofFiles = files != null ? files : new List<ProofFileDto>();
        return r;
    }
}
