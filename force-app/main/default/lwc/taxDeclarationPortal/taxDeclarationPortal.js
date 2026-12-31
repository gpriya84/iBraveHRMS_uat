import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getActiveSalaryDetails from '@salesforce/apex/TaxDeclarationController.getActiveSalaryDetails';
import getMyTaxDeclaration from '@salesforce/apex/TaxDeclarationController.getMyTaxDeclaration';
import saveTaxDeclaration from '@salesforce/apex/TaxDeclarationController.saveTaxDeclaration';
import calculateTDS from '@salesforce/apex/TDSCalculationService.calculateTDS';

export default class TaxDeclarationPortal extends LightningElement {
    @track isLoading = true;
    @track isSubmitting = false;
    @track currentYear = '2025-26'; // Hardcoded for this demo, ideally dynamic

    @track salaryDetails;
    @track declaration = {
        Financial_Year__c: '2025-26',
        Rent_Paid_Annual__c: null,
        Section_80C_Total__c: null,
        Section_80D_Total__c: null,
        Home_Loan_Interest__c: null,
        Tax_Regime__c: '',
        Status__c: 'Draft'
    };

    @track calculationResult = null;

    get regimeOptions() {
        return [
            { label: 'Old Regime (With Exemptions/Deductions)', value: 'Old Regime' },
            { label: 'New Regime (Lower Rates, No Deductions)', value: 'New Regime' }
        ];
    }

    connectedCallback() {
        this.loadInitialData();
    }

    async loadInitialData() {
        try {
            this.isLoading = true;
            // 1. Fetch active salary
            this.salaryDetails = await getActiveSalaryDetails();
            
            // 2. Fetch existing declaration if any
            const existingDecl = await getMyTaxDeclaration({ year: this.currentYear });
            if (existingDecl) {
                this.declaration = { ...existingDecl };
            }
        } catch (error) {
            console.error('Error loading data', error);
            this.showToast('Error', 'Could not load your tax data. Please contact HR.', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleInputChange(event) {
        const field = event.target.dataset.field;
        this.declaration[field] = event.target.value;
    }

    handleRegimeChange(event) {
        this.declaration.Tax_Regime__c = event.detail.value;
    }

    async calculateTaxes() {
        if (!this.salaryDetails) return;
        
        try {
            this.isLoading = true;
            
            // Auto-save the declaration as Draft before calculating
            const savedDecl = await saveTaxDeclaration(this.declaration);
            this.declaration.Id = savedDecl.Id;
            
            this.calculationResult = await calculateTDS({ 
                salaryDetailsId: this.salaryDetails.Id, 
                taxDeclarationId: this.declaration.Id 
            });
            
            // Auto-select the recommended regime if not already selected
            if (!this.declaration.Tax_Regime__c) {
                this.declaration.Tax_Regime__c = this.calculationResult.recommendedRegime;
            }
            
        } catch (error) {
            console.error('Calculation Error', error);
            this.showToast('Calculation Error', error.body ? error.body.message : 'Unknown error', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async saveDeclaration() {
        if (!this.declaration.Tax_Regime__c) {
            this.showToast('Error', 'Please select a Tax Regime before submitting.', 'error');
            return;
        }
        
        try {
            this.isSubmitting = true;
            this.declaration.Status__c = 'Submitted';
            const savedDecl = await saveTaxDeclaration(this.declaration);
            this.declaration.Id = savedDecl.Id;
            
            this.showToast('Success', 'Your tax declaration has been submitted to HR.', 'success');
        } catch (error) {
            this.declaration.Status__c = 'Draft'; // Revert if failed
            console.error('Save Error', error);
            this.showToast('Error', 'Could not submit your declaration.', 'error');
        } finally {
            this.isSubmitting = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    // Formatter Getters
    get formattedGrossSalary() {
        if (!this.salaryDetails) return '0';
        const gross = this.salaryDetails.Gross_Salary_Annual__c || this.salaryDetails.Gross_Salary__c || this.salaryDetails.Total_CTC__c || 0;
        return Number(gross).toLocaleString('en-IN');
    }
    
    get formattedOldTax() {
        return this.calculationResult ? Number(this.calculationResult.oldRegimeTax).toLocaleString('en-IN') : '0';
    }
    
    get formattedNewTax() {
        return this.calculationResult ? Number(this.calculationResult.newRegimeTax).toLocaleString('en-IN') : '0';
    }
    
    get formattedMonthlyTds() {
        return this.calculationResult ? Number(this.calculationResult.recommendedMonthlyTDS).toLocaleString('en-IN', {maximumFractionDigits: 0}) : '0';
    }

    get oldRegimeClass() {
        if (!this.calculationResult) return 'regime-box';
        return this.calculationResult.recommendedRegime === 'Old Regime' ? 'regime-box recommended' : 'regime-box';
    }

    get newRegimeClass() {
        if (!this.calculationResult) return 'regime-box';
        return this.calculationResult.recommendedRegime === 'New Regime' ? 'regime-box recommended' : 'regime-box';
    }
}