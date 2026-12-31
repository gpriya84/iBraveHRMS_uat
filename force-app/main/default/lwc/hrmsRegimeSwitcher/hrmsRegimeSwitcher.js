import { LightningElement, api, track, wire } from 'lwc';
import getPortalTaxData from '@salesforce/apex/RegimeSwitcherController.getPortalTaxData';
import confirmAndLockRegime from '@salesforce/apex/RegimeSwitcherController.confirmAndLockRegime';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';

export default class HrmsRegimeSwitcher extends LightningElement {
    @track isLoading = true;
    @track error;
    @track portalData;
    @track comparison;

    @api financialYear = '2026-27';
    @track employeeName = '';
    @track employeeId = '';
    @track department = '';
    @track annualGross = 0;
    @track isRegimeLocked = false;
    @track isAprilWindow = true;
    @track currentRegime = 'New Regime';
    @track selectedRegime = 'New Regime';
    @track confirmedDateStr = '';
    @track lockBannerMessage = '';

    // Interactive custom assumptions (null on init so it pulls from saved declaration)
    @track custom80C = null;
    @track custom80D = null;
    @track customHomeLoan = null;
    @track customNps = null;
    @track customRent = null;
    @track customFreelance = null;
    @track customSavings = null;

    @track showInputs = true;
    @track hasAgreedToDeclaration = false;
    @track isSubmitting = false;

    connectedCallback() {
        this.loadTaxData();
    }

    @api
    reload() {
        this.custom80C = null;
        this.custom80D = null;
        this.customHomeLoan = null;
        this.customNps = null;
        this.customRent = null;
        return this.loadTaxData();
    }

    async loadTaxData() {
        try {
            this.isLoading = true;
            const res = await getPortalTaxData({
                financialYear: this.financialYear,
                custom80C: this.custom80C,
                custom80D: this.custom80D,
                customHomeLoan: this.customHomeLoan,
                customNps: this.customNps,
                customRent: this.customRent,
                customFreelance: this.customFreelance,
                customSavings: this.customSavings
            });

            if (res.success) {
                this.portalData = res;
                this.comparison = res.comparison;
                this.employeeName = res.employeeName;
                this.employeeId = res.employeeId;
                this.department = res.department;
                this.annualGross = res.annualGross;
                this.isRegimeLocked = res.isRegimeLocked;
                this.isAprilWindow = res.isAprilWindow;
                this.currentRegime = res.currentRegime;
                this.selectedRegime = res.currentRegime || res.comparison.recommendedRegime || 'New Regime';
                this.confirmedDateStr = res.confirmedDateStr;
                this.lockBannerMessage = res.lockBannerMessage;

                // Sync custom inputs from the effective inputs computed by Apex
                this.custom80C = res.input80C !== undefined && res.input80C !== null ? res.input80C : (res.declaration?.Section_80C_Total__c || 0);
                this.custom80D = res.input80D !== undefined && res.input80D !== null ? res.input80D : (res.declaration?.Section_80D_Total__c || 0);
                this.customHomeLoan = res.inputHomeLoan !== undefined && res.inputHomeLoan !== null ? res.inputHomeLoan : (res.declaration?.Home_Loan_Interest__c || 0);
                this.customNps = res.inputNps !== undefined && res.inputNps !== null ? res.inputNps : (res.declaration?.NPS_80CCD_1B__c || 0);
                this.customRent = res.inputRent !== undefined && res.inputRent !== null ? res.inputRent : (res.declaration?.Rent_Paid_Annual__c || 0);
                this.customFreelance = res.inputFreelance || 0;
                this.customSavings = res.inputSavings || 0;

                this.error = undefined;
            } else {
                this.error = res.error;
            }
        } catch (e) {
            console.error('Error fetching tax portal data:', e);
            this.error = e.body ? e.body.message : e.message;
        } finally {
            this.isLoading = false;
        }
    }

    // Toggle input accordion
    toggleInputSection() {
        this.showInputs = !this.showInputs;
    }

    get toggleInputIcon() {
        return this.showInputs ? 'utility:chevrondown' : 'utility:chevronright';
    }

    handleInputChange(event) {
        const field = event.target.name;
        const val = parseFloat(event.target.value) || 0;
        this[field] = val;
    }

    async handleRecalculate() {
        await this.loadTaxData();
        this.showToast('Recalculated', 'ClearTax comparison table updated based on your latest inputs.', 'info');
    }

    handleSelectOldRegime() {
        if (this.isRegimeLocked) return;
        this.selectedRegime = 'Old Regime';
        this.dispatchEvent(new CustomEvent('regimeselect', { detail: { regime: 'Old Regime' } }));
    }

    handleSelectNewRegime() {
        if (this.isRegimeLocked) return;
        this.selectedRegime = 'New Regime';
        this.dispatchEvent(new CustomEvent('regimeselect', { detail: { regime: 'New Regime' } }));
    }

    handleAgreementChange(event) {
        this.hasAgreedToDeclaration = event.target.checked;
    }

    get isOldSelected() {
        return this.selectedRegime === 'Old Regime';
    }

    get isNewSelected() {
        return this.selectedRegime === 'New Regime';
    }

    get isOldRecommended() {
        return this.comparison && this.comparison.recommendedRegime === 'Old Regime';
    }

    get isNewRecommended() {
        return this.comparison && this.comparison.recommendedRegime === 'New Regime';
    }

