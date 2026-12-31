import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getAdminLoanWorkspace from '@salesforce/apex/LoanManagementController.getAdminLoanWorkspace';
import createEmployeeLoan from '@salesforce/apex/LoanManagementController.createEmployeeLoan';
import updateLoanStatus from '@salesforce/apex/LoanManagementController.updateLoanStatus';
import setOneTimeOverride from '@salesforce/apex/LoanManagementController.setOneTimeOverride';
import recordDirectRepayment from '@salesforce/apex/LoanManagementController.recordDirectRepayment';

export default class HrmsLoanAdmin extends LightningElement {
    @track isLoading = true;
    @track isSaving = false;
    @track loans = [];
    @track employeeOptions = [];
    @track activeCount = 0;
    @track onHoldCount = 0;
    @track completedCount = 0;
    @track totalActivePrincipal = 0;
    @track totalActiveRepaid = 0;
    @track totalActiveOutstanding = 0;

    @track searchKey = '';
    @track statusFilter = 'ALL';

    @track showNewLoanModal = false;
    @track newLoanEmpId = '';
    @track newLoanAmount = '';
    @track newLoanInstallments = 6;
    @track newLoanStartDate = '';
    @track newLoanDisbDate = '';

    @track showLedgerModal = false;
    @track showOverrideModal = false;
    @track showDirectPayModal = false;
    @track activeModalLoan = {};
    @track overrideInputAmount = '';
    @track directPayAmount = '';
    @track directPayDate = '';

    statusFilterOptions = [
        { label: 'All Statuses', value: 'ALL' },
        { label: 'Active', value: 'Active' },
        { label: 'On Hold', value: 'On Hold' },
        { label: 'Completed', value: 'Completed' },
        { label: 'Cancelled', value: 'Cancelled' }
    ];

    connectedCallback() {
        const todayStr = new Date().toISOString().split('T')[0];
        this.newLoanStartDate = todayStr;
        this.newLoanDisbDate = todayStr;
        this.directPayDate = todayStr;
        this.loadWorkspace();
    }

