import { LightningElement, track, wire } from 'lwc';
import getAvailableFinancialYears from '@salesforce/apex/TaxDeclarationController.getAvailableFinancialYears';
import getDeclarationSummaryMetrics from '@salesforce/apex/TaxDeclarationController.getDeclarationSummaryMetrics';
import getDeclarationsForAdmin from '@salesforce/apex/TaxDeclarationController.getDeclarationsForAdmin';
import getDeclarationDetails from '@salesforce/apex/TaxDeclarationController.getDeclarationDetails';
import getCutoffPolicy from '@salesforce/apex/TaxDeclarationController.getCutoffPolicy';
import updateProofCutoffDate from '@salesforce/apex/TaxDeclarationController.updateProofCutoffDate';
import toggleEmployeeSubmissionUnlock from '@salesforce/apex/TaxDeclarationController.toggleEmployeeSubmissionUnlock';
import reviewAndApproveDeclaration from '@salesforce/apex/TaxDeclarationController.reviewAndApproveDeclaration';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';

export default class TaxDeclarationAdminReview extends LightningElement {
    @track selectedFinancialYear = '2026-27';
    @track financialYearOptions = [];
    @track selectedStatusFilter = 'All';
    @track searchKey = '';
    @track isLoading = false;

    // KPI Metrics
    @track metrics = {
        totalCount: 0,
        pendingCount: 0,
        approvedCount: 0,
        rejectedCount: 0,
        draftCount: 0,
        total80CClaimed: 0,
        total80DClaimed: 0
    };

    // Declarations list
    @track rawDeclarations = [];
    @track declarations = [];

    // Review Modal & Decision State
    @track isReviewModalOpen = false;
    @track selectedDetail = null;
    @track editValues = {
        elss: 0, ppf: 0, lic: 0, other80C: 0,
        medSelf: 0, medParents: 0,
        nps: 0, rentPaid: 0, homeLoanInt: 0
    };
    @track reviewerComments = '';
    @track selectedDecision = 'Approved';
    @track isSavingDecision = false;

    // Cut-off Policy Management State
    @track cutoffPolicy = null;
    @track isCutoffModalOpen = false;
    @track draftCutoffDate = '';
    @track isSavingCutoff = false;

    wiredMetricsResult;
    wiredDeclarationsResult;

    connectedCallback() {
        this.loadCutoffPolicy();
    }

    async loadCutoffPolicy() {
        if (!this.selectedFinancialYear) return;
        try {
            this.cutoffPolicy = await getCutoffPolicy({ financialYear: this.selectedFinancialYear });
        } catch (e) {
            console.error('Error loading cutoff policy', e);
        }
    }

    @wire(getAvailableFinancialYears)
    wiredYears({ data, error }) {
        if (data && data.length > 0) {
            this.financialYearOptions = data.map(y => ({ label: `FY ${y}`, value: y }));
            if (!this.selectedFinancialYear || !data.includes(this.selectedFinancialYear)) {
                this.selectedFinancialYear = data[0];
            }
        } else {
            this.financialYearOptions = [
                { label: 'FY 2026-27', value: '2026-27' },
                { label: 'FY 2025-26', value: '2025-26' }
            ];
        }
    }

    @wire(getDeclarationSummaryMetrics, { financialYear: '$selectedFinancialYear' })
    wiredMetrics(result) {
        this.wiredMetricsResult = result;
        const { data, error } = result;
        if (data) {
            this.metrics = data;
        } else if (error) {
            console.error('Error fetching metrics', error);
        }
    }

    @wire(getDeclarationsForAdmin, { 
        financialYear: '$selectedFinancialYear', 
        statusFilter: '$selectedStatusFilter', 
        searchKey: '$searchKey' 
    })
    wiredDeclarations(result) {
        this.wiredDeclarationsResult = result;
        const { data, error } = result;
        this.isLoading = false;
        if (data) {
            this.rawDeclarations = data;
            this.declarations = data.map(item => this.formatDeclarationRow(item));
        } else if (error) {
            console.error('Error fetching declarations', error);
            this.declarations = [];
        }
    }

