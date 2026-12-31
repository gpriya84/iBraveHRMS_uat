import { LightningElement, track, wire } from 'lwc';
import getEmployeeDeclarationContext from '@salesforce/apex/TaxDeclarationController.getEmployeeDeclarationContext';
import saveDeclaration from '@salesforce/apex/TaxDeclarationController.saveDeclaration';
import tagAndLinkProofs from '@salesforce/apex/TaxDeclarationController.tagAndLinkProofs';
import linkExistingContactDocument from '@salesforce/apex/TaxDeclarationController.linkExistingContactDocument';
import removeProofLink from '@salesforce/apex/TaxDeclarationController.removeProofLink';
import getAvailableFinancialYears from '@salesforce/apex/TaxDeclarationController.getAvailableFinancialYears';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

const STEP1_80C_CONFIGS = [
    { field: 'ELSS__c', label: 'ELSS Mutual Funds (₹)', category: '80C_ELSS', hint: 'Part of ₹1,50,000 Sec 80C ceiling' },
    { field: 'PPF__c', label: 'Public Provident Fund (PPF) (₹)', category: '80C_PPF', hint: 'Part of ₹1,50,000 Sec 80C ceiling' },
    { field: 'LIC__c', label: 'Life Insurance Premium (LIC) (₹)', category: '80C_LIC', hint: 'Part of ₹1,50,000 Sec 80C ceiling' },
    { field: 'Other_80C_Investments__c', label: 'Home Loan Principal / Other 80C (₹)', category: '80C_OTHER', hint: 'NSC, Tuition Fees, Housing Principal' }
];

const STEP1_80D_CONFIGS = [
    { field: 'Mediclaim_Self__c', label: 'Mediclaim Self, Spouse & Children (₹)', category: '80D_SELF', hint: 'Up to ₹25,000' },
    { field: 'Mediclaim_Parents__c', label: 'Mediclaim Parents (₹)', category: '80D_PARENTS', hint: 'Up to ₹50,000 (Senior Citizen)' }
];

const STEP2_CONFIGS = [
    { field: 'Rent_Paid_Annual__c', label: 'Annual Rent Paid (HRA Exemption) (₹)', category: 'HRA_RENT', hint: 'Sec 10(13A) — Rent receipts required' },
    { field: 'Home_Loan_Interest__c', label: 'Home Loan Interest (Sec 24b) (₹)', category: 'SEC24B_HOMELOAN', hint: 'Max ₹2,00,000 — Interest certificate required' },
    { field: 'NPS_80CCD_1B__c', label: 'NPS Additional Tier 1 (80CCD 1B) (₹)', category: 'NPS_80CCD1B', hint: 'Max ₹50,000 — PRAN statement required' }
];

export default class HrmsTaxDeclarationForm extends LightningElement {
    @track currentStep = '1';
    @track declaration = {};
    @track cutoffPolicy = null;
    @track isLockedForEmployee = false;
    @track lockReason = '';
    @track proofs = [];
    @track reusableDocs = [];
    @track isLoading = false;
    @track financialYear = '';
    @track financialYearOptions = [];

    @wire(getAvailableFinancialYears)
    wiredYears({ data }) {
        if (data && data.length > 0) {
            this.financialYearOptions = data.map(y => ({ label: `FY ${y}`, value: y }));
            if (!this.financialYear || !data.includes(this.financialYear)) {
                this.financialYear = data[0];
                this.loadContext();
            }
        } else {
            this.financialYearOptions = [
                { label: 'FY 2026-27', value: '2026-27' },
                { label: 'FY 2025-26', value: '2025-26' }
            ];
            if (!this.financialYear) {
                this.financialYear = '2026-27';
                this.loadContext();
            }
        }
    }

