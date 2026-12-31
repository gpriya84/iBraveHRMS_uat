import { LightningElement, track, wire } from 'lwc';
import getConfiguration from '@salesforce/apex/StatutoryConfigAdminController.getConfiguration';
import saveConfiguration from '@salesforce/apex/StatutoryConfigAdminController.saveConfiguration';
import initializeFromGovernmentStandards from '@salesforce/apex/StatutoryConfigAdminController.initializeFromGovernmentStandards';
import getAvailableFinancialYears from '@salesforce/apex/StatutoryConfigAdminController.getAvailableFinancialYears';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

const INDIAN_STATES = [
    'Tamil Nadu',
    'Andhra Pradesh',
    'Arunachal Pradesh',
    'Assam',
    'Bihar',
    'Chandigarh',
    'Chhattisgarh',
    'Dadra and Nagar Haveli and Daman and Diu',
    'Delhi',
    'Goa',
    'Gujarat',
    'Haryana',
    'Himachal Pradesh',
    'Jammu and Kashmir',
    'Jharkhand',
    'Karnataka',
    'Kerala',
    'Ladakh',
    'Lakshadweep',
    'Madhya Pradesh',
    'Maharashtra',
    'Manipur',
    'Meghalaya',
    'Mizoram',
    'Nagaland',
    'Odisha',
    'Puducherry',
    'Punjab',
    'Rajasthan',
    'Sikkim',
    'Telangana',
    'Tripura',
    'Uttar Pradesh',
    'Uttarakhand',
    'West Bengal',
    'Other'
].map(st => ({ label: st, value: st }));

export default class HrmsStatutoryConfigAdmin extends LightningElement {
    @track selectedYear = '2026-27';
    @track yearOptions = [];
    @track setting = {};
    @track taxSlabsNew = [];
    @track taxSlabsOld = [];
    @track ptSlabs = [];
    @track ptPeriodFilter = 'ALL';
    @track dynamicTaxFields = [];
    @track isLoading = false;
    @track source = 'CustomObject';
    @track showAddYearModal = false;
    @track newYearInput = '';

    connectedCallback() {
        this.loadYears();
        this.loadData();
    }

    async loadYears() {
        try {
            const years = await getAvailableFinancialYears();
            if (years && years.length > 0) {
                this.yearOptions = years.map(y => ({ label: 'FY ' + y, value: y }));
            } else {
                this.yearOptions = [
                    { label: 'FY 2025-26', value: '2025-26' },
                    { label: 'FY 2026-27', value: '2026-27' },
                    { label: 'FY 2027-28', value: '2027-28' }
                ];
            }
        } catch (e) {
            console.error('Error fetching FY options', e);
        }
    }

