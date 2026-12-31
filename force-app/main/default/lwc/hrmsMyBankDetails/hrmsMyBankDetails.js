import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyBankWorkspace from '@salesforce/apex/BankDetailsPortalController.getMyBankWorkspace';
import submitBankChangeRequest from '@salesforce/apex/BankDetailsPortalController.submitBankChangeRequest';
import updateMyPendingBankRequest from '@salesforce/apex/BankDetailsPortalController.updateMyPendingBankRequest';
import cancelMyPendingBankRequest from '@salesforce/apex/BankDetailsPortalController.cancelMyPendingBankRequest';
import getBankProofPreview from '@salesforce/apex/BankDetailsPortalController.getBankProofPreview';

export default class HrmsMyBankDetails extends LightningElement {
    @track isLoading = false;
    @track workspace = { history: [] };
    @track showModal = false;
    @track isEditMode = false;
    @track editingBankId = null;
    @track editingMaskedAccount = '';
    @track existingProofFiles = [];
    @track proofFileName = '';
    @track proofBase64 = '';
    @track form = {};
    @track modalAlert = { title: '', message: '', variant: 'warning' };
    @track pageBanner = { title: '', message: '', variant: 'success' };
    @track showPreviewModal = false;
    @track previewFile = {};
    @track previewDataUrl = '';
    @track previewBlobUrl = '';

    connectedCallback() {
        this.loadData();
    }

    async loadData() {
        this.isLoading = true;
        try {
            const ws = await getMyBankWorkspace();
            this.workspace = ws || { history: [] };
        } catch (err) {
            this.setPageBanner('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    get activeAccount() {
        return this.workspace?.activeAccount || null;
    }

    get hasActiveAccount() {
        return !!this.activeAccount;
    }

    get hasPendingRequest() {
        return !!this.workspace?.hasPendingRequest;
    }

    get accountTypeOptions() {
        const opts = this.workspace?.accountTypeOptions || ['Savings', 'Salary', 'Current'];
        return opts.map(v => ({ label: v, value: v }));
    }

    get historyRows() {
        return (this.workspace?.history || []).map(row => {
            let badge = 'status-badge';
            if (row.status === 'Active') badge += ' active';
            else if (row.status === 'Pending Verification') badge += ' pending';
            else if (row.status === 'Rejected') badge += ' rejected';
            else badge += ' inactive';

            return {
                ...row,
                statusBadgeClass: badge,
                statusLabel: row.primaryAccount ? `${row.status} • Primary` : row.status,
                canCancel: row.status === 'Pending Verification',
                canEdit: row.status === 'Pending Verification'
            };
        });
    }

    get hasHistory() {
        return this.historyRows.length > 0;
    }

    get modalTitle() {
        return this.isEditMode ? 'Edit Pending Bank Request / Add Proof' : 'Request Bank / Salary Account Update';
    }

    get submitButtonLabel() {
        return this.isEditMode ? 'Save Changes' : 'Submit for HR Approval';
    }

    get isAccountRequired() {
        return !this.isEditMode;
    }

    get accountNumberPlaceholder() {
        return this.isEditMode ? `Leave blank to keep ${this.editingMaskedAccount}` : '';
    }

    get confirmAccountPlaceholder() {
        return this.isEditMode ? 'Re-enter only if changing account no.' : '';
    }

    get hasExistingProofs() {
        return this.existingProofFiles && this.existingProofFiles.length > 0;
    }

    get previewIsOther() {
        return !this.previewFile?.isImage && !this.previewFile?.isPdf;
    }

    get modalAlertClass() {
        return `inline-alert ${this.modalAlert.variant || 'warning'} slds-m-bottom_small`;
    }

    get modalAlertIcon() {
        if (this.modalAlert.variant === 'error') return 'utility:error';
        if (this.modalAlert.variant === 'success') return 'utility:success';
        return 'utility:warning';
    }

    get pageBannerClass() {
        return `inline-alert ${this.pageBanner.variant || 'info'} slds-m-bottom_medium`;
    }

    get pageBannerIcon() {
        if (this.pageBanner.variant === 'error') return 'utility:error';
        if (this.pageBanner.variant === 'warning') return 'utility:warning';
        return 'utility:success';
    }

    handleDismissModalAlert() {
        this.modalAlert = { title: '', message: '', variant: 'warning' };
    }

    handleDismissPageBanner() {
        this.pageBanner = { title: '', message: '', variant: 'success' };
    }

    setModalAlert(title, message, variant = 'warning') {
        this.modalAlert = { title, message, variant };
        // Best-effort Lightning toast (in Experience Cloud, inline alert ensures visibility)
        this.showToast(title, message, variant);
    }

    setPageBanner(title, message, variant = 'success') {
        this.pageBanner = { title, message, variant };
        this.showToast(title, message, variant);
    }

    clearFieldValidity(fieldName) {
        const input = this.template.querySelector(`[data-field="${fieldName}"]`);
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity('');
            input.reportValidity();
        }
    }

    setFieldError(fieldName, message) {
        const input = this.template.querySelector(`[data-field="${fieldName}"]`);
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity(message);
            input.reportValidity();
            if (typeof input.focus === 'function') {
                input.focus();
            }
        }
    }