    async loadContext() {
        if (!this.financialYear) return;
        this.isLoading = true;
        try {
            const ctx = await getEmployeeDeclarationContext({ financialYear: this.financialYear });
            if (ctx) {
                const dec = { ...(ctx.declaration || {}) };
                const base80C = (Number(dec.ELSS__c) || 0) + (Number(dec.PPF__c) || 0) + (Number(dec.LIC__c) || 0);
                if (dec.Other_80C_Investments__c === undefined || dec.Other_80C_Investments__c === null) {
                    dec.Other_80C_Investments__c = Math.max(0, (Number(dec.Section_80C_Total__c) || 0) - base80C);
                }
                const fields = [
                    'ELSS__c', 'PPF__c', 'LIC__c', 'Other_80C_Investments__c', 'Section_80C_Total__c',
                    'Mediclaim_Self__c', 'Mediclaim_Parents__c', 'Section_80D_Total__c',
                    'NPS_80CCD_1B__c', 'Rent_Paid_Annual__c', 'Home_Loan_Interest__c'
                ];
                fields.forEach(f => {
                    if (dec[f] === undefined || dec[f] === null) dec[f] = 0;
                });
                this.declaration = dec;
                this.cutoffPolicy = ctx.cutoffPolicy || null;
                this.isLockedForEmployee = ctx.isLockedForEmployee === true;
                this.lockReason = ctx.lockReason || '';
                this.proofs = ctx.proofs || [];
                this.reusableDocs = ctx.reusableDocs || [];
            }
        } catch (e) {
            this.showToast('Error Loading Declaration', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleYearChange(event) {
        this.financialYear = event.detail.value;
        this.currentStep = '1';
        this.loadContext();
    }

    get isStep1() { return this.currentStep === '1'; }
    get isStep2() { return this.currentStep === '2'; }
    get isStep3() { return this.currentStep === '3'; }
    get isStep4() { return this.currentStep === '4'; }

    get acceptedFormats() {
        return ['.pdf', '.png', '.jpg', '.jpeg'];
    }

    get declarationStatus() {
        return this.declaration && this.declaration.Status__c ? this.declaration.Status__c : 'Draft';
    }

    get isReadOnly() {
        return this.isLockedForEmployee || this.declarationStatus === 'Approved';
    }

    get hasDeclarationRecordId() {
        return Boolean(this.declaration && this.declaration.Id);
    }

    get showEnableUploadPrompt() {
        return !this.hasDeclarationRecordId && !this.isReadOnly;
    }

    get statusBadgeClass() {
        const s = this.declarationStatus;
        if (s === 'Approved') return 'slds-badge slds-theme_success';
        if (s === 'Rejected') return 'slds-badge slds-theme_error';
        if (s === 'Submitted') return 'slds-badge slds-theme_warning';
        return 'slds-badge';
    }

    get cutoffBannerText() {
        if (!this.cutoffPolicy || !this.cutoffPolicy.cutoffDate) return '';
        const d = new Date(this.cutoffPolicy.cutoffDate + 'T00:00:00').toLocaleDateString('en-IN', {
            day: '2-digit', month: 'short', year: 'numeric'
        });
        if (this.isReadOnly && this.lockReason) {
            return this.lockReason;
        }
        if (this.cutoffPolicy.isCutoffPassed && this.declaration.Admin_Override_Unlocked__c) {
            return `Reopened by HR Exception (Standard Cut-off: ${d}) — Submit updated proofs promptly.`;
        }
        return `Proof Submission Window Open Until ${d}. Supporting documents should be attached right below each declared item.`;
    }

    get cutoffBannerClass() {
        if (this.isReadOnly) {
            return 'cutoff-banner cutoff-locked slds-m-bottom_medium';
        }
        if (this.cutoffPolicy && this.cutoffPolicy.isCutoffPassed) {
            return 'cutoff-banner cutoff-override slds-m-bottom_medium';
        }
        return 'cutoff-banner cutoff-open slds-m-bottom_medium';
    }

    get hasReviewerFeedback() {
        return Boolean(this.declaration && this.declaration.Reviewer_Comments__c);
    }

    get hasAdminAdjustmentNote() {
        return Boolean(this.declaration && this.declaration.Admin_Adjusted__c && this.declaration.Original_Claimed_Snapshot__c);
    }

    get feedbackBannerClass() {
        return this.declarationStatus === 'Approved'
            ? 'slds-box slds-theme_success slds-p-around_small slds-m-bottom_medium slds-radius'
            : 'slds-box slds-theme_error slds-p-around_small slds-m-bottom_medium slds-radius';
    }

    get formattedReviewedDate() {
        if (!this.declaration || !this.declaration.Reviewed_Date__c) return '';
        return new Date(this.declaration.Reviewed_Date__c).toLocaleDateString('en-IN', {
            year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit'
        });
    }

    get hasProofs() { return this.proofs && this.proofs.length > 0; }
    get proofCount() { return this.proofs ? this.proofs.length : 0; }
    get selectedTaxRegime() { return this.declaration.Tax_Regime__c || 'New Regime'; }

    get total80C() {
        return (parseFloat(this.declaration.ELSS__c) || 0) +
               (parseFloat(this.declaration.PPF__c) || 0) +
               (parseFloat(this.declaration.LIC__c) || 0) +
               (parseFloat(this.declaration.Other_80C_Investments__c) || 0);
    }

    get total80D() {
        return (parseFloat(this.declaration.Mediclaim_Self__c) || 0) +
               (parseFloat(this.declaration.Mediclaim_Parents__c) || 0);
    }

    get formattedTotal80C() { return Number(this.total80C).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }
    get formattedTotal80D() { return Number(this.total80D).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }
    get formattedNps() { return Number(this.declaration.NPS_80CCD_1B__c || 0).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }
    get formattedRent() { return Number(this.declaration.Rent_Paid_Annual__c || 0).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }
    get formattedHomeLoan() { return Number(this.declaration.Home_Loan_Interest__c || 0).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }

    get step1Sec80CCards() { return this.buildCardList(STEP1_80C_CONFIGS); }
    get step1Sec80DCards() { return this.buildCardList(STEP1_80D_CONFIGS); }
    get step2Cards() { return this.buildCardList(STEP2_CONFIGS); }

    get checklistRows() {
        const all = [...STEP1_80C_CONFIGS, ...STEP1_80D_CONFIGS, ...STEP2_CONFIGS];
        return this.buildCardList(all).filter(c => c.value > 0 || c.hasAttached);
    }

    get hasChecklistRows() {
        return this.checklistRows.length > 0;
    }

    get missingProofCount() {
        return this.checklistRows.filter(r => r.missingProofWarning).length;
    }

    get hasMissingProofs() {
        return this.missingProofCount > 0;
    }

    get hasReusableDocs() {
        return this.reusableDocs && this.reusableDocs.length > 0;
    }

    get reusableDocOptions() {
        return (this.reusableDocs || []).map(d => ({
            label: `${d.title}${d.fileExtension ? '.' + d.fileExtension : ''} (${d.category || 'Saved'})`,
            value: d.documentId
        }));
    }

    buildCardList(configs) {
        return configs.map(cfg => {
            const val = parseFloat(this.declaration[cfg.field]) || 0;
            const catProofs = (this.proofs || [])
                .filter(p => p.category === cfg.category)
                .map(p => ({
                    ...p,
                    displayName: p.title + (p.fileExtension ? '.' + p.fileExtension : '')
                }));
            return {
                ...cfg,
                value: val,
                formattedValue: val.toLocaleString('en-IN', { maximumFractionDigits: 0 }),
                attachedProofs: catProofs,
                hasAttached: catProofs.length > 0,
                missingProofWarning: val > 0 && catProofs.length === 0,
                isRentCard: cfg.field === 'Rent_Paid_Annual__c'
            };
        });
    }

    handleFieldChange(event) {
        if (this.isReadOnly) return;
        const field = event.target.name;
        this.declaration[field] = event.target.type === 'number'
            ? (parseFloat(event.target.value) || 0)
            : event.target.value;
    }

    async handleInitializeDraftClick() {
        if (this.isReadOnly) return;
        this.isLoading = true;
        try {
            await this.saveDraft();
            this.showToast('Ready for Proof Upload', 'Draft initialized. You can now attach supporting receipts directly below each investment.', 'success');
        } finally {
            this.isLoading = false;
        }
    }

    async handleAmountBlur(event) {
        if (this.isReadOnly || this.hasDeclarationRecordId) return;
        const val = parseFloat(event.target.value) || 0;
        if (val > 0) {
            await this.saveDraft();
        }
    }

    handleRegimeSelected(event) {
        this.declaration.Tax_Regime__c = event.detail.regime;
    }

    async handleNext() {
        if (!this.isReadOnly && (this.currentStep === '1' || this.currentStep === '2')) {
            await this.saveDraft();
        }
        const nextStep = parseInt(this.currentStep, 10) + 1;
        this.currentStep = nextStep.toString();

        if (this.currentStep === '3') {
            setTimeout(() => {
                const switcher = this.template.querySelector('c-hrms-regime-switcher');
                if (switcher && switcher.reload) switcher.reload();
            }, 100);
        }
    }

    handleBack() {
        const prevStep = parseInt(this.currentStep, 10) - 1;
        this.currentStep = prevStep.toString();
    }

    async saveDraft() {
        if (this.isReadOnly) return;
        try {
            this.declaration.Section_80C_Total__c = this.total80C;
            this.declaration.Section_80D_Total__c = this.total80D;
            this.declaration.Financial_Year__c = this.financialYear;
            if (!this.declaration.Status__c) {
                this.declaration.Status__c = 'Draft';
            }
            const payload = this.buildCleanPayload();
            const resultId = await saveDeclaration({ dec: payload });
            this.declaration = { ...this.declaration, Id: resultId };
        } catch (e) {
            this.showToast('Notice', e.body ? e.body.message : e.message, 'warning');
        }
    }

    buildCleanPayload() {
        const payload = Object.assign({}, this.declaration);
        delete payload.attributes;
        delete payload.Reviewed_By__r;
        return payload;
    }

    async handleCategoryUploadFinished(event) {
        const categoryKey = event.currentTarget.dataset.category;
        const uploadedFiles = event.detail.files || [];
        const docIds = uploadedFiles.map(f => f.documentId).filter(Boolean);
        if (!this.declaration.Id || docIds.length === 0) return;

        this.isLoading = true;
        try {
            const res = await tagAndLinkProofs({
                declarationId: this.declaration.Id,
                categoryKey: categoryKey,
                contentDocumentIds: docIds
            });
            if (res) {
                this.proofs = res.proofs || [];
                const skipped = res.skippedDuplicates || 0;
                if (skipped > 0) {
                    this.showToast(
                        'Duplicate Prevented',
                        `${skipped} duplicate file(s) already attached under this section were skipped to avoid repeated uploads.`,
                        'warning'
                    );
                } else {
                    this.showToast('Proof Attached', 'Document saved to this investment and linked to your Employee record.', 'success');
                }
            }
        } catch (e) {
            this.showToast('Upload Tagging Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleReuseExistingDoc(event) {
        const categoryKey = event.currentTarget.dataset.category;
        const docId = event.detail.value;
        if (!docId || !this.declaration.Id) return;

        this.isLoading = true;
        try {
            this.proofs = await linkExistingContactDocument({
                declarationId: this.declaration.Id,
                contentDocumentId: docId,
                categoryKey: categoryKey
            });
            await this.loadContext();
            this.showToast('Existing File Linked', 'Linked existing employee document without re-uploading.', 'success');
        } catch (e) {
            this.showToast('Link Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleRemoveProof(event) {
        if (this.isReadOnly) return;
        const docId = event.currentTarget.dataset.docid;
        if (!docId || !this.declaration.Id) return;

        this.isLoading = true;
        try {
            this.proofs = await removeProofLink({
                declarationId: this.declaration.Id,
                contentDocumentId: docId
            });
            this.showToast('Detached', 'Proof removed from this declaration.', 'info');
            await this.loadContext();
        } catch (e) {
            this.showToast('Remove Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleSubmit() {
        if (this.isLoading || this.isReadOnly) return;
        this.isLoading = true;
        try {
            this.declaration.Status__c = 'Submitted';
            this.declaration.Section_80C_Total__c = this.total80C;
            this.declaration.Section_80D_Total__c = this.total80D;
            this.declaration.Financial_Year__c = this.financialYear;

            const resultId = await saveDeclaration({ dec: this.buildCleanPayload() });
            this.declaration.Id = resultId;
            await this.loadContext();

            this.showToast(
                'Declaration Submitted',
                `Your investment declaration and ${this.selectedTaxRegime} selection for FY ${this.financialYear} have been submitted to HR for verification.`,
                'success'
            );
            this.currentStep = '4';
        } catch (e) {
            this.showToast('Submission Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