    formatDeclarationRow(item) {
        const initials = item.employeeName 
            ? item.employeeName.split(' ').map(n => n[0]).join('').substring(0, 2).toUpperCase()
            : 'U';
        
        return {
            ...item,
            employeeInitials: initials,
            formatted80C: item.sec80CTotal ? item.sec80CTotal.toLocaleString('en-IN') : '0',
            formatted80D: item.sec80DTotal ? item.sec80DTotal.toLocaleString('en-IN') : '0',
            formattedOther: item.otherExemptionsTotal ? item.otherExemptionsTotal.toLocaleString('en-IN') : '0',
            hasProofs: item.proofCount > 0,
            regimeClass: item.taxRegime === 'New Regime' 
                ? 'slds-badge slds-theme_shade' 
                : 'slds-badge slds-badge_inverse'
        };
    }

    get hasDeclarations() {
        return this.declarations && this.declarations.length > 0;
    }

    // Filter pill class getters
    get allFilterClass() { return `pill-btn ${this.selectedStatusFilter === 'All' ? 'active' : ''}`; }
    get submittedFilterClass() { return `pill-btn ${this.selectedStatusFilter === 'Submitted' ? 'active active-amber' : ''}`; }
    get approvedFilterClass() { return `pill-btn ${this.selectedStatusFilter === 'Approved' ? 'active active-green' : ''}`; }
    get rejectedFilterClass() { return `pill-btn ${this.selectedStatusFilter === 'Rejected' ? 'active active-red' : ''}`; }
    get draftFilterClass() { return `pill-btn ${this.selectedStatusFilter === 'Draft' ? 'active' : ''}`; }

    // Handlers
    handleYearChange(event) {
        this.selectedFinancialYear = event.detail.value;
        this.isLoading = true;
        this.loadCutoffPolicy();
    }

    get formattedCutoffDate() {
        if (!this.cutoffPolicy || !this.cutoffPolicy.cutoffDate) return '10 Jan';
        return new Date(this.cutoffPolicy.cutoffDate + 'T00:00:00').toLocaleDateString('en-IN', {
            day: '2-digit', month: 'short', year: 'numeric'
        });
    }

    get cutoffBadgeLabel() {
        if (!this.cutoffPolicy) return 'Cut-off: 10 Jan';
        const suffix = this.cutoffPolicy.isCustomOverride ? ' (HR Adjusted)' : ' (Default)';
        return `Proof Cut-Off: ${this.formattedCutoffDate}${suffix}`;
    }

    handleOpenCutoffModal() {
        this.draftCutoffDate = this.cutoffPolicy ? this.cutoffPolicy.cutoffDate : '';
        this.isCutoffModalOpen = true;
    }

    handleCloseCutoffModal() {
        this.isCutoffModalOpen = false;
    }

    handleCutoffDateChange(event) {
        this.draftCutoffDate = event.detail.value;
    }

    async handleSaveCutoffDate() {
        this.isSavingCutoff = true;
        try {
            this.cutoffPolicy = await updateProofCutoffDate({
                financialYear: this.selectedFinancialYear,
                customCutoffDate: this.draftCutoffDate || null
            });
            this.isCutoffModalOpen = false;
            this.dispatchEvent(new ShowToastEvent({
                title: 'Cut-Off Date Updated',
                message: `FY ${this.selectedFinancialYear} proof deadline set to ${this.formattedCutoffDate}.`,
                variant: 'success'
            }));
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error Updating Cut-Off',
                message: e.body ? e.body.message : e.message,
                variant: 'error'
            }));
        } finally {
            this.isSavingCutoff = false;
        }
    }

    async handleResetDefaultCutoff() {
        this.draftCutoffDate = '';
        await this.handleSaveCutoffDate();
    }

    handleStatusFilter(event) {
        this.selectedStatusFilter = event.currentTarget.dataset.status;
        this.isLoading = true;
    }

    filterByPending() {
        this.selectedStatusFilter = 'Submitted';
        this.isLoading = true;
    }

    filterByApproved() {
        this.selectedStatusFilter = 'Approved';
        this.isLoading = true;
    }

    filterByRejected() {
        this.selectedStatusFilter = 'Rejected';
        this.isLoading = true;
    }

    handleSearchChange(event) {
        window.clearTimeout(this.searchTimeout);
        const searchVal = event.target.value;
        this.searchTimeout = setTimeout(() => {
            this.searchKey = searchVal;
            this.isLoading = true;
        }, 350);
    }

    async handleRefresh() {
        this.isLoading = true;
        await Promise.all([
            refreshApex(this.wiredMetricsResult),
            refreshApex(this.wiredDeclarationsResult)
        ]);
        this.isLoading = false;
        this.dispatchEvent(
            new ShowToastEvent({
                title: 'Refreshed',
                message: 'Tax declarations refreshed.',
                variant: 'info'
            })
        );
    }

    // Modal Review Handlers
    async handleOpenReview(event) {
        const decId = event.currentTarget.dataset.id;
        this.isLoading = true;
        try {
            const detail = await getDeclarationDetails({ declarationId: decId });
            if (detail) {
                const initials = detail.employeeName 
                    ? detail.employeeName.split(' ').map(n => n[0]).join('').substring(0, 2).toUpperCase()
                    : 'U';
                
                const dec = detail.declaration;
                const elss = Number(dec.ELSS__c) || 0;
                const ppf = Number(dec.PPF__c) || 0;
                const lic = Number(dec.LIC__c) || 0;
                const other80C = (dec.Other_80C_Investments__c !== undefined && dec.Other_80C_Investments__c !== null)
                    ? Number(dec.Other_80C_Investments__c)
                    : Math.max(0, (Number(dec.Section_80C_Total__c) || 0) - (elss + ppf + lic));
                const medSelf = Number(dec.Mediclaim_Self__c) || 0;
                const medParents = Number(dec.Mediclaim_Parents__c) || 0;
                const nps = Number(dec.NPS_80CCD_1B__c) || 0;
                const rentPaid = Number(dec.Rent_Paid_Annual__c) || 0;
                const homeLoanInt = Number(dec.Home_Loan_Interest__c) || 0;

                this.editValues = { elss, ppf, lic, other80C, medSelf, medParents, nps, rentPaid, homeLoanInt };

                let statusBadgeClass = 'slds-badge';
                if (dec.Status__c === 'Approved') statusBadgeClass = 'slds-badge slds-theme_success';
                else if (dec.Status__c === 'Rejected') statusBadgeClass = 'slds-badge slds-theme_error';
                else if (dec.Status__c === 'Submitted') statusBadgeClass = 'slds-badge slds-theme_warning';

                const formattedProofs = (detail.proofs || []).map(p => ({
                    ...p,
                    formattedSize: this.formatBytes(p.contentSize),
                    categoryLabel: p.category || 'GENERAL'
                }));

                this.selectedDetail = {
                    ...detail,
                    employeeInitials: initials,
                    statusBadgeClass: statusBadgeClass,
                    hasProofs: formattedProofs.length > 0,
                    proofCount: formattedProofs.length,
                    proofs: formattedProofs,
                    hasAuditTrail: Boolean(detail.reviewedByName),
                    hasOriginalSnapshot: Boolean(dec.Original_Claimed_Snapshot__c),
                    isUnlocked: dec.Admin_Override_Unlocked__c === true,
                    formattedReviewedDate: detail.reviewedDate 
                        ? new Date(detail.reviewedDate).toLocaleDateString('en-IN', {
                            year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit'
                          })
                        : ''
                };

                this.reviewerComments = detail.reviewerComments || '';
                this.selectedDecision = dec.Status__c === 'Rejected' ? 'Rejected' : 'Approved';
                this.isReviewModalOpen = true;
            }
        } catch (e) {
            console.error('Error fetching detail', e);
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error',
                    message: e.body ? e.body.message : e.message,
                    variant: 'error'
                })
            );
        } finally {
            this.isLoading = false;
        }
    }

    handleCloseModal() {
        this.isReviewModalOpen = false;
        this.selectedDetail = null;
    }

    setDecisionApproved() {
        this.selectedDecision = 'Approved';
    }

    setDecisionRejected() {
        this.selectedDecision = 'Rejected';
    }

    get approveButtonClass() {
        return `decision-btn btn-approve ${this.selectedDecision === 'Approved' ? 'selected' : ''}`;
    }

    get rejectButtonClass() {
        return `decision-btn btn-reject ${this.selectedDecision === 'Rejected' ? 'selected' : ''}`;
    }

    handleCommentsChange(event) {
        this.reviewerComments = event.target.value;
    }

    get editedTotal80C() {
        const sum = (this.editValues.elss || 0) + (this.editValues.ppf || 0) + (this.editValues.lic || 0) + (this.editValues.other80C || 0);
        return sum.toLocaleString('en-IN', { maximumFractionDigits: 0 });
    }

    get editedTotal80D() {
        const sum = (this.editValues.medSelf || 0) + (this.editValues.medParents || 0);
        return sum.toLocaleString('en-IN', { maximumFractionDigits: 0 });
    }

    get editableItemRows() {
        if (!this.selectedDetail || !this.selectedDetail.declaration) return [];
        const proofs = this.selectedDetail.proofs || [];
        const hasGenericUnclassified = proofs.some(p => !p.categoryLabel || p.categoryLabel === 'GENERAL');

        const defs = [
            { key: 'elss', label: 'ELSS Mutual Funds (80C)', cat: '80C_ELSS', limit: 'Part of ₹1.5L' },
            { key: 'ppf', label: 'Public Provident Fund (PPF)', cat: '80C_PPF', limit: 'Part of ₹1.5L' },
            { key: 'lic', label: 'Life Insurance Premium (LIC)', cat: '80C_LIC', limit: 'Part of ₹1.5L' },
            { key: 'other80C', label: 'Other 80C (Home Principal/NSC)', cat: '80C_OTHER', limit: 'Part of ₹1.5L' },
            { key: 'medSelf', label: 'Mediclaim Self/Family (80D)', cat: '80D_SELF', limit: 'Max ₹25,000' },
            { key: 'medParents', label: 'Mediclaim Parents (80D)', cat: '80D_PARENTS', limit: 'Max ₹50,000' },
            { key: 'nps', label: 'NPS Tier 1 (80CCD 1B)', cat: 'NPS_80CCD1B', limit: 'Max ₹50,000' },
            { key: 'rentPaid', label: 'Annual Rent Paid (HRA)', cat: 'HRA_RENT', limit: 'Sec 10(13A)' },
            { key: 'homeLoanInt', label: 'Home Loan Interest (Sec 24b)', cat: 'SEC24B_HOMELOAN', limit: 'Max ₹2,00,000' }
        ];

        return defs.map(d => {
            const catCount = proofs.filter(p => p.categoryLabel === d.cat).length;
            const value = Number(this.editValues[d.key]) || 0;
            let proofStatus = '—';
            let proofBadgeClass = 'slds-text-color_weak';
            let missingStrict = false;
            if (catCount > 0) {
                proofStatus = `✓ ${catCount} Proof(s)`;
                proofBadgeClass = 'slds-badge slds-theme_success';
            } else if (value > 0 && hasGenericUnclassified) {
                proofStatus = 'Legacy Unclassified';
                proofBadgeClass = 'slds-badge';
            } else if (value > 0) {
                proofStatus = '⚠️ No Proof';
                proofBadgeClass = 'slds-badge slds-theme_warning';
                missingStrict = true;
            }
            return { ...d, value, proofStatus, proofBadgeClass, missingStrict };
        });
    }

    handleEditAmountChange(event) {
        const key = event.currentTarget.dataset.key;
        const val = parseFloat(event.target.value) || 0;
        this.editValues = { ...this.editValues, [key]: val >= 0 ? val : 0 };
    }

    handleZeroUnprovenItems() {
        const updated = { ...this.editValues };
        let zeroedCount = 0;
        this.editableItemRows.forEach(r => {
            if (r.missingStrict && updated[r.key] > 0) {
                updated[r.key] = 0;
                zeroedCount++;
            }
        });
        this.editValues = updated;
        if (zeroedCount > 0 && !this.reviewerComments) {
            this.reviewerComments = 'Adjusted/disallowed items without supporting proofs per IT verification policy.';
        }
        this.dispatchEvent(new ShowToastEvent({
            title: zeroedCount > 0 ? 'Unproven Claims Zeroed' : 'Nothing to Zero',
            message: zeroedCount > 0 ? `Zeroed ${zeroedCount} claim(s) missing proof.` : 'All claimed items have attached proofs.',
            variant: zeroedCount > 0 ? 'info' : 'success'
        }));
    }

    async handleToggleUnlock() {
        if (!this.selectedDetail || !this.selectedDetail.declaration) return;
        this.isSavingDecision = true;
        try {
            const nextState = !this.selectedDetail.isUnlocked;
            const res = await toggleEmployeeSubmissionUnlock({
                declarationId: this.selectedDetail.declaration.Id,
                unlock: nextState
            });
            this.selectedDetail = { ...this.selectedDetail, isUnlocked: res };
            await Promise.all([
                refreshApex(this.wiredMetricsResult),
                refreshApex(this.wiredDeclarationsResult)
            ]);
            this.dispatchEvent(new ShowToastEvent({
                title: res ? 'Declaration Reopened' : 'Submission Re-Locked',
                message: res
                    ? 'Employee can now edit and attach missing proofs past the cut-off.'
                    : 'Cut-off lock restored for this employee.',
                variant: 'success'
            }));
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'Toggle Unlock Failed',
                message: e.body ? e.body.message : e.message,
                variant: 'error'
            }));
        } finally {
            this.isSavingDecision = false;
        }
    }

    async handleSubmitDecision() {
        if (!this.selectedDetail || !this.selectedDetail.declaration) return;
        this.isSavingDecision = true;

        try {
            await reviewAndApproveDeclaration({
                declarationId: this.selectedDetail.declaration.Id,
                newStatus: this.selectedDecision,
                comments: this.reviewerComments,
                elss: this.editValues.elss || 0,
                ppf: this.editValues.ppf || 0,
                lic: this.editValues.lic || 0,
                other80C: this.editValues.other80C || 0,
                medSelf: this.editValues.medSelf || 0,
                medParents: this.editValues.medParents || 0,
                nps: this.editValues.nps || 0,
                rentPaid: this.editValues.rentPaid || 0,
                homeLoanInt: this.editValues.homeLoanInt || 0
            });

            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Decision & Verified Amounts Saved',
                    message: `Declaration marked ${this.selectedDecision}. Remaining FY TDS will automatically use approved figures.`,
                    variant: 'success'
                })
            );

            this.isReviewModalOpen = false;
            await Promise.all([
                refreshApex(this.wiredMetricsResult),
                refreshApex(this.wiredDeclarationsResult)
            ]);

        } catch (e) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Failed to update declaration',
                    message: e.body ? e.body.message : e.message,
                    variant: 'error'
                })
            );
        } finally {
            this.isSavingDecision = false;
        }
    }

    formatBytes(bytes) {
        if (!bytes || bytes === 0) return '0 KB';
        const k = 1024;
        const sizes = ['Bytes', 'KB', 'MB', 'GB'];
        const i = Math.floor(Math.log(bytes) / Math.log(k));
        return parseFloat((bytes / Math.pow(k, i)).toFixed(1)) + ' ' + sizes[i];
    }
}