    handleOpenModal() {
        this.isEditMode = false;
        this.editingBankId = null;
        this.editingMaskedAccount = '';
        this.existingProofFiles = [];
        this.form = {
            accountHolderName: this.workspace?.employeeName || '',
            bankName: '',
            branchName: '',
            accountNumber: '',
            confirmAccountNumber: '',
            ifscCode: '',
            accountType: 'Salary',
            remarks: ''
        };
        this.proofFileName = '';
        this.proofBase64 = '';
        this.modalAlert = { title: '', message: '', variant: 'warning' };
        this.showModal = true;
    }

    handleEditPending(event) {
        const bankId = event.currentTarget.dataset.id;
        const row = (this.workspace?.history || []).find(r => r.id === bankId && r.status === 'Pending Verification');
        if (!row) {
            this.setPageBanner('Cannot Edit', 'Only Pending Verification requests can be edited.', 'warning');
            return;
        }
        this.isEditMode = true;
        this.editingBankId = row.id;
        this.editingMaskedAccount = row.maskedAccountNumber || '';
        this.existingProofFiles = row.proofFiles || [];
        this.form = {
            accountHolderName: row.accountHolderName || this.workspace?.employeeName || '',
            bankName: row.bankName || '',
            branchName: row.branchName || '',
            accountNumber: '',
            confirmAccountNumber: '',
            ifscCode: row.ifscCode || '',
            accountType: row.accountType || 'Salary',
            remarks: row.remarks || ''
        };
        this.proofFileName = '';
        this.proofBase64 = '';
        this.modalAlert = { title: '', message: '', variant: 'warning' };
        this.showModal = true;
    }

    handleCloseModal() {
        this.modalAlert = { title: '', message: '', variant: 'warning' };
        this.isEditMode = false;
        this.editingBankId = null;
        this.editingMaskedAccount = '';
        this.existingProofFiles = [];
        this.showModal = false;
    }

    handleInput(event) {
        const field = event.target.dataset.field;
        if (field) {
            this.form = { ...this.form, [field]: event.detail.value };
            this.clearFieldValidity(field);
            if (field === 'accountNumber' || field === 'confirmAccountNumber') {
                this.clearFieldValidity('confirmAccountNumber');
            }
            if (this.modalAlert.message) {
                this.modalAlert = { title: '', message: '', variant: 'warning' };
            }
        }
    }

    handleFileSelect(event) {
        const file = event.target.files && event.target.files[0];
        if (!file) return;
        if (file.size > 3 * 1024 * 1024) {
            this.setModalAlert('File Too Large', 'Please upload a bank proof smaller than 3 MB.', 'warning');
            event.target.value = '';
            return;
        }
        if (this.modalAlert.message) {
            this.modalAlert = { title: '', message: '', variant: 'warning' };
        }
        const reader = new FileReader();
        reader.onload = () => {
            const dataUrl = String(reader.result || '');
            const idx = dataUrl.indexOf(',');
            this.proofBase64 = idx >= 0 ? dataUrl.slice(idx + 1) : dataUrl;
            this.proofFileName = file.name;
        };
        reader.readAsDataURL(file);
    }

    handleRemoveFile() {
        this.proofFileName = '';
        this.proofBase64 = '';
    }

