public without sharing class ODApprovalController {
public Boolean recordNotFound {get;set;} 

    public Id recordId {get;set;}

    public String recordName {get;set;}
    public String employeeName {get;set;}
    public String employeeInitial {get;set;}

    public String odDate {get;set;}
    public String workLocation {get;set;}
    public String checkInTime {get;set;}
    public String checkOutTime {get;set;}
    public Decimal hoursWorked {get;set;}

    public String attendanceStatus {get;set;}
    public String odReason {get;set;}
    public String odStatus {get;set;}

    public String approvalComments {get;set;}
    public String managerComments {get;set;}

   
    

    public String successMessage {get;set;}
    public String errorMessage {get;set;}
    public Boolean isAuthorizedApprover {get;set;}
    public Boolean isSelfAttempt {get;set;}
    @TestVisible private static Boolean forceGuestModeForTest = false;



    private Employee_Attendance__c attendance;

    public ODApprovalController(){
        recordNotFound = false;
        isAuthorizedApprover = false;
        isSelfAttempt = false;

        recordId = ApexPages.currentPage().getParameters().get('id');

        if(recordId == null){
            recordNotFound = true;
            return;
        }

        try{

            attendance = [
                SELECT Id,
                       Name,
                       Employee_Name__c,
                       Employee_Name__r.Name,
                       Employee_Name__r.ManagerId,
                       Date__c,
                       Work_Location__c,
                       Check_In_Time__c,
                       Check_Out_Time__c,
                       Hours_Worked__c,
                       OD_Reason__c,
                       OD_Approval_Status__c,
                       Approval_Comments__c
                FROM Employee_Attendance__c
                WHERE Id = :recordId
                LIMIT 1
            ];

            // Security 1: Always block self-approval by the submitting employee
            Id currentUserId = UserInfo.getUserId();
            if (currentUserId != null && attendance.Employee_Name__c == currentUserId) {
                isSelfAttempt = true;
                isAuthorizedApprover = false;
                errorMessage = 'You cannot approve or reject your own OD request. Only your Manager or Admin can take action.';
            } else if (UserInfo.getUserType() == 'Guest' || (Test.isRunningTest() && forceGuestModeForTest)) {
                // Security 2: Public Site access MUST present a valid HMAC Manager/Admin signature
                String sigParam = ApexPages.currentPage().getParameters().get('sig');
                String approverParam = ApexPages.currentPage().getParameters().get('approver');
                String empParam = ApexPages.currentPage().getParameters().get('emp');

                if (String.isNotBlank(empParam) && String.isBlank(sigParam)) {
                    isAuthorizedApprover = false;
                    errorMessage = 'Unauthorized approval link. Self-approval or unsigned employee links are disabled.';
                } else {
                    Id parsedApprover = null;
                    if (String.isNotBlank(approverParam)) {
                        try { parsedApprover = Id.valueOf(approverParam); } catch (Exception ignore) {}
                    }
                    if (parsedApprover != null && parsedApprover == attendance.Employee_Name__c) {
                        isAuthorizedApprover = false;
                        isSelfAttempt = true;
                        errorMessage = 'You cannot approve or reject your own OD request.';
                    } else {
                        String expectedSig = NewController.generateODApprovalSignature(attendance.Id, parsedApprover);
                        String expectedMgrSig = NewController.generateODApprovalSignature(attendance.Id, attendance.Employee_Name__r.ManagerId);
                        String expectedFallbackSig = NewController.generateODApprovalSignature(attendance.Id, null);
                        if (String.isNotBlank(sigParam) && (sigParam == expectedSig || sigParam == expectedMgrSig || sigParam == expectedFallbackSig)) {
                            isAuthorizedApprover = true;
                        } else {
                            isAuthorizedApprover = false;
                            errorMessage = 'Invalid or unauthorized OD approval link. Please use the official Manager approval email link.';
                        }
                    }
                }
            } else {
                // Logged-in Salesforce user (Manager / HR / Admin, and not the submitting employee)
                isAuthorizedApprover = true;
            }

            recordName = attendance.Name;
            employeeName = attendance.Employee_Name__r.Name;

            if(employeeName != null){
                employeeInitial = employeeName.substring(0,1);
            }

           // inside constructor
 if(attendance.Date__c != null){
    odDate = DateTime.newInstance(attendance.Date__c, Time.newInstance(0, 0, 0, 0))
                     .format('dd-MM-yyyy');
}
            workLocation = attendance.Work_Location__c;

            if(attendance.Check_In_Time__c != null)
                checkInTime = attendance.Check_In_Time__c.format('hh:mm a', 'Asia/Kolkata');

            if(attendance.Check_Out_Time__c != null)
                checkOutTime = attendance.Check_Out_Time__c.format('hh:mm a', 'Asia/Kolkata');

            hoursWorked = attendance.Hours_Worked__c;

            odReason = attendance.OD_Reason__c;
            odStatus = attendance.OD_Approval_Status__c;

            approvalComments = attendance.Approval_Comments__c;

            attendanceStatus = attendance.OD_Approval_Status__c;

        }
        catch(Exception e){
            recordNotFound = true;
        }
    }

    public PageReference approveOD(){
        if(attendance == null){
            errorMessage = 'Record not found.';
            return null;
        }
        if (!isAuthorizedApprover || isSelfAttempt || UserInfo.getUserId() == attendance.Employee_Name__c) {
            errorMessage = 'Unauthorized: You cannot approve your own OD request or use an unsigned approval link.';
            return null;
        }

        try{

            attendance.OD_Approval_Status__c = 'Approved';
            attendance.Approval_Comments__c = managerComments;

            update attendance;

            successMessage = 'OD Request approved successfully.';
            odStatus = 'Approved';

        }catch(Exception e){

            errorMessage = 'Error approving request: ' + e.getMessage();
        }

        return null;
    }

    public PageReference rejectOD(){
        if(attendance == null){
            errorMessage = 'Record not found.';
            return null;
        }
        if (!isAuthorizedApprover || isSelfAttempt || UserInfo.getUserId() == attendance.Employee_Name__c) {
            errorMessage = 'Unauthorized: You cannot reject your own OD request or use an unsigned approval link.';
            return null;
        }

        if(String.isBlank(managerComments)){
            errorMessage = 'Comments are required for rejection.';
            return null;
        }

        try{

            attendance.OD_Approval_Status__c = 'Rejected';
            attendance.Approval_Comments__c = managerComments;

            update attendance;

            successMessage = 'OD Request rejected.';
            odStatus = 'Rejected';

        }catch(Exception e){

            errorMessage = 'Error rejecting request: ' + e.getMessage();
        }

        return null;
    }


}