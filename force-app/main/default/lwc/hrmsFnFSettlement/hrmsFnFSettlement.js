import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getFnFWorkspace from '@salesforce/apex/PayrollFnFService.getFnFWorkspace';
import calculateFnFPreview from '@salesforce/apex/PayrollFnFService.calculateFnFPreview';
import saveFnFSettlement from '@salesforce/apex/PayrollFnFService.saveFnFSettlement';
import approveFnFSettlement from '@salesforce/apex/PayrollFnFService.approveFnFSettlement';
import markFnFAsPaid from '@salesforce/apex/PayrollFnFService.markFnFAsPaid';
import getFnFPDFBase64 from '@salesforce/apex/PayrollFnFService.getFnFPDFBase64';

export default class HrmsFnFSettlement extends LightningElement {
    @track isLoading = true;
    @track isSaving = false;
    @track settlements = [];
    @track employeeOptions = [];
    @track draftCount = 0;
    @track approvedCount = 0;
    @track paidCount = 0;
    @track pendingExitCount = 0;
    @track totalNetPaid = 0;

    @track showWorksheetModal = false;
    @track isEditingExisting = false;
    @track currentStatus = 'Draft';
    @track form = {};

    rateBasisOptions = [
        { label: 'Gross ÷ 30 (Salary Eq.)', value: 'Gross / 30' },
        { label: 'Basic ÷ 30', value: 'Basic / 30' }
    ];

    connectedCallback() {
        this.loadWorkspace();
    }