    get declarationAgreementText() {
        return `I confirm that I choose the ${this.selectedRegime} for Financial Year ${this.financialYear}. I understand that as per CBDT Section 115BAC, this choice is locked with my employer for the entire financial year.`;
    }

    get isConfirmDisabled() {
        return this.isRegimeLocked || !this.hasAgreedToDeclaration || this.isSubmitting;
    }

    async handleConfirmAndLock() {
        if (!this.hasAgreedToDeclaration) {
            this.showToast('Confirmation Required', 'Please check the agreement box before locking your tax regime.', 'warning');
            return;
        }

        try {
            this.isSubmitting = true;
            const res = await confirmAndLockRegime({
                regime: this.selectedRegime,
                financialYear: this.financialYear,
                sec80C: this.custom80C,
                sec80D: this.custom80D,
                homeLoan: this.customHomeLoan,
                nps: this.customNps,
                rentPaid: this.customRent
            });

            if (res.success) {
                this.showToast('Regime Confirmed & Locked', `You have successfully locked the ${this.selectedRegime} for FY ${this.financialYear}.`, 'success');
                await this.loadTaxData();
            }
        } catch (e) {
            console.error('Error locking regime:', e);
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isSubmitting = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    // Dynamic Class Getters
    get bannerClass() {
        return this.isRegimeLocked 
            ? 'lock-banner lock-banner-locked slds-m-top_small' 
            : 'lock-banner lock-banner-open slds-m-top_small';
    }

    get recommendationBannerClass() {
        return 'recommendation-banner slds-p-around_medium slds-radius';
    }

    get oldChoiceCardClass() {
        let base = 'regime-choice-card ';
        if (this.isOldSelected) base += 'choice-selected ';
        if (this.isOldRecommended) base += 'choice-recommended ';
        if (this.isRegimeLocked) base += 'choice-disabled ';
        return base;
    }

    get newChoiceCardClass() {
        let base = 'regime-choice-card ';
        if (this.isNewSelected) base += 'choice-selected ';
        if (this.isNewRecommended) base += 'choice-recommended ';
        if (this.isRegimeLocked) base += 'choice-disabled ';
        return base;
    }

    get oldTaxBadgeClass() {
        return this.isOldRecommended ? 'tax-badge tax-badge-winner' : 'tax-badge';
    }

    get newTaxBadgeClass() {
        return this.isNewRecommended ? 'tax-badge tax-badge-winner' : 'tax-badge';
    }

    // Number Formatters for ClearTax Table
    formatNum(val) {
        if (val === null || val === undefined) return '0';
        return Number(val).toLocaleString('en-IN', { maximumFractionDigits: 0 });
    }

    get formattedSalaryIncome() { return this.formatNum(this.comparison?.salaryIncome); }
    get formattedStdDeductionOld() { return this.formatNum(this.comparison?.stdDeductionOld); }
    get formattedStdDeductionNew() { return this.formatNum(this.comparison?.stdDeductionNew); }
    get formattedTaxableSalaryOld() { return this.formatNum(this.comparison?.taxableSalaryOld); }
    get formattedTaxableSalaryNew() { return this.formatNum(this.comparison?.taxableSalaryNew); }
    get formattedFreelanceIncome() { return this.formatNum(this.comparison?.freelanceIncome); }
    get formattedSavingsInterest() { return this.formatNum(this.comparison?.savingsInterest); }
    get formattedGrossTotalOld() { return this.formatNum(this.comparison?.grossTotalIncomeOld); }
    get formattedGrossTotalNew() { return this.formatNum(this.comparison?.grossTotalIncomeNew); }
    get formatted80C() { return this.formatNum(this.comparison?.sec80COld); }
    get formatted80D() { return this.formatNum(this.comparison?.sec80DOld); }
    get formattedHomeLoan() { return this.formatNum(this.comparison?.homeLoanInterestOld); }
    get formattedNps() { return this.formatNum(this.comparison?.npsOld); }
    get formatted80TTA() { return this.formatNum(this.comparison?.sec80TTAOld); }
    get formattedHraExempt() { return this.formatNum(this.comparison?.hraExemptionOld); }
    get formattedTotalDeductionsOld() { return this.formatNum(this.comparison?.totalDeductionsOld); }
    get formattedTaxableIncomeOld() { return this.formatNum(this.comparison?.taxableIncomeOld); }
    get formattedTaxableIncomeNew() { return this.formatNum(this.comparison?.taxableIncomeNew); }
    get formattedBasicTaxOld() { return this.formatNum(this.comparison?.basicTaxOld); }
    get formattedBasicTaxNew() { return this.formatNum(this.comparison?.basicTaxNew); }
    get formattedRebateOld() { return this.formatNum(this.comparison?.rebate87AOld); }
    get formattedRebateNew() { return this.formatNum(this.comparison?.rebate87ANew); }
    get formattedCessOld() { return this.formatNum(this.comparison?.cessOld); }
    get formattedCessNew() { return this.formatNum(this.comparison?.cessNew); }
    get formattedTotalTaxOld() { return this.formatNum(this.comparison?.totalTaxOld); }
    get formattedTotalTaxNew() { return this.formatNum(this.comparison?.totalTaxNew); }
    get formattedMonthlyTdsOld() { return this.formatNum(this.comparison?.monthlyTdsOld); }
    get formattedMonthlyTdsNew() { return this.formatNum(this.comparison?.monthlyTdsNew); }
}