    async loadData() {
        this.isLoading = true;
        try {
            const data = await getConfiguration({ financialYear: this.selectedYear });
            if (data) {
                this.setting = Object.assign({}, data.setting);
                this.source = data.source || 'CustomObject';

                let idCounter = 1;
                this.taxSlabsNew = (data.taxSlabsNew || []).map(s => Object.assign({ tempId: 'new_' + idCounter++ }, s));
                this.taxSlabsOld = (data.taxSlabsOld || []).map(s => Object.assign({ tempId: 'old_' + idCounter++ }, s));
                this.ptSlabs = (data.ptSlabs || []).map(pt => {
                    const monthly = pt.PT_Monthly__c != null ? Number(pt.PT_Monthly__c) : 0;
                    let halfYearly = pt.PT_Half_Yearly__c != null ? Number(pt.PT_Half_Yearly__c) : null;
                    if (halfYearly == null && monthly > 0) {
                        halfYearly = Number((monthly * 6).toFixed(2));
                    } else if (halfYearly == null && pt.PT_Annual__c != null) {
                        halfYearly = Number((Number(pt.PT_Annual__c) / 2).toFixed(2));
                    }
                    return Object.assign({ 
                        tempId: 'pt_' + idCounter++,
                        Effective_Period__c: pt.Effective_Period__c || 'Full Year',
                        PT_Half_Yearly__c: halfYearly != null ? halfYearly : 0
                    }, pt);
                });

                this.dynamicTaxFields = (data.dynamicTaxFields || []).map(f => {
                    const currentVal = (this.setting && this.setting[f.apiName] !== undefined) ? this.setting[f.apiName] : null;
                    return {
                        ...f,
                        value: currentVal
                    };
                });
            }
        } catch (error) {
            this.showToast('Error', 'Failed to load statutory configuration: ' + (error.body ? error.body.message : error.message), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleYearChange(event) {
        this.selectedYear = event.detail.value;
        this.loadData();
    }

    handleFieldChange(event) {
        const field = event.target.dataset.field;
        let val = event.detail.value !== undefined ? event.detail.value : event.target.value;
        if (event.target.type === 'number') {
            val = val !== '' && val !== null && val !== undefined ? parseFloat(val) : null;
        } else if (event.target.type === 'checkbox' || event.target.type === 'toggle') {
            val = event.target.checked;
        }
        this.setting = { ...this.setting, [field]: val };
    }

    handleDynamicFieldChange(event) {
        const field = event.target.dataset.field;
        let val = event.detail.value !== undefined ? event.detail.value : event.target.value;
        if (event.target.type === 'number') {
            val = val !== '' && val !== null && val !== undefined ? parseFloat(val) : null;
        } else if (event.target.type === 'checkbox' || event.target.type === 'toggle') {
            val = event.target.checked;
        }
        this.setting = { ...this.setting, [field]: val };
        this.dynamicTaxFields = this.dynamicTaxFields.map(f => {
            if (f.apiName === field) {
                return { ...f, value: val };
            }
            return f;
        });
    }

    get hasDynamicFields() {
        return this.dynamicTaxFields && this.dynamicTaxFields.length > 0;
    }

    // Slab handlers
    handleSlabChange(event) {
        const index = parseInt(event.target.dataset.index, 10);
        const regime = event.target.dataset.regime;
        const field = event.target.dataset.field;
        let val = event.target.value;
        if (event.target.type === 'number') {
            val = val !== '' ? parseFloat(val) : null;
        }

        if (regime === 'new') {
            this.taxSlabsNew[index][field] = val;
        } else {
            this.taxSlabsOld[index][field] = val;
        }
    }

    handleAddSlabNew() {
        const nextSeq = this.taxSlabsNew.length + 1;
        const lastTo = this.taxSlabsNew.length > 0 ? (this.taxSlabsNew[this.taxSlabsNew.length - 1].Slab_To__c || 0) : 0;
        this.taxSlabsNew.push({
            tempId: 'new_' + Date.now(),
            Slab_Sequence__c: nextSeq,
            Slab_From__c: lastTo ? lastTo + 1 : 0,
            Slab_To__c: null,
            Tax_Rate__c: 0,
            Regime__c: 'New',
            Financial_Year__c: this.selectedYear
        });
    }

    handleAddSlabOld() {
        const nextSeq = this.taxSlabsOld.length + 1;
        const lastTo = this.taxSlabsOld.length > 0 ? (this.taxSlabsOld[this.taxSlabsOld.length - 1].Slab_To__c || 0) : 0;
        this.taxSlabsOld.push({
            tempId: 'old_' + Date.now(),
            Slab_Sequence__c: nextSeq,
            Slab_From__c: lastTo ? lastTo + 1 : 0,
            Slab_To__c: null,
            Tax_Rate__c: 0,
            Regime__c: 'Old',
            Financial_Year__c: this.selectedYear
        });
    }

    handleDeleteSlab(event) {
        const index = parseInt(event.target.dataset.index, 10);
        const regime = event.target.dataset.regime;
        if (regime === 'new') {
            this.taxSlabsNew.splice(index, 1);
            this.taxSlabsNew.forEach((s, idx) => { s.Slab_Sequence__c = idx + 1; });
        } else {
            this.taxSlabsOld.splice(index, 1);
            this.taxSlabsOld.forEach((s, idx) => { s.Slab_Sequence__c = idx + 1; });
        }
    }

    get stateOptions() {
        return INDIAN_STATES;
    }

    get periodOptions() {
        return [
            { label: 'Full Year', value: 'Full Year' },
            { label: 'H1 (Apr - Sep)', value: 'H1 (Apr - Sep)' },
            { label: 'H2 (Oct - Mar)', value: 'H2 (Oct - Mar)' }
        ];
    }

    // Period Filter Controls
    get filterAllVariant() {
        return this.ptPeriodFilter === 'ALL' ? 'brand' : 'neutral';
    }

    get filterH1Variant() {
        return this.ptPeriodFilter === 'FULL_H1' ? 'brand' : 'neutral';
    }

    get filterH2Variant() {
        return this.ptPeriodFilter === 'H2' ? 'brand' : 'neutral';
    }

    get labelFilterAll() {
        return `All Periods (${this.ptSlabs ? this.ptSlabs.length : 0})`;
    }

    get labelFilterH1() {
        const count = this.ptSlabs ? this.ptSlabs.filter(s => s.Effective_Period__c !== 'H2 (Oct - Mar)').length : 0;
        return `Full Year / H1 (${count})`;
    }

    get labelFilterH2() {
        const count = this.ptSlabs ? this.ptSlabs.filter(s => s.Effective_Period__c === 'H2 (Oct - Mar)').length : 0;
        return `H2 Revised (${count})`;
    }

    handleFilterPtAll() {
        this.ptPeriodFilter = 'ALL';
    }

    handleFilterPtH1() {
        this.ptPeriodFilter = 'FULL_H1';
    }

    handleFilterPtH2() {
        this.ptPeriodFilter = 'H2';
    }

    get displayedPtSlabs() {
        return (this.ptSlabs || []).map((item, actualIndex) => {
            const isH2 = item.Effective_Period__c === 'H2 (Oct - Mar)';
            return {
                ...item,
                actualIndex: actualIndex,
                isH2: isH2,
                rowClass: isH2 ? 'bg-h2-revision' : ''
            };
        }).filter(item => {
            if (this.ptPeriodFilter === 'H2') return item.isH2;
            if (this.ptPeriodFilter === 'FULL_H1') return !item.isH2;
            return true;
        });
    }

    get isPtEmptyInFilter() {
        return this.displayedPtSlabs.length === 0;
    }

    handleAddH2Revision() {
        const existingH2 = (this.ptSlabs || []).filter(s => s.Effective_Period__c === 'H2 (Oct - Mar)');
        if (existingH2.length > 0) {
            this.ptPeriodFilter = 'H2';
            this.showToast('H2 Revision Exists', 'H2 (Oct - Mar) revision slabs already exist. Switched view to H2 slabs so you can adjust them.', 'info');
            return;
        }

        const baseSlabs = (this.ptSlabs || []).filter(s => s.Effective_Period__c !== 'H2 (Oct - Mar)');
        if (baseSlabs.length === 0) {
            this.showToast('No Slabs Found', 'Please add Full Year slabs first before creating an H2 revision.', 'warning');
            return;
        }

        let idCounter = Date.now();
        const clonedH2 = baseSlabs.map(s => {
            return {
                ...s,
                tempId: 'pt_h2_' + idCounter++,
                Effective_Period__c: 'H2 (Oct - Mar)'
            };
        });

        this.ptSlabs = [...this.ptSlabs, ...clonedH2];
        this.ptPeriodFilter = 'H2';
        this.showToast(
            'H2 Revision Slabs Created',
            `Copied ${clonedH2.length} slab(s) into H2 (Oct - Mar). Adjust any revised rates and click "Save & Activate Rules".`,
            'success'
        );
    }

    // PT Handlers
    handlePtChange(event) {
        const index = parseInt(event.target.dataset.index, 10);
        const field = event.target.dataset.field;
        let val = event.detail.value !== undefined ? event.detail.value : event.target.value;
        if (event.target.type === 'number') {
            val = val !== '' && val !== null && val !== undefined ? parseFloat(val) : null;
        }
        this.ptSlabs[index][field] = val;

        // Auto-synchronize Monthly Deduction and Half-Yearly Total (6 months)
        if (field === 'PT_Monthly__c') {
            const monthlyVal = val != null ? val : 0;
            this.ptSlabs[index].PT_Half_Yearly__c = parseFloat((monthlyVal * 6).toFixed(2));
            this.ptSlabs[index].PT_Annual__c = parseFloat((monthlyVal * 12).toFixed(2));
        } else if (field === 'PT_Half_Yearly__c') {
            const halfYearlyVal = val != null ? val : 0;
            this.ptSlabs[index].PT_Monthly__c = parseFloat((halfYearlyVal / 6).toFixed(2));
            this.ptSlabs[index].PT_Annual__c = parseFloat((halfYearlyVal * 2).toFixed(2));
        }

        this.ptSlabs = [...this.ptSlabs];
    }

    handleAddPtSlab() {
        const defaultPeriod = this.ptPeriodFilter === 'H2' ? 'H2 (Oct - Mar)' : 'Full Year';
        this.ptSlabs.push({
            tempId: 'pt_' + Date.now(),
            State__c: 'Tamil Nadu',
            Effective_Period__c: defaultPeriod,
            Slab_From__c: 0,
            Slab_To__c: null,
            PT_Monthly__c: 0,
            PT_Half_Yearly__c: 0,
            PT_Annual__c: 0,
            Is_Active__c: true,
            Financial_Year__c: this.selectedYear
        });
        this.ptSlabs = [...this.ptSlabs];
    }

    handleDeletePtSlab(event) {
        const index = parseInt(event.target.dataset.index, 10);
        this.ptSlabs.splice(index, 1);
        this.ptSlabs = [...this.ptSlabs];
    }

    handleOpenAddYearModal() {
        this.newYearInput = '';
        this.showAddYearModal = true;
    }

    handleCloseAddYearModal() {
        this.showAddYearModal = false;
    }

    handleNewYearInputChange(event) {
        this.newYearInput = event.target.value;
    }

    handleConfirmAddYear() {
        const fy = (this.newYearInput || '').trim();
        if (!fy || !/^\d{4}-\d{2}$/.test(fy)) {
            this.showToast('Invalid Format', 'Please enter a valid Financial Year format like 2028-29', 'warning');
            return;
        }

        const exists = this.yearOptions.some(o => o.value === fy);
        if (!exists) {
            this.yearOptions = [...this.yearOptions, { label: 'FY ' + fy, value: fy }].sort((a, b) => a.value.localeCompare(b.value));
        }
        this.selectedYear = fy;
        this.showAddYearModal = false;
        this.loadData();
    }

    async handleSave() {
        this.isLoading = true;
        try {
            this.setting.Financial_Year__c = this.selectedYear;
            // Respect the user's toggle state! If undefined or null, default to true
            if (this.setting.Is_Active__c === undefined || this.setting.Is_Active__c === null) {
                this.setting.Is_Active__c = true;
            }

            // Strip client-side tempId before calling Apex
            const cleanSlabsNew = this.taxSlabsNew.map(s => {
                const copy = Object.assign({}, s);
                delete copy.tempId;
                return copy;
            });
            const cleanSlabsOld = this.taxSlabsOld.map(s => {
                const copy = Object.assign({}, s);
                delete copy.tempId;
                return copy;
            });
            const cleanPt = this.ptSlabs.map(p => {
                const copy = Object.assign({}, p);
                delete copy.tempId;
                return copy;
            });

            const res = await saveConfiguration({
                setting: this.setting,
                taxSlabsNew: cleanSlabsNew,
                taxSlabsOld: cleanSlabsOld,
                ptSlabs: cleanPt
            });

            if (res.success) {
                this.showToast('Success', res.message, 'success');
                await this.loadData();
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (error) {
            this.showToast('Error', 'Save failed: ' + (error.body ? error.body.message : error.message), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleResetStandards() {
        if (!confirm('Are you sure you want to reset this financial year to standard government norms? Any custom edits will be overwritten.')) {
            return;
        }
        this.isLoading = true;
        try {
            const res = await initializeFromGovernmentStandards({ financialYear: this.selectedYear });
            if (res.success) {
                this.showToast('Reset Complete', res.message, 'success');
                await this.loadData();
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', 'Reset failed: ' + (e.body ? e.body.message : e.message), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Live preview computations - Standard Ceiling
    get liveEmployeePf() {
        const ceiling = Number(this.setting?.PF_Wage_Ceiling__c) || 0;
        const rate = (Number(this.setting?.PF_Employee_Rate__c) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveEmployerEpf() {
        const ceiling = Number(this.setting?.PF_Wage_Ceiling__c) || 0;
        const rate = (Number(this.setting?.PF_Employer_EPF_Rate__c) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveEmployerEps() {
        const ceiling = Number(this.setting?.PF_Wage_Ceiling__c) || 0;
        const rate = (Number(this.setting?.PF_Employer_EPS_Rate__c) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveTotalPf() {
        const emp = parseFloat(this.liveEmployeePf) || 0;
        const empr = parseFloat(this.liveEmployerEpf) || 0;
        return (emp + empr).toFixed(2);
    }

    // Live preview computations - Revised Ceiling & Rates (Mid-Year)
    get hasRevisedCeiling() {
        return this.setting && this.setting.Revised_PF_Ceiling__c != null && Number(this.setting.Revised_PF_Ceiling__c) > 0;
    }

    get hasRevisedRates() {
        return this.setting && (
            this.setting.Revised_PF_Employee_Rate__c != null ||
            this.setting.Revised_PF_Employer_EPF_Rate__c != null ||
            this.setting.Revised_PF_Employer_EPS_Rate__c != null ||
            this.setting.Revised_PF_Admin_Rate__c != null ||
            this.setting.Revised_PF_DLI_Rate__c != null
        );
    }

    get hasRevisedCeilingOrRates() {
        return this.hasRevisedCeiling || this.hasRevisedRates;
    }

    get effectiveRevisedPfCeiling() {
        return this.setting?.Revised_PF_Ceiling__c || this.setting?.PF_Wage_Ceiling__c || 15000;
    }

    get effectiveRevisedPfEmpRate() {
        return this.setting?.Revised_PF_Employee_Rate__c != null ? this.setting.Revised_PF_Employee_Rate__c : (this.setting?.PF_Employee_Rate__c != null ? this.setting.PF_Employee_Rate__c : 12);
    }

    get effectiveRevisedPfEmprEpfRate() {
        return this.setting?.Revised_PF_Employer_EPF_Rate__c != null ? this.setting.Revised_PF_Employer_EPF_Rate__c : (this.setting?.PF_Employer_EPF_Rate__c != null ? this.setting.PF_Employer_EPF_Rate__c : 3.67);
    }

    get effectiveRevisedPfEmprEpsRate() {
        return this.setting?.Revised_PF_Employer_EPS_Rate__c != null ? this.setting.Revised_PF_Employer_EPS_Rate__c : (this.setting?.PF_Employer_EPS_Rate__c != null ? this.setting.PF_Employer_EPS_Rate__c : 8.33);
    }

    get effectivePfRevisionDateDisplay() {
        return this.setting?.PF_Rate_Revision_Effective_Date__c || this.setting?.Effective_From_Date__c || '';
    }

    get liveRevisedEmployeePf() {
        const ceiling = Number(this.effectiveRevisedPfCeiling) || 0;
        const rate = (Number(this.effectiveRevisedPfEmpRate) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveRevisedEmployerEpf() {
        const ceiling = Number(this.effectiveRevisedPfCeiling) || 0;
        const rate = (Number(this.effectiveRevisedPfEmprEpfRate) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveRevisedEmployerEps() {
        const ceiling = Number(this.effectiveRevisedPfCeiling) || 0;
        const rate = (Number(this.effectiveRevisedPfEmprEpsRate) || 0) / 100;
        return (ceiling * rate).toFixed(2);
    }

    get liveRevisedTotalPf() {
        const emp = parseFloat(this.liveRevisedEmployeePf) || 0;
        const empr = parseFloat(this.liveRevisedEmployerEpf) || 0;
        return (emp + empr).toFixed(2);
    }

    // ESIC preview computations
    get liveSampleEsicEmp() {
        const rate = (Number(this.setting?.ESIC_Employee_Rate__c) || 0.75) / 100;
        return (18000 * rate).toFixed(2);
    }

    get liveSampleEsicEmpr() {
        const rate = (Number(this.setting?.ESIC_Employer_Rate__c) || 3.25) / 100;
        return (18000 * rate).toFixed(2);
    }

    get hasRevisedEsic() {
        return this.setting && (
            (this.setting.Revised_ESIC_Wage_Ceiling__c != null && Number(this.setting.Revised_ESIC_Wage_Ceiling__c) > 0) ||
            this.setting.Revised_ESIC_Employee_Rate__c != null ||
            this.setting.Revised_ESIC_Employer_Rate__c != null
        );
    }

    get effectiveRevisedEsicCeiling() {
        return this.setting?.Revised_ESIC_Wage_Ceiling__c || this.setting?.ESIC_Wage_Ceiling__c || 21000;
    }

    get effectiveRevisedEsicEmpRate() {
        return this.setting?.Revised_ESIC_Employee_Rate__c != null ? this.setting.Revised_ESIC_Employee_Rate__c : (this.setting?.ESIC_Employee_Rate__c != null ? this.setting.ESIC_Employee_Rate__c : 0.75);
    }

    get effectiveRevisedEsicEmprRate() {
        return this.setting?.Revised_ESIC_Employer_Rate__c != null ? this.setting.Revised_ESIC_Employer_Rate__c : (this.setting?.ESIC_Employer_Rate__c != null ? this.setting.ESIC_Employer_Rate__c : 3.25);
    }

    get liveSampleRevisedEsicEmp() {
        const rate = (Number(this.effectiveRevisedEsicEmpRate) || 0) / 100;
        return (18000 * rate).toFixed(2);
    }

    get liveSampleRevisedEsicEmpr() {
        const rate = (Number(this.effectiveRevisedEsicEmprRate) || 0) / 100;
        return (18000 * rate).toFixed(2);
    }

    get isUnsavedTemplate() {
        return !this.setting || !this.setting.Id || this.source === 'MetadataDefaults';
    }

    get statusBadgeClass() {
        if (this.isUnsavedTemplate) {
            return 'slds-badge slds-theme_alt-inverse';
        }
        return this.setting && this.setting.Is_Active__c ? 'slds-badge slds-theme_success' : 'slds-badge slds-theme_warning';
    }

    get statusBadgeLabel() {
        if (this.isUnsavedTemplate) {
            return '○ Unsaved Template (Draft)';
        }
        return this.setting && this.setting.Is_Active__c ? `● Active for FY ${this.selectedYear}` : '○ Inactive / Past Year';
    }

    get dataSourceLabel() {
        return this.source === 'CustomObject' ? 'Custom Object (Saved In-Portal Setting)' : 'Default Government Standards (Template)';
    }

    get lastModifiedDisplay() {
        return this.setting && this.setting.LastModifiedDate ? new Date(this.setting.LastModifiedDate).toLocaleString() : 'Not yet saved to database';
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