    loadWorkspace() {
        this.isLoading = true;
        getAdminLoanWorkspace()
            .then(ws => {
                this.activeCount = ws.activeCount || 0;
                this.onHoldCount = ws.onHoldCount || 0;
                this.completedCount = ws.completedCount || 0;
                this.totalActivePrincipal = ws.totalActivePrincipal || 0;
                this.totalActiveRepaid = ws.totalActiveRepaid || 0;
                this.totalActiveOutstanding = ws.totalActiveOutstanding || 0;
                this.employeeOptions = ws.employeeOptions || [];
                this.loans = (ws.loans || []).map(l => this.decorateLoan(l));
                this.isLoading = false;
            })
            .catch(err => {
                this.isLoading = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    decorateLoan(l) {
        const isActive = l.status === 'Active';
        const isOnHold = l.status === 'On Hold';
        let statusBadgeCss = 'slds-badge ';
        if (isActive) statusBadgeCss += 'slds-theme_success';
        else if (isOnHold) statusBadgeCss += 'slds-theme_warning';
        else if (l.status === 'Completed') statusBadgeCss += 'badge-completed';
        else statusBadgeCss += 'slds-badge_lightest';

        const reps = (l.repayments || []).map(rep => ({
            ...rep,
            amountFormatted: this.formatNum(rep.amountDeducted)
        }));

        return {
            ...l,
            isActive,
            isOnHold,
            statusBadgeCss,
            loanAmountFormatted: this.formatNum(l.loanAmount),
            emiFormatted: this.formatNum(l.installmentAmount),
            repaidFormatted: this.formatNum(l.totalRepaid),
            balanceFormatted: this.formatNum(l.outstandingBalance),
            balanceCss: l.outstandingBalance > 0 ? 'balance-due' : 'balance-clear',
            hasOverride: l.oneTimeOverride != null && l.oneTimeOverride > 0,
            overrideFormatted: this.formatNum(l.oneTimeOverride || 0),
            deductionStartDisplay: l.deductionStartDate || '—',
            progressStyle: `width: ${l.progressPercent || 0}%;`,
            repayments: reps
        };
    }

    formatNum(val) {
        return Number(val || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    get formattedActivePrincipal() { return this.formatNum(this.totalActivePrincipal); }
    get formattedActiveRepaid() { return this.formatNum(this.totalActiveRepaid); }
    get formattedActiveOutstanding() { return this.formatNum(this.totalActiveOutstanding); }

    get filteredLoans() {
        const key = (this.searchKey || '').trim().toLowerCase();
        return this.loans.filter(l => {
            if (this.statusFilter !== 'ALL' && l.status !== this.statusFilter) return false;
            if (!key) return true;
            return (l.employeeName || '').toLowerCase().includes(key)
                || (l.empCode || '').toLowerCase().includes(key)
                || (l.name || '').toLowerCase().includes(key)
                || (l.department || '').toLowerCase().includes(key);
        });
    }

    get hasFilteredLoans() {
        return this.filteredLoans.length > 0;
    }

    get employeeComboboxOptions() {
        return this.employeeOptions.map(o => ({
            label: `${o.name} (${o.empCode})${o.hasActiveLoan ? ' — [Has Active Loan]' : ''}`,
            value: o.employeeId
        }));
    }

    get selectedEmpOption() {
        return this.employeeOptions.find(o => o.employeeId === this.newLoanEmpId) || null;
    }

    get selectedEmpMonthlyGross() {
        return this.selectedEmpOption ? this.formatNum(this.selectedEmpOption.monthlyGross) : '0.00';
    }

    get selectedEmpMaxLoan() {
        return this.selectedEmpOption ? this.formatNum(this.selectedEmpOption.maxAllowedLoan) : '0.00';
    }

    get newLoanEmiPreview() {
        const amt = parseFloat(this.newLoanAmount || 0);
        const mos = parseInt(this.newLoanInstallments || 0, 10);
        if (amt > 0 && mos > 0) return this.formatNum(amt / mos);
        return '0.00';
    }

    get isSaveNewLoanDisabled() {
        if (this.isSaving || !this.newLoanEmpId) return true;
        if (this.selectedEmpOption && this.selectedEmpOption.hasActiveLoan) return true;
        return false;
    }

    get hasModalRepayments() {
        return this.activeModalLoan && this.activeModalLoan.repayments && this.activeModalLoan.repayments.length > 0;
    }

    handleSearchChange(e) { this.searchKey = e.target.value; }
    handleStatusFilterChange(e) { this.statusFilter = e.detail.value; }

    handleOpenNewLoanModal() {
        this.newLoanEmpId = '';
        this.newLoanAmount = '';
        this.newLoanInstallments = 6;
        this.showNewLoanModal = true;
    }

    handleNewLoanEmpChange(e) { this.newLoanEmpId = e.detail.value; }
    handleNewLoanAmountChange(e) { this.newLoanAmount = e.detail.value; }
    handleNewLoanTenureChange(e) { this.newLoanInstallments = e.detail.value; }
    handleNewLoanStartChange(e) { this.newLoanStartDate = e.detail.value; }
    handleNewLoanDisbChange(e) { this.newLoanDisbDate = e.detail.value; }

    handleSaveNewLoan() {
        this.isSaving = true;
        createEmployeeLoan({
            employeeId: this.newLoanEmpId,
            loanAmount: parseFloat(this.newLoanAmount),
            totalInstallments: parseInt(this.newLoanInstallments, 10),
            deductionStartDate: this.newLoanStartDate || null,
            disbursementDate: this.newLoanDisbDate || null
        })
            .then(() => {
                this.isSaving = false;
                this.showNewLoanModal = false;
                this.showToast('Success', 'Employee Loan created and activated.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isSaving = false;
                this.showToast('Validation Error', this.extractError(err), 'error');
            });
    }

    handleOpenLedgerModal(e) {
        const id = e.currentTarget.dataset.id;
        this.activeModalLoan = this.loans.find(l => l.id === id) || {};
        this.showLedgerModal = true;
    }

    handleOpenOverrideModal(e) {
        const id = e.currentTarget.dataset.id;
        this.activeModalLoan = this.loans.find(l => l.id === id) || {};
        this.overrideInputAmount = this.activeModalLoan.oneTimeOverride || this.activeModalLoan.installmentAmount;
        this.showOverrideModal = true;
    }

    handleOverrideAmountChange(e) { this.overrideInputAmount = e.detail.value; }

    handleConfirmOverride() {
        this.isSaving = true;
        const amt = this.overrideInputAmount === '' || this.overrideInputAmount === null ? 0 : parseFloat(this.overrideInputAmount);
        setOneTimeOverride({ loanId: this.activeModalLoan.id, overrideAmount: amt })
            .then(() => {
                this.isSaving = false;
                this.showOverrideModal = false;
                this.showToast('Success', amt > 0 ? 'Next payroll EMI override saved.' : 'EMI override cleared.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isSaving = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleOpenDirectPayModal(e) {
        const id = e.currentTarget.dataset.id;
        this.activeModalLoan = this.loans.find(l => l.id === id) || {};
        this.directPayAmount = this.activeModalLoan.outstandingBalance || 0;
        this.showDirectPayModal = true;
    }

    handleDirectPayAmountChange(e) { this.directPayAmount = e.detail.value; }
    handleDirectPayDateChange(e) { this.directPayDate = e.detail.value; }

    handleConfirmDirectPay() {
        this.isSaving = true;
        recordDirectRepayment({
            loanId: this.activeModalLoan.id,
            amount: parseFloat(this.directPayAmount),
            repaymentDate: this.directPayDate || null
        })
            .then(() => {
                this.isSaving = false;
                this.showDirectPayModal = false;
                this.showToast('Success', 'Direct loan repayment recorded and balance updated.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isSaving = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handlePutOnHold(e) { this.changeStatus(e.currentTarget.dataset.id, 'On Hold', 'Loan paused (On Hold).'); }
    handleResumeLoan(e) { this.changeStatus(e.currentTarget.dataset.id, 'Active', 'Loan resumed (Active).'); }
    handleCancelLoan(e) { this.changeStatus(e.currentTarget.dataset.id, 'Cancelled', 'Loan cancelled.'); }

    changeStatus(loanId, newStatus, msg) {
        this.isLoading = true;
        updateLoanStatus({ loanId, newStatus })
            .then(() => {
                this.showToast('Updated', msg, 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isLoading = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleCloseModals() {
        this.showNewLoanModal = false;
        this.showLedgerModal = false;
        this.showOverrideModal = false;
        this.showDirectPayModal = false;
    }

    extractError(err) {
        if (err && err.body && err.body.message) return err.body.message;
        if (err && err.message) return err.message;
        return 'An unexpected error occurred.';
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
