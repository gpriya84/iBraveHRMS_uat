import { LightningElement, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getAdminBankWorkspace from '@salesforce/apex/BankDetailsPortalController.getAdminBankWorkspace';
import approveAndActivateBankAccount from '@salesforce/apex/BankDetailsPortalController.approveAndActivateBankAccount';
import rejectBankRequest from '@salesforce/apex/BankDetailsPortalController.rejectBankRequest';

export default class HrmsBankAdmin extends NavigationMixin(LightningElement) {
    @track isLoading = false;
    @track statusFilter = 'Pending Verification';
    @track searchKey = '';
    @track workspace = { pendingCount: 0, activeCount: 0, totalCount: 0, records: [] };
    @track showRejectModal = false;
    @track rejectBankId = null;
    @track rejectRemarks = '';

    statusOptions = [
        { label: 'Pending Verification', value: 'Pending Verification' },
        { label: 'Active', value: 'Active' },
        { label: 'Rejected', value: 'Rejected' },
        { label: 'Inactive', value: 'Inactive' },
        { label: 'All Records', value: 'ALL' }
    ];

    connectedCallback() {
        this.loadWorkspace();
    }

    async loadWorkspace() {
        this.isLoading = true;
        try {
            const res = await getAdminBankWorkspace({
                statusFilter: this.statusFilter,
                searchKey: this.searchKey
            });
            this.workspace = res || { pendingCount: 0, activeCount: 0, totalCount: 0, records: [] };
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    get rows() {
        return (this.workspace?.records || []).map(r => {
            let cls = 'badge-pill';
            if (r.status === 'Active') cls += ' active';
            else if (r.status === 'Pending Verification') cls += ' pending';
            else if (r.status === 'Rejected') cls += ' rejected';
            else cls += ' inactive';

            const isCurrentPrimary = r.status === 'Active' && r.primaryAccount;
            return {
                ...r,
                badgeClass: cls,
                statusLabel: r.primaryAccount ? `${r.status} • Primary` : r.status,
                canApprove: !isCurrentPrimary,
                canReject: !isCurrentPrimary && r.status !== 'Rejected'
            };
        });
    }

    get hasRecords() {
        return this.rows.length > 0;
    }

    handleStatusChange(event) {
        this.statusFilter = event.detail.value;
        this.loadWorkspace();
    }

    handleSearchChange(event) {
        this.searchKey = event.detail.value;
        this.loadWorkspace();
    }

    async handleApprove(event) {
        const bankId = event.currentTarget.dataset.id;
        this.isLoading = true;
        try {
            await approveAndActivateBankAccount({ bankId, adminRemarks: '' });
            this.showToast('Approved', 'Bank account approved & activated as Primary Payroll Account.', 'success');
            await this.loadWorkspace();
        } catch (err) {
            this.showToast('Approval Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleOpenReject(event) {
        this.rejectBankId = event.currentTarget.dataset.id;
        this.rejectRemarks = '';
        this.showRejectModal = true;
    }

    handleCloseReject() {
        this.showRejectModal = false;
        this.rejectBankId = null;
    }

    handleRejectRemarks(event) {
        this.rejectRemarks = event.detail.value;
    }

    async handleConfirmReject() {
        if (!this.rejectRemarks || !this.rejectRemarks.trim()) {
            this.showToast('Validation Error', 'Please enter rejection remarks.', 'warning');
            return;
        }
        this.isLoading = true;
        try {
            await rejectBankRequest({ bankId: this.rejectBankId, adminRemarks: this.rejectRemarks });
            this.showToast('Rejected', 'Bank change request rejected.', 'success');
            this.showRejectModal = false;
            await this.loadWorkspace();
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handlePreviewProof(event) {
        const contentDocumentId = event.currentTarget.dataset.docId;
        if (!contentDocumentId) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: {
                pageName: 'filePreview'
            },
            state: {
                selectedRecordId: contentDocumentId
            }
        });
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