    async handleSubmit() {
        this.modalAlert = { title: '', message: '', variant: 'warning' };
        const holder = (this.form.accountHolderName || '').trim();
        const bank = (this.form.bankName || '').trim();
        const acct = (this.form.accountNumber || '').trim().replace(/\s+/g, '');
        const confirmAcct = (this.form.confirmAccountNumber || '').trim().replace(/\s+/g, '');
        const ifsc = (this.form.ifscCode || '').trim().toUpperCase();

        // Clear any prior custom validity markers
        ['accountHolderName', 'bankName', 'accountNumber', 'confirmAccountNumber', 'ifscCode'].forEach(f => this.clearFieldValidity(f));

        if (!holder || !bank || !ifsc) {
            if (!holder) this.setFieldError('accountHolderName', 'Account Holder Name is required.');
            else if (!bank) this.setFieldError('bankName', 'Bank Name is required.');
            else if (!ifsc) this.setFieldError('ifscCode', 'IFSC Code is required.');
            this.setModalAlert('Validation Error', 'Please fill Account Holder Name, Bank Name, and IFSC Code.', 'warning');
            return;
        }
        // In New mode account numbers are required; in Edit mode leave blank to keep existing masked account number
        const changingAccount = !this.isEditMode || !!acct || !!confirmAcct;
        if (changingAccount) {
            if (!acct || !confirmAcct) {
                if (!acct) this.setFieldError('accountNumber', 'Account Number is required.');
                else this.setFieldError('confirmAccountNumber', 'Please re-enter Account Number to confirm.');
                this.setModalAlert('Validation Error', 'Please enter both Account Number and Confirm Account Number.', 'warning');
                return;
            }
            if (acct.length < 6) {
                this.setFieldError('accountNumber', 'Account Number must be at least 6 characters.');
                this.setModalAlert('Validation Error', 'Please enter a valid Bank Account Number (minimum 6 characters).', 'warning');
                return;
            }
            if (acct !== confirmAcct) {
                this.setFieldError('confirmAccountNumber', 'Account Number and Confirm Account Number do not match.');
                this.setModalAlert('Validation Error', 'Account Number and Confirm Account Number do not match.', 'warning');
                return;
            }
        }
        if (!/^[A-Z]{4}0[A-Z0-9]{6}$/.test(ifsc)) {
            this.setFieldError('ifscCode', 'Invalid IFSC format (expected 11 chars, e.g., HDFC0001234).');
            this.setModalAlert('Validation Error', 'Invalid IFSC Code format (expected 11 characters, e.g., HDFC0001234).', 'warning');
            return;
        }

        this.isLoading = true;
        try {
            if (this.isEditMode && this.editingBankId) {
                await updateMyPendingBankRequest({
                    bankId: this.editingBankId,
                    bankName: bank,
                    branchName: this.form.branchName,
                    accountHolderName: holder,
                    accountNumber: acct,
                    ifscCode: ifsc,
                    accountType: this.form.accountType,
                    remarks: this.form.remarks,
                    proofFileName: this.proofFileName,
                    proofBase64: this.proofBase64
                });
                this.handleCloseModal();
                this.setPageBanner('Updated', 'Pending bank request updated successfully.', 'success');
            } else {
                await submitBankChangeRequest({
                    bankName: bank,
                    branchName: this.form.branchName,
                    accountHolderName: holder,
                    accountNumber: acct,
                    ifscCode: ifsc,
                    accountType: this.form.accountType,
                    remarks: this.form.remarks,
                    proofDocumentIds: [],
                    proofFileName: this.proofFileName,
                    proofBase64: this.proofBase64
                });
                this.handleCloseModal();
                this.setPageBanner('Submitted', 'Bank account update submitted for HR verification.', 'success');
            }
            await this.loadData();
        } catch (err) {
            this.setModalAlert('Submission Failed', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleCancelPending(event) {
        const bankId = event.currentTarget.dataset.id;
        this.isLoading = true;
        try {
            await cancelMyPendingBankRequest({ bankId });
            this.setPageBanner('Cancelled', 'Pending bank change request cancelled.', 'success');
            await this.loadData();
        } catch (err) {
            this.setPageBanner('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handlePreviewProof(event) {
        const bankId = event.currentTarget.dataset.bankId;
        const contentDocumentId = event.currentTarget.dataset.docId;
        if (!bankId || !contentDocumentId) return;

        this.isLoading = true;
        try {
            const res = await getBankProofPreview({ bankId, contentDocumentId });
            this.revokePreviewBlob();
            this.previewFile = res || {};
            if (res && res.base64Data) {
                const mime = res.mimeType || 'application/octet-stream';
                if (res.isImage) {
                    this.previewDataUrl = `data:${mime};base64,${res.base64Data}`;
                } else if (res.isPdf) {
                    const blob = this.base64ToBlob(res.base64Data, mime);
                    this.previewBlobUrl = URL.createObjectURL(blob);
                }
            }
            this.showPreviewModal = true;
        } catch (err) {
            const msg = err.body ? err.body.message : err.message;
            if (this.showModal) this.setModalAlert('Preview Failed', msg, 'error');
            else this.setPageBanner('Preview Failed', msg, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleDownloadPreview() {
        if (!this.previewFile?.base64Data) return;
        const mime = this.previewFile.mimeType || 'application/octet-stream';
        const blob = this.base64ToBlob(this.previewFile.base64Data, mime);
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = this.previewFile.fileName || this.previewFile.title || 'proof';
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        setTimeout(() => URL.revokeObjectURL(url), 1000);
    }

    handleClosePreview() {
        this.showPreviewModal = false;
        this.previewFile = {};
        this.previewDataUrl = '';
        this.revokePreviewBlob();
    }

    disconnectedCallback() {
        this.revokePreviewBlob();
    }

    revokePreviewBlob() {
        if (this.previewBlobUrl) {
            URL.revokeObjectURL(this.previewBlobUrl);
            this.previewBlobUrl = '';
        }
    }

    base64ToBlob(base64, mimeType) {
        const binary = atob(base64);
        const len = binary.length;
        const bytes = new Uint8Array(len);
        for (let i = 0; i < len; i++) {
            bytes[i] = binary.charCodeAt(i);
        }
        return new Blob([bytes], { type: mimeType });
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