    loadWorkspace() {
        this.isLoading = true;
        getFnFWorkspace()
            .then(ws => {
                this.draftCount = ws.draftCount || 0;
                this.approvedCount = ws.approvedCount || 0;
                this.paidCount = ws.paidCount || 0;
                this.pendingExitCount = ws.pendingExitCount || 0;
                this.totalNetPaid = ws.totalNetPaid || 0;
                this.employeeOptions = ws.employeeOptions || [];
                this.settlements = (ws.settlements || []).map(s => this.decorateRow(s));
                this.isLoading = false;
            })
            .catch(err => {
                this.isLoading = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    decorateRow(s) {
        const isDraft = s.status === 'Draft';
        const canMarkPaid = s.status === 'Draft' || s.status === 'Approved';
        const isNeg = (s.netSettlementAmount || 0) < 0;
        let statusBadgeCss = 'slds-badge ';
        if (s.status === 'Paid') statusBadgeCss += 'slds-theme_success';
        else if (s.status === 'Approved') statusBadgeCss += 'badge-approved';
        else statusBadgeCss += 'slds-theme_warning';

        return {
            ...s,
            isDraft,
            canMarkPaid,
            editBtnLabel: s.status === 'Paid' ? 'View' : 'Edit',
            exitDateDisplay: s.exitDate || '—',
            earningsFormatted: this.formatNum(s.totalEarnings),
            recoveriesFormatted: this.formatNum(s.totalRecoveries),
            netAbsFormatted: this.formatNum(Math.abs(s.netSettlementAmount || 0)),
            netPrefix: isNeg ? '(-) ' : '',
            netCss: isNeg ? 'text-rec' : 'text-earn',
            netTag: isNeg ? 'Recoverable (Cl. 12.1)' : 'Payable to Employee',
            statusBadgeCss
        };
    }

    formatNum(val) {
        return Number(val || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    get inProgressCount() { return this.draftCount + this.approvedCount; }
    get formattedTotalPaid() { return this.formatNum(this.totalNetPaid); }
    get hasSettlements() { return this.settlements && this.settlements.length > 0; }

    get pendingExitEmployees() {
        return this.employeeOptions
            .filter(e => e.hasExitDate && !e.existingSettlementId)
            .map(e => ({ ...e, quickBtnLabel: `${e.name} (Exit: ${e.exitDate})` }));
    }

    get hasPendingExits() { return this.pendingExitEmployees.length > 0; }

    get employeeComboboxOptions() {
        return this.employeeOptions.map(e => ({
            label: `${e.name} (${e.empCode})${e.hasExitDate ? ' — Exit: ' + e.exitDate : ''}`,
            value: e.contactId
        }));
    }

    get isReadOnlyPaid() { return this.currentStatus === 'Paid'; }
    get isSaveDisabled() { return this.isSaving || !this.form.employeeId || this.isReadOnlyPaid; }
    get isRecalcDisabled() { return this.isSaving || !this.form.employeeId || this.isReadOnlyPaid; }

    get heldSalaryLabel() {
        return this.form.heldPayslipName
            ? `Final Month Withheld Salary (${this.form.heldPayslipName}) (₹)`
            : 'Final Month Withheld Salary (₹)';
    }

    get elDaysLabel() {
        const avail = this.form.elAvailableDays != null ? this.form.elAvailableDays : 0;
        return `EL Days (Avail: ${avail}, Cap 45)`;
    }

    get loanRecoveryLabel() {
        return this.form.loanName
            ? `Pending Loan Recovery (${this.form.loanName}) (₹)`
            : 'Pending Loan Recovery (₹)';
    }

    get calcTotalEarnings() {
        return (parseFloat(this.form.heldSalaryAmount || 0)
            + parseFloat(this.form.elEncashmentAmount || 0)
            + parseFloat(this.form.gratuityAmount || 0)
            + parseFloat(this.form.otherPayablesAmount || 0));
    }

    get calcTotalRecoveries() {
        return (parseFloat(this.form.noticeRecoveryAmount || 0)
            + parseFloat(this.form.loanRecoveryAmount || 0)
            + parseFloat(this.form.assetRecoveryAmount || 0)
            + parseFloat(this.form.tdsAmount || 0));
    }

    get calcNetSettlement() {
        return this.calcTotalEarnings - this.calcTotalRecoveries;
    }

    get formattedFormGross() { return this.formatNum(this.form.monthlyGross); }
    get formattedFormBasic() { return this.formatNum(this.form.monthlyBasic); }
    get formattedDailyRate() { return this.formatNum(this.form.dailyRate); }
    get formattedCalcEarnings() { return this.formatNum(this.calcTotalEarnings); }
    get formattedCalcRecoveries() { return this.formatNum(this.calcTotalRecoveries); }
    get formattedCalcNetAbs() { return this.formatNum(Math.abs(this.calcNetSettlement)); }

    get netBannerTitle() {
        return this.calcNetSettlement >= 0
            ? 'NET FULL & FINAL PAYABLE TO EMPLOYEE'
            : 'NET SHORTFALL / DUES RECOVERABLE FROM EMPLOYEE (CLAUSE 12.1 SET-OFF)';
    }

    get netBannerClass() {
        return this.calcNetSettlement >= 0
            ? 'net-banner net-payable slds-m-top_medium'
            : 'net-banner net-recoverable slds-m-top_medium';
    }

    handleOpenNewModal() {
        const todayStr = new Date().toISOString().split('T')[0];
        this.isEditingExisting = false;
        this.currentStatus = 'Draft';
        this.form = {
            settlementId: null,
            employeeId: '',
            resignationDate: todayStr,
            exitDate: todayStr,
            dailyRateBasis: 'Gross / 30',
            dailyRate: 0,
            heldSalaryAmount: 0,
            noticeRequiredDays: 90,
            noticeServedDays: 0,
            noticeWaivedDays: 0,
            noticeShortfallDays: 90,
            noticeRecoveryAmount: 0,
            elAvailableDays: 0,
            elEncashDays: 0,
            elEncashmentAmount: 0,
            gratuityYears: 0,
            gratuityAmount: 0,
            otherPayablesAmount: 0,
            loanRecoveryAmount: 0,
            assetRecoveryAmount: 0,
            tdsAmount: 0,
            remarks: ''
        };
        this.showWorksheetModal = true;
    }

    handleQuickInitiateExit(e) {
        const empId = e.currentTarget.dataset.id;
        this.handleOpenNewModal();
        const empOpt = this.employeeOptions.find(o => o.contactId === empId);
        this.form = {
            ...this.form,
            employeeId: empId,
            exitDate: (empOpt && empOpt.exitDate) ? empOpt.exitDate : this.form.exitDate
        };
        this.runPreviewCalculation();
    }

    handleEditSettlement(e) {
        const id = e.currentTarget.dataset.id;
        const row = this.settlements.find(s => s.id === id);
        if (!row) return;
        const empOpt = this.employeeOptions.find(o => o.contactId === row.employeeId);
        const monthlyGross = empOpt ? empOpt.monthlyGross : 0;
        const monthlyBasic = empOpt ? empOpt.monthlyBasic : 0;
        const rateBasis = row.dailyRateBasis || 'Gross / 30';
        const dailyRate = rateBasis === 'Basic / 30' ? (monthlyBasic / 30) : (monthlyGross / 30);

        this.isEditingExisting = true;
        this.currentStatus = row.status;
        this.form = {
            settlementId: row.id,
            employeeId: row.employeeId,
            resignationDate: row.resignationDate,
            exitDate: row.exitDate,
            dailyRateBasis: rateBasis,
            monthlyGross,
            monthlyBasic,
            dailyRate: Number(dailyRate.toFixed(2)),
            heldPayslipId: row.heldPayslipId,
            heldPayslipName: row.heldPayslipName,
            heldSalaryAmount: row.heldSalaryAmount,
            noticeRequiredDays: row.noticeRequiredDays,
            noticeServedDays: row.noticeServedDays,
            noticeWaivedDays: row.noticeWaivedDays,
            noticeShortfallDays: row.noticeShortfallDays,
            noticeRecoveryAmount: row.noticeRecoveryAmount,
            elAvailableDays: row.elAvailableDays,
            elEncashDays: row.elEncashDays,
            elEncashmentAmount: row.elEncashmentAmount,
            gratuityYears: row.gratuityYears,
            gratuityAmount: row.gratuityAmount,
            otherPayablesAmount: row.otherPayablesAmount,
            loanRecoveryAmount: row.loanRecoveryAmount,
            assetRecoveryAmount: row.assetRecoveryAmount,
            tdsAmount: row.tdsAmount,
            remarks: row.remarks || '',
            elEligible: row.elEncashDays > 0,
            gratuityEligible: row.gratuityYears >= 5
        };
        this.showWorksheetModal = true;
    }

    handleEmpChange(e) {
        const empId = e.detail.value;
        const empOpt = this.employeeOptions.find(o => o.contactId === empId);
        this.form = {
            ...this.form,
            employeeId: empId,
            exitDate: (empOpt && empOpt.exitDate) ? empOpt.exitDate : this.form.exitDate
        };
        this.runPreviewCalculation();
    }

    handleResignDateChange(e) {
        this.form = { ...this.form, resignationDate: e.target.value };
    }

    handleExitDateChange(e) {
        this.form = { ...this.form, exitDate: e.target.value };
    }

    handleRateBasisChange(e) {
        this.form = { ...this.form, dailyRateBasis: e.detail.value };
        if (this.form.employeeId) {
            this.runPreviewCalculation();
        }
    }

    handleRecalculate() {
        this.runPreviewCalculation();
    }

    runPreviewCalculation() {
        if (!this.form.employeeId) return;
        this.isSaving = true;
        calculateFnFPreview({
            employeeId: this.form.employeeId,
            resignationDate: this.form.resignationDate || null,
            exitDate: this.form.exitDate || null,
            dailyRateBasis: this.form.dailyRateBasis || 'Gross / 30'
        })
            .then(prev => {
                const existingId = this.form.settlementId;
                this.form = {
                    ...prev,
                    settlementId: existingId
                };
                this.isSaving = false;
            })
            .catch(err => {
                this.isSaving = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleNumFieldChange(e) {
        const fld = e.currentTarget.dataset.field;
        const val = parseFloat(e.target.value || 0);
        this.form = { ...this.form, [fld]: val };
    }

    handleIntFieldChange(e) {
        const fld = e.currentTarget.dataset.field;
        const val = parseInt(e.target.value || 0, 10);
        this.form = { ...this.form, [fld]: val };
    }

    handleElDaysChange(e) {
        let days = parseFloat(e.target.value || 0);
        if (days > 45) days = 45;
        if (days < 0) days = 0;
        const amt = Number((days * (this.form.dailyRate || 0)).toFixed(2));
        this.form = { ...this.form, elEncashDays: days, elEncashmentAmount: amt };
    }

    handleNoticeDaysChange(e) {
        const fld = e.currentTarget.dataset.field;
        const val = parseInt(e.target.value || 0, 10);
        const updated = { ...this.form, [fld]: val };
        const req = parseInt(updated.noticeRequiredDays || 0, 10);
        const srv = parseInt(updated.noticeServedDays || 0, 10);
        const waiv = parseInt(updated.noticeWaivedDays || 0, 10);
        const shortfall = Math.max(0, req - srv - waiv);
        const recAmt = Number((shortfall * (updated.dailyRate || 0)).toFixed(2));
        this.form = {
            ...updated,
            noticeShortfallDays: shortfall,
            noticeRecoveryAmount: recAmt
        };
    }

    handleRemarksChange(e) {
        this.form = { ...this.form, remarks: e.target.value };
    }

    handleSaveDraft() {
        this.isSaving = true;
        saveFnFSettlement({ payloadJson: JSON.stringify(this.form) })
            .then(() => {
                this.isSaving = false;
                this.showWorksheetModal = false;
                this.showToast('Saved', 'Full & Final Settlement saved successfully.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isSaving = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleApproveRow(e) {
        const id = e.currentTarget.dataset.id;
        this.isLoading = true;
        approveFnFSettlement({ settlementId: id })
            .then(() => {
                this.showToast('Approved', 'F&F Settlement approved and ready for payout.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isLoading = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleMarkPaidRow(e) {
        const id = e.currentTarget.dataset.id;
        this.isLoading = true;
        markFnFAsPaid({ settlementId: id })
            .then(() => {
                this.showToast('Settlement Paid', 'F&F marked Paid; Held payslip & Active loans settled automatically.', 'success');
                this.loadWorkspace();
            })
            .catch(err => {
                this.isLoading = false;
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleDownloadPDF(e) {
        const id = e.currentTarget.dataset.id;
        const row = this.settlements.find(s => s.id === id);
        getFnFPDFBase64({ settlementId: id })
            .then(b64 => {
                const binStr = window.atob(b64);
                const bytes = new Uint8Array(binStr.length);
                for (let i = 0; i < binStr.length; i++) bytes[i] = binStr.charCodeAt(i);
                const blob = new Blob([bytes], { type: 'application/pdf' });
                const url = URL.createObjectURL(blob);
                const a = document.createElement('a');
                a.href = url;
                a.download = `FnF_Settlement_${row ? row.name : id}.pdf`;
                document.body.appendChild(a);
                a.click();
                document.body.removeChild(a);
                URL.revokeObjectURL(url);
            })
            .catch(err => {
                this.showToast('Error', this.extractError(err), 'error');
            });
    }

    handleCloseModal() {
        this.showWorksheetModal = false;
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
