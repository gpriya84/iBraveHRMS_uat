public without sharing class PayrollEmailDeliveryService {

    public class DeliveryResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
        @AuraEnabled public Integer sentCount;
        @AuraEnabled public Integer failedCount;
        @AuraEnabled public String jobId;
    }

    /**
     * @description Sends a single payslip email with PDF attachment.
     */
    @AuraEnabled
    public static DeliveryResult sendSinglePayslipEmail(Id payslipId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        DeliveryResult result = new DeliveryResult();
        result.sentCount = 0;
        result.failedCount = 0;

        try {
            Monthly_Payslip__c ps = [
                SELECT Id, Name, Employee__c, Employee__r.Name, Employee__r.Email,
                       Payroll_Period__c, Payroll_Period__r.Name, Payroll_Period__r.Month__c, Payroll_Period__r.Year__c,
                       Net_Payable__c, Actual_Gross_Salary__c, Total_Deductions__c,
                       Email_Sent__c, Email_Sent_Date__c, Email_Delivery_Status__c, Email_Error_Message__c,
                       Is_Salary_Held__c, Hold_Reason__c, Release_Status__c, Released_Date__c, Released_By__c
                FROM Monthly_Payslip__c
                WHERE Id = :payslipId
                LIMIT 1
            ];

            if (ps.Is_Salary_Held__c == true) {
                result.success = false;
                result.message = 'Cannot send payslip email: This employee\'s salary is currently on Hold (' + (String.isNotBlank(ps.Hold_Reason__c) ? ps.Hold_Reason__c : 'Held by Management') + '). Please release the salary first.';
                result.failedCount = 1;
                return result;
            }

            String recipientEmail = ps.Employee__r != null ? ps.Employee__r.Email : null;
            if (String.isBlank(recipientEmail)) {
                ps.Email_Delivery_Status__c = 'Failed';
                ps.Email_Error_Message__c = 'Missing Employee Email address on Contact record.';
                update ps;

                result.success = false;
                result.message = 'Employee has no email address configured.';
                result.failedCount = 1;
                return result;
            }

            // Option A Security: Send encrypted-portal summary notification without raw unencrypted PDF attachment
            Messaging.SingleEmailMessage mail = buildSingleEmail(ps, recipientEmail, null);
            List<Messaging.SendEmailResult> sendResults = Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail }, false);

            if (sendResults[0].isSuccess()) {
                ps.Email_Sent__c = true;
                ps.Email_Sent_Date__c = DateTime.now();
                ps.Email_Delivery_Status__c = 'Delivered';
                ps.Email_Error_Message__c = null;
                ps.Release_Status__c = 'Released';
                if (ps.Released_Date__c == null) ps.Released_Date__c = DateTime.now();
                if (String.isBlank(ps.Released_By__c)) ps.Released_By__c = UserInfo.getName();
                update ps;

                result.success = true;
                result.message = 'Payslip email sent successfully to ' + recipientEmail;
                result.sentCount = 1;
            } else {
                String errorMsg = '';
                for (Messaging.SendEmailError err : sendResults[0].getErrors()) {
                    errorMsg += err.getMessage() + '; ';
                }
                ps.Email_Delivery_Status__c = 'Failed';
                ps.Email_Error_Message__c = errorMsg.left(255);
                update ps;

                result.success = false;
                result.message = 'Failed to send email: ' + errorMsg;
                result.failedCount = 1;
            }
        } catch (Exception ex) {
            result.success = false;
            result.message = ex.getMessage();
            result.failedCount = 1;
        }

        return result;
    }

    /**
     * @description Triggers batch email delivery for all payslips in a payroll period.
     */
    @AuraEnabled
    public static DeliveryResult sendBatchPayslipEmails(Id periodId) {
        PayrollSecurityUtil.assertPayrollAdmin();
        DeliveryResult result = new DeliveryResult();
        result.sentCount = 0;
        result.failedCount = 0;

        try {
            // First: automatically release all eligible (non-held) payslips to portal
            PayrollProcessingService.releasePayrollPeriod(periodId);

            List<Monthly_Payslip__c> payslips = [
                SELECT Id, Employee__r.Email
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :periodId AND Is_Salary_Held__c != true
            ];

            if (payslips.isEmpty()) {
                result.success = false;
                result.message = 'No eligible payslips found to send for this payroll period (all may be held or missing).';
                return result;
            }

            Integer heldCount = [
                SELECT COUNT()
                FROM Monthly_Payslip__c
                WHERE Payroll_Period__c = :periodId AND Is_Salary_Held__c = true
            ];

            // Launch Asynchronous Batch Apex to avoid email and heap limits
            PayrollEmailDeliveryBatch batch = new PayrollEmailDeliveryBatch(periodId);
            Id jobId = Database.executeBatch(batch, 10);

            result.success = true;
            String msg = 'Payslips released to portal & email delivery initiated for ' + payslips.size() + ' eligible employee(s).';
            if (heldCount > 0) {
                msg += ' (' + heldCount + ' held salary(ies) excluded from email & portal).';
            }
            result.message = msg;
            result.jobId = String.valueOf(jobId);
            result.sentCount = payslips.size();
        } catch (Exception ex) {
            result.success = false;
            result.message = ex.getMessage();
        }

        return result;
    }

    /**
     * @description Renders Visualforce PDF safely in both sync and test contexts.
     */
    public static Blob getPayslipPdfBlob(Id payslipId) {
        if (Test.isRunningTest()) {
            return Blob.valueOf('Test PDF Content for Payslip: ' + payslipId);
        }
        PageReference pageRef = Page.MonthlyPayslipPDF;
        pageRef.getParameters().put('id', payslipId);
        return pageRef.getContentAsPDF();
    }

    /**
     * @description Composes professional HTML SingleEmailMessage with PDF attachment.
     */
    public static Messaging.SingleEmailMessage buildSingleEmail(Monthly_Payslip__c ps, String recipientEmail, Blob pdfBlob) {
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ recipientEmail });
        
        String month = ps.Payroll_Period__r.Month__c != null ? ps.Payroll_Period__r.Month__c : '';
        String year = ps.Payroll_Period__r.Year__c != null ? String.valueOf((Integer)ps.Payroll_Period__r.Year__c) : '';
        String empName = ps.Employee__r != null && ps.Employee__r.Name != null ? ps.Employee__r.Name : 'Employee';
        
        mail.setSubject('Payslip for ' + month + ' ' + year + ' - ' + empName);
        mail.setSaveAsActivity(false);

        String grossStr = '₹' + (ps.Actual_Gross_Salary__c != null ? ps.Actual_Gross_Salary__c.setScale(2).format() : '0.00');
        String dedStr = '₹' + (ps.Total_Deductions__c != null ? ps.Total_Deductions__c.setScale(2).format() : '0.00');
        String netStr = '₹' + (ps.Net_Payable__c != null ? ps.Net_Payable__c.setScale(2).format() : '0.00');

        String htmlBody = '<div style="font-family: Arial, sans-serif; color: #333333; line-height: 1.6; max-width: 650px; margin: 0 auto; border: 1px solid #e0e0e0; border-radius: 8px; overflow: hidden;">'
            + '<div style="background: linear-gradient(135deg, #0176D3, #014486); padding: 24px; color: #ffffff; text-align: center;">'
            + '<h2 style="margin: 0; font-size: 22px; font-weight: 700; letter-spacing: 0.5px;">QUADROBAY TECHNOLOGIES</h2>'
            + '<p style="margin: 6px 0 0 0; font-size: 14px; opacity: 0.9;">Salary Slip for ' + month + ' ' + year + '</p>'
            + '</div>'
            + '<div style="padding: 24px;">'
            + '<p style="font-size: 15px;">Dear <strong>' + empName + '</strong>,</p>'
            + '<p style="font-size: 14px; color: #555555;">Your official salary payslip for the month of <strong>' + month + ' ' + year + '</strong> has been published to the iBRAVE Self-Service Portal.</p>'
            + '<div style="background-color: #f8fafc; border: 1px solid #e2e8f0; border-radius: 6px; padding: 16px; margin: 20px 0;">'
            + '<table style="width: 100%; border-collapse: collapse; font-size: 14px;">'
            + '<tr><td style="padding: 6px 0; color: #64748b;">Gross Earnings:</td><td style="padding: 6px 0; text-align: right; font-weight: 600; color: #1e293b;">' + grossStr + '</td></tr>'
            + '<tr><td style="padding: 6px 0; color: #64748b;">Total Deductions:</td><td style="padding: 6px 0; text-align: right; font-weight: 600; color: #dc2626;">-' + dedStr + '</td></tr>'
            + '<tr style="border-top: 1px solid #cbd5e1;"><td style="padding: 10px 0 4px 0; font-weight: 700; color: #0f172a; font-size: 15px;">Net Payable:</td><td style="padding: 10px 0 4px 0; text-align: right; font-weight: 700; color: #16a34a; font-size: 16px;">' + netStr + '</td></tr>'
            + '</table>'
            + '</div>'
            + '<div style="background-color: #eff6ff; border-left: 4px solid #2563eb; padding: 12px 14px; margin: 16px 0; font-size: 13px; color: #1e3a5f;">'
            + '<strong>How to View &amp; Download Your Password-Protected Payslip:</strong><br/>'
            + 'Log in to the <strong>iBRAVE Employee Portal &rarr; Payroll &amp; Tax &rarr; My Payslips</strong> to view and download your password-protected PDF payslip. '
            + 'Your unlock &amp; PDF password is the <strong>first 4 letters of your Name (CAPS) + Birth Year</strong> (e.g., <code>AKSH1998</code>).'
            + '</div>'
            + '<p style="font-size: 13px; color: #64748b; margin-top: 20px;">For financial security, unencrypted PDFs are not attached directly to email. If you have any queries regarding your salary computation, please contact the HR / Payroll department.</p>'
            + '<hr style="border: none; border-top: 1px solid #e2e8f0; margin: 24px 0;" />'
            + '<p style="font-size: 12px; color: #94a3b8; text-align: center; margin: 0;">This is a system-generated email from ProHRM. Please do not reply directly to this email.</p>'
            + '</div>'
            + '</div>';

        mail.setHtmlBody(htmlBody);

        if (pdfBlob != null) {
            Messaging.EmailFileAttachment attachment = new Messaging.EmailFileAttachment();
            attachment.setFileName('Payslip_' + month + '_' + year + '.pdf');
            attachment.setBody(pdfBlob);
            attachment.setContentType('application/pdf');
            mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });
        }

        return mail;
    }
}
