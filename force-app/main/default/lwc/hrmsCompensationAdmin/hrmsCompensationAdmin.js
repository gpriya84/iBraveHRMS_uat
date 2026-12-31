import { LightningElement, track } from 'lwc';
import getEmployeeDirectory from '@salesforce/apex/CompensationAdminController.getEmployeeDirectory';
import getEmployeeSalaryWorkspace from '@salesforce/apex/CompensationAdminController.getEmployeeSalaryWorkspace';
import saveSalaryRevision from '@salesforce/apex/CompensationAdminController.saveSalaryRevision';
import approveAndActivateSalaryRevision from '@salesforce/apex/CompensationAdminController.approveAndActivateSalaryRevision';
import sendAppraisalLetterEmail from '@salesforce/apex/CompensationAdminController.sendAppraisalLetterEmail';
import getDesignationOptions from '@salesforce/apex/CompensationAdminController.getDesignationOptions';
import updateEmployeeEpsPreference from '@salesforce/apex/CompensationAdminController.updateEmployeeEpsPreference';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class HrmsCompensationAdmin extends LightningElement {
    @track employees = [];
    @track filteredEmployees = [];
    @track selectedEmployee = null;
    @track salaryHistory = [];
    @track historyCount = 0;
    @track designationOptions = [];
    pfWageCeiling = 25000;

    @track searchKey = '';
    @track filterMode = 'all'; // 'all' or 'activeSalary'
    @track isLoadingDirectory = false;
    @track isLoadingWorkspace = false;
    @track isModalOpen = false;
    @track isEpsModalOpen = false;
    @track epsFormOptOut = false;
    @track epsFormPriorMember = false;
    @track isSaving = false;
    @track isEditMode = false;
    @track editingRevisionLabel = '';

    // Modal Form State
    @track modalData = {
        salaryId: null,
        contactId: null,
        annualGross: 0,
        basicPct: 60,
        hraPct: 50,
        isBasicManual: false,
        basicMonthly: 0,
        isHraManual: false,
        hraMonthly: 0,
        otherMonthly: 0,
        bucketMonthly: 0,
        variableAnnual: 0,
        variableFrequency: 'Monthly',
        healthAnnual: 12000,
        isGratuity: true,
        isUnrestrictedPf: false,
        activateImmediately: false,
        effectiveFromDate: '',
        cadence: 'Yearly Appraisal',
        reason: '',
        taxRegime: 'New Regime',
        appraisalType: 'Annual Appraisal',
        newDesignation: '',
        currentDesignation: ''
    };

    appraisalTypeOptions = [
        { label: 'Annual Appraisal (Salary Increment Only)', value: 'Annual Appraisal' },
        { label: 'Promotion with Appraisal (Role Elevation + Salary)', value: 'Promotion with Appraisal' },
        { label: 'Ad-hoc Revision / Market Correction', value: 'Ad-hoc Revision' }
    ];

    variableFrequencyOptions = [
        { label: 'Monthly (12 cycles / FY)', value: 'Monthly' },
        { label: 'Quarterly (Jun, Sep, Dec, Mar)', value: 'Quarterly' },
        { label: 'Half-Yearly (Sep, Mar)', value: 'Half-Yearly' },
        { label: 'Annual (March)', value: 'Annual' }
    ];

    cadenceOptions = [
        { label: 'Yearly Appraisal (Annual Performance Cycle)', value: 'Yearly Appraisal' },
        { label: 'Half-Yearly Appraisal (6-Month Fast-Track / Confirmation)', value: 'Half-Yearly Appraisal' },
        { label: 'Promotion & Role Elevation', value: 'Promotion' },
        { label: 'Ad-hoc Correction / Market Adjustment', value: 'Ad-hoc Correction' }
    ];

    taxRegimeOptions = [
        { label: 'New Tax Regime (Section 115BAC)', value: 'New Regime' },
        { label: 'Old Tax Regime', value: 'Old Regime' }
    ];

    connectedCallback() {
        this.loadEmployeeDirectory();
        this.loadDesignationOptions();
    }

    loadDesignationOptions() {
        getDesignationOptions()
            .then(data => {
                this.designationOptions = data || [];
            })
            .catch(() => { });
    }

    loadEmployeeDirectory() {
        this.isLoadingDirectory = true;
        getEmployeeDirectory()
            .then(data => {
                this.employees = data.map(e => ({
                    ...e,
                    formattedGross: this.formatCurrency(e.currentAnnualGross),
                    cssClass: 'emp-card'
                }));
                this.filterEmployees();
                this.isLoadingDirectory = false;

                // Auto-select first employee if none selected
                if (!this.selectedEmployee && this.employees.length > 0) {
                    this.selectEmployeeById(this.employees[0].contactId);
                }
            })
            .catch(error => {
                this.isLoadingDirectory = false;
                this.showToast('Error', 'Failed to load employee directory: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    handleSearchChange(event) {
        this.searchKey = event.target.value.toLowerCase();
        this.filterEmployees();
    }

    handleFilterMode(event) {
        this.filterMode = event.target.dataset.filter;
        this.filterEmployees();
    }

    get lblAllEmployees() {
        const count = this.employees ? this.employees.length : 0;
        return `All Active (${count})`;
    }

    get lblActiveSalary() {
        const count = this.employees ? this.employees.filter(e => e.activeSalaryId != null).length : 0;
        return `Active Salary (${count})`;
    }

    get btnAllVariant() {
        return this.filterMode === 'all' ? 'brand' : 'neutral';
    }

    get btnActiveSalaryVariant() {
        return this.filterMode === 'activeSalary' ? 'brand' : 'neutral';
    }

    filterEmployees() {
        let list = this.employees;
        if (this.filterMode === 'activeSalary') {
            list = list.filter(e => e.activeSalaryId != null);
        }

        if (!this.searchKey) {
            this.filteredEmployees = [...list];
        } else {
            this.filteredEmployees = list.filter(e =>
                (e.name && e.name.toLowerCase().includes(this.searchKey)) ||
                (e.employeeId && e.employeeId.toLowerCase().includes(this.searchKey)) ||
                (e.department && e.department.toLowerCase().includes(this.searchKey))
            );
        }
    }

    handleSelectEmployee(event) {
        const contactId = event.currentTarget.dataset.id;
        this.selectEmployeeById(contactId);
    }

    selectEmployeeById(contactId) {
        this.employees.forEach(e => {
            e.cssClass = (e.contactId === contactId) ? 'emp-card emp-card-selected' : 'emp-card';
        });
        this.filterEmployees();

        this.isLoadingWorkspace = true;
        getEmployeeSalaryWorkspace({ contactId: contactId })
            .then(payload => {
                this.pfWageCeiling = payload.activePfCeiling || 25000;
                this.selectedEmployee = {
                    ...payload.employee,
                    formattedGross: this.formatCurrency(payload.employee.currentAnnualGross)
                };

                this.salaryHistory = (payload.history || []).map(item => {
                    const isPending = !item.isActive && item.reasonForRevision && item.reasonForRevision.includes('[Pending Management Approval]');
                    return {
                        ...item,
                        isPendingApproval: isPending,
                        effectiveFromDisplay: item.effectiveFromDate ? item.effectiveFromDate : 'Not Set',
                        effectiveToDisplay: item.effectiveToDate ? item.effectiveToDate : 'Present',
                        reasonDisplay: item.reasonForRevision ? item.reasonForRevision : (item.versionType === 'Offer' ? 'Initial Offer' : 'Appraisal Revision'),
                        cardCss: item.isActive ? 'timeline-card timeline-card-active' : (isPending ? 'timeline-card timeline-card-pending' : 'timeline-card'),
                        badgeCss: item.isActive ? 'slds-badge slds-badge_inverse badge-active' : 'slds-badge slds-badge_lightest',
                        formattedGrossAnnual: this.formatCurrency(item.annualGross),
                        formattedGrossMonthly: this.formatCurrency(item.monthlyGross),
                        formattedBasicAnnual: this.formatCurrency(item.basicPayAnnual),
                        formattedBasicMonthly: this.formatCurrency(item.basicPayMonthly),
                        formattedNetAnnual: this.formatCurrency(item.netInHandAnnual),
                        formattedNetMonthly: this.formatCurrency(item.netInHandMonthly),
                        formattedCtcAnnual: this.formatCurrency(item.totalCtcAnnual),
                        formattedCtcMonthly: this.formatCurrency(item.totalCtcMonthly)
                    };
                });
                this.historyCount = this.salaryHistory.length;
                this.isLoadingWorkspace = false;
            })
            .catch(error => {
                this.isLoadingWorkspace = false;
                this.showToast('Error', 'Failed to load employee compensation details: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    // Modal Handlers
    handleOpenEpsModal() {
        if (!this.selectedEmployee) return;
        this.epsFormOptOut = this.selectedEmployee.epsOptOut === true;
        this.epsFormPriorMember = this.selectedEmployee.priorEpsMember === true;
        this.isEpsModalOpen = true;
    }

    handleCloseEpsModal() {
        this.isEpsModalOpen = false;
    }

    handleEpsOptOutToggle(event) {
        this.epsFormOptOut = event.target.checked;
    }

    handlePriorEpsToggle(event) {
        this.epsFormPriorMember = event.target.checked;
    }

    async handleSaveEpsPreference() {
        if (!this.selectedEmployee) return;
        this.isSaving = true;
        try {
            await updateEmployeeEpsPreference({
                contactId: this.selectedEmployee.contactId,
                epsOptOut: this.epsFormOptOut,
                priorEpsMember: this.epsFormPriorMember
            });
            this.isEpsModalOpen = false;
            this.showToast('EPS Setting Updated', 'Employee EPFO EPS status has been updated cleanly.', 'success');
            this.selectEmployeeById(this.selectedEmployee.contactId);
        } catch (error) {
            this.showToast('Update Error', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isSaving = false;
        }
    }

    handleOpenReviseModal() {
        if (!this.selectedEmployee) return;

        this.isEditMode = false;
        this.editingRevisionLabel = '';

        const today = new Date().toISOString().slice(0, 10);
        const curGross = this.selectedEmployee.currentAnnualGross || 0;
        const suggestedGross = curGross > 0 ? Math.round(curGross * 1.15) : 600000;

        this.modalData = {
            salaryId: null,
            contactId: this.selectedEmployee.contactId,
            annualGross: suggestedGross,
            basicPct: 60,
            hraPct: 50,
            isBasicManual: false,
            basicMonthly: 0,
            isHraManual: false,
            hraMonthly: 0,
            otherMonthly: 0,
            bucketMonthly: 0,
            variableAnnual: 0,
            variableFrequency: 'Monthly',
            healthAnnual: 12000,
            isGratuity: true,
            isUnrestrictedPf: false,
            activateImmediately: false,
            effectiveFromDate: today,
            cadence: 'Yearly Appraisal',
            reason: '',
            taxRegime: this.selectedEmployee.taxRegime || 'New Regime',
            appraisalType: 'Annual Appraisal',
            newDesignation: this.selectedEmployee.designation || '',
            currentDesignation: this.selectedEmployee.designation || ''
        };

        this.recalculateAnnexure();
        this.isModalOpen = true;
    }

    handleEditRevision(event) {
        const salaryId = event.target.dataset.id;
        if (!salaryId) return;

        const rev = this.salaryHistory.find(r => r.salaryId === salaryId);
        if (!rev) return;

        this.isEditMode = true;
        this.editingRevisionLabel = rev.revisionLabel || 'Revision';

        let cleanReason = rev.reasonForRevision || '';
        if (cleanReason.includes(' [Pending Management Approval]')) {
            cleanReason = cleanReason.replace(' [Pending Management Approval]', '');
        }
        if (cleanReason.includes(' [Management Approved & Active]')) {
            cleanReason = cleanReason.replace(' [Management Approved & Active]', '');
        }

        this.modalData = {
            salaryId: rev.salaryId,
            contactId: this.selectedEmployee.contactId,
            annualGross: rev.annualGross || 0,
            basicPct: rev.basicPct || 60,
            hraPct: rev.hraPct || 50,
            isBasicManual: rev.isBasicManual || false,
            basicMonthly: rev.basicPayMonthly || 0,
            isHraManual: rev.isHraManual || false,
            hraMonthly: rev.hraMonthly || 0,
            otherMonthly: rev.otherAllowancesMonthly || 0,
            bucketMonthly: rev.bucketMonthly || 0,
            variableAnnual: rev.variablePayAnnual || 0,
            variableFrequency: rev.variablePayFrequency || 'Monthly',
            healthAnnual: rev.healthInsuranceAnnual || 12000,
            isGratuity: (rev.gratuityAnnual != null && rev.gratuityAnnual > 0),
            isUnrestrictedPf: false,
            activateImmediately: rev.isActive === true,
            effectiveFromDate: rev.effectiveFromDate || new Date().toISOString().slice(0, 10),
            cadence: rev.cadence || 'Yearly Appraisal',
            reason: cleanReason,
            taxRegime: this.selectedEmployee.taxRegime || 'New Regime',
            appraisalType: rev.appraisalType || (rev.cadence === 'Promotion' ? 'Promotion with Appraisal' : 'Annual Appraisal'),
            newDesignation: rev.newDesignation || this.selectedEmployee.designation || '',
            currentDesignation: rev.currentDesignation || this.selectedEmployee.designation || ''
        };

        this.recalculateAnnexure();
        this.isModalOpen = true;
    }

    handleCloseReviseModal() {
        this.isModalOpen = false;
        this.isEditMode = false;
        this.editingRevisionLabel = '';
    }

    handleGrossChange(event) {
        this.modalData.annualGross = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleBasicPctChange(event) {
        const val = event.target.value;
        this.modalData.basicPct = (val !== '' && !isNaN(val)) ? parseFloat(val) : 0;
        this.modalData.isBasicManual = false;
        this.recalculateAnnexure();
    }

    handleHraPctChange(event) {
        const val = event.target.value;
        this.modalData.hraPct = (val !== '' && !isNaN(val)) ? parseFloat(val) : 0;
        this.modalData.isHraManual = false;
        this.recalculateAnnexure();
    }

    handleToggleActivateImmediately(event) {
        this.modalData.activateImmediately = event.target.checked;
    }

    handleToggleBasicManual(event) {
        this.modalData.isBasicManual = event.target.checked;
        this.recalculateAnnexure();
    }

    handleManualBasicChange(event) {
        this.modalData.basicMonthly = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleToggleHraManual(event) {
        this.modalData.isHraManual = event.target.checked;
        this.recalculateAnnexure();
    }

    handleManualHraChange(event) {
        this.modalData.hraMonthly = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleOtherChange(event) {
        this.modalData.otherMonthly = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleToggleUnrestrictedPf(event) {
        this.modalData.isUnrestrictedPf = event.target.checked;
        this.recalculateAnnexure();
    }

    handleHealthChange(event) {
        this.modalData.healthAnnual = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleToggleGratuity(event) {
        this.modalData.isGratuity = event.target.checked;
        this.recalculateAnnexure();
    }

    handleVariableChange(event) {
        this.modalData.variableAnnual = parseFloat(event.target.value) || 0;
        this.recalculateAnnexure();
    }

    handleVariableFrequencyChange(event) {
        this.modalData.variableFrequency = event.detail.value;
    }

    handleAppraisalTypeChange(event) {
        this.modalData.appraisalType = event.detail.value;
        if (this.modalData.appraisalType === 'Promotion with Appraisal') {
            this.modalData.cadence = 'Promotion';
            if (!this.modalData.newDesignation && this.selectedEmployee) {
                this.modalData.newDesignation = this.selectedEmployee.designation;
            }
        } else if (this.modalData.cadence === 'Promotion') {
            this.modalData.cadence = 'Yearly Appraisal';
        }
    }

    handleNewDesignationChange(event) {
        this.modalData.newDesignation = event.detail.value;
    }

    handleCadenceChange(event) {
        this.modalData.cadence = event.target.value;
        if (this.modalData.cadence === 'Promotion') {
            this.modalData.appraisalType = 'Promotion with Appraisal';
            if (!this.modalData.newDesignation && this.selectedEmployee) {
                this.modalData.newDesignation = this.selectedEmployee.designation;
            }
        }
    }

    handleEffectiveDateChange(event) {
        this.modalData.effectiveFromDate = event.target.value;
    }

    handleTaxRegimeChange(event) {
        this.modalData.taxRegime = event.target.value;
        this.recalculateAnnexure();
    }

    handleReasonChange(event) {
        this.modalData.reason = event.target.value;
    }

    recalculateAnnexure() {
        const annualGross = this.modalData.annualGross || 0;
        const monthlyGross = annualGross / 12;

        // 1. Basic Pay
        if (!this.modalData.isBasicManual) {
            this.modalData.basicMonthly = (monthlyGross * this.modalData.basicPct) / 100;
        }

        // 2. HRA
        if (!this.modalData.isHraManual) {
            this.modalData.hraMonthly = (this.modalData.basicMonthly * this.modalData.hraPct) / 100;
        }

        // 3. Bucket Allowance absorbs difference
        const other = this.modalData.otherMonthly || 0;
        this.modalData.bucketMonthly = Math.max(0, monthlyGross - this.modalData.basicMonthly - this.modalData.hraMonthly - other);

        // Force UI re-render
        this.modalData = { ...this.modalData };
    }

    // Modal Computed Getters
    get formattedNewGrossAnnual() {
        return this.formatCurrency(this.modalData.annualGross);
    }

    get incrementText() {
        const oldGross = this.selectedEmployee ? (this.selectedEmployee.currentAnnualGross || 0) : 0;
        if (oldGross <= 0) return 'New Structure';
        const diff = this.modalData.annualGross - oldGross;
        const pct = (diff / oldGross) * 100;
        return (pct >= 0 ? '+' : '') + pct.toFixed(1) + '% Increment';
    }

    get dispBasicMonthly() { return this.formatCurrency(this.modalData.basicMonthly); }
    get dispBasicAnnual() { return this.formatCurrency(this.modalData.basicMonthly * 12); }

    get dispHraMonthly() { return this.formatCurrency(this.modalData.hraMonthly); }
    get dispHraAnnual() { return this.formatCurrency(this.modalData.hraMonthly * 12); }

    get dispOtherAnnual() { return this.formatCurrency((this.modalData.otherMonthly || 0) * 12); }

    get dispBucketMonthly() { return this.formatCurrency(this.modalData.bucketMonthly); }
    get dispBucketAnnual() { return this.formatCurrency(this.modalData.bucketMonthly * 12); }

    get dispGrossMonthly() { return this.formatCurrency(this.modalData.annualGross / 12); }
    get dispGrossAnnual() { return this.formatCurrency(this.modalData.annualGross); }

    // Part B
    get displayPfCeiling() {
        return this.formatCurrency(this.pfWageCeiling || 25000);
    }

    get calcPfBase() {
        const ceiling = this.pfWageCeiling || 25000;
        return this.modalData.isUnrestrictedPf ? this.modalData.basicMonthly : Math.min(this.modalData.basicMonthly, ceiling);
    }
    get calcPfEmpMonthly() { return (this.calcPfBase * 0.12); }
    get dispPfEmpMonthly() { return this.formatCurrency(this.calcPfEmpMonthly); }
    get dispPfEmpAnnual() { return this.formatCurrency(this.calcPfEmpMonthly * 12); }

    get calcEsiEmpMonthly() {
        return (this.modalData.annualGross / 12 <= 21000) ? ((this.modalData.annualGross / 12) * 0.0075) : 0;
    }
    get dispEsiEmpMonthly() { return this.formatCurrency(this.calcEsiEmpMonthly); }
    get dispEsiEmpAnnual() { return this.formatCurrency(this.calcEsiEmpMonthly * 12); }

    get dispPtMonthly() { return '208.33'; }
    get dispPtAnnual() { return '2,500.00'; }

    get calcTdsMonthly() {
        const taxable = Math.max(0, this.modalData.annualGross - 75000);
        if (taxable <= 1200000) return 0;
        const tax = (taxable - 1200000) * 0.15;
        return (tax / 12);
    }
    get dispTdsMonthly() { return this.formatCurrency(this.calcTdsMonthly); }
    get dispTdsAnnual() { return this.formatCurrency(this.calcTdsMonthly * 12); }

    get calcTotalDeductionsMonthly() {
        return this.calcPfEmpMonthly + this.calcEsiEmpMonthly + 208.33 + this.calcTdsMonthly;
    }
    get dispTotalDeductionsMonthly() { return this.formatCurrency(this.calcTotalDeductionsMonthly); }
    get dispTotalDeductionsAnnual() { return this.formatCurrency(this.calcTotalDeductionsMonthly * 12); }

    get calcNetMonthly() {
        return (this.modalData.annualGross / 12) - this.calcTotalDeductionsMonthly;
    }
    get dispNetMonthly() { return this.formatCurrency(this.calcNetMonthly); }
    get dispNetAnnual() { return this.formatCurrency(this.calcNetMonthly * 12); }

    // Part C
    get calcPfErMonthly() { return (this.calcPfBase * 0.13); }
    get dispPfErMonthly() { return this.formatCurrency(this.calcPfErMonthly); }
    get dispPfErAnnual() { return this.formatCurrency(this.calcPfErMonthly * 12); }

    get calcEsiErMonthly() {
        return (this.modalData.annualGross / 12 <= 21000) ? ((this.modalData.annualGross / 12) * 0.0325) : 0;
    }
    get dispEsiErMonthly() { return this.formatCurrency(this.calcEsiErMonthly); }
    get dispEsiErAnnual() { return this.formatCurrency(this.calcEsiErMonthly * 12); }

    get dispHealthAnnual() { return this.formatCurrency(this.modalData.healthAnnual || 0); }

    get calcGratuityMonthly() {
        return this.modalData.isGratuity ? ((this.modalData.basicMonthly * 12 * 0.0481) / 12) : 0;
    }
    get dispGratuityMonthly() { return this.formatCurrency(this.calcGratuityMonthly); }
    get dispGratuityAnnual() { return this.formatCurrency(this.calcGratuityMonthly * 12); }

    get calcTotalCompanyMonthly() {
        return this.calcPfErMonthly + this.calcEsiErMonthly + ((this.modalData.healthAnnual || 0) / 12) + this.calcGratuityMonthly;
    }
    get dispTotalCompanyMonthly() { return this.formatCurrency(this.calcTotalCompanyMonthly); }
    get dispTotalCompanyAnnual() { return this.formatCurrency(this.calcTotalCompanyMonthly * 12); }

    get dispVariableAnnual() { return this.formatCurrency(this.modalData.variableAnnual || 0); }

    get calcCtcAnnual() {
        return this.modalData.annualGross + (this.calcTotalCompanyMonthly * 12) + (this.modalData.variableAnnual || 0);
    }
    get dispCtcMonthly() { return this.formatCurrency(this.calcCtcAnnual / 12); }
    get dispCtcAnnual() { return this.formatCurrency(this.calcCtcAnnual); }

    get isPromotion() {
        return this.modalData.appraisalType === 'Promotion with Appraisal' || this.modalData.cadence === 'Promotion';
    }

    get modalTitle() {
        if (this.isEditMode) {
            return `Edit Salary Revision (${this.editingRevisionLabel})`;
        }
        return '360° Comprehensive Compensation & Salary Revision Engine';
    }

    get modalSubtitle() {
        if (!this.selectedEmployee) return '';
        if (this.isEditMode) {
            return `Editing compensation parameters for: ${this.selectedEmployee.name} (${this.selectedEmployee.employeeId}) • Revision: ${this.editingRevisionLabel}`;
        }
        return `Revising compensation for: ${this.selectedEmployee.name} (${this.selectedEmployee.employeeId}) • Current Gross: ₹${this.selectedEmployee.formattedGross}`;
    }

    get approvalNoticeText() {
        return this.modalData.activateImmediately
            ? 'Activating immediately will archive previous active salary.'
            : 'Saves as draft revision. Management approval required before activation.';
    }

    get saveButtonLabel() {
        if (this.isEditMode) {
            return this.modalData.activateImmediately ? 'Update & Activate Salary' : 'Update Revision Record';
        }
        return this.modalData.activateImmediately ? 'Save & Activate Immediately' : 'Submit Revision for Approval';
    }

    handleSaveRevision() {
        if (!this.modalData.annualGross || this.modalData.annualGross <= 0) {
            this.showToast('Validation Error', 'Please enter a valid Annual Gross Salary.', 'warning');
            return;
        }

        if (this.isPromotion && (!this.modalData.newDesignation || !this.modalData.newDesignation.trim())) {
            this.showToast('Validation Error', 'Please enter the New Promoted Designation.', 'warning');
            return;
        }

        this.isSaving = true;
        const isEditing = this.isEditMode;
        saveSalaryRevision({ revisionJson: JSON.stringify(this.modalData) })
            .then(res => {
                this.isSaving = false;
                this.isModalOpen = false;
                this.isEditMode = false;
                this.editingRevisionLabel = '';
                const msg = res.message || (isEditing
                    ? 'Salary revision updated successfully.'
                    : (this.modalData.activateImmediately
                        ? 'Salary revision committed and activated successfully. Prior record archived.'
                        : 'Salary revision submitted for Management Approval (Current salary remains active).'));
                this.showToast('Success', msg, 'success');
                this.loadEmployeeDirectory();
                this.selectEmployeeById(this.modalData.contactId);
            })
            .catch(error => {
                this.isSaving = false;
                this.showToast('Error', 'Failed to save salary revision: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    handleApproveRevision(event) {
        const salaryId = event.target.dataset.id;
        if (!salaryId) return;

        this.isLoadingWorkspace = true;
        approveAndActivateSalaryRevision({ salaryId: salaryId })
            .then(res => {
                this.showToast('Approved', res.message || 'Salary revision approved and activated successfully.', 'success');
                this.loadEmployeeDirectory();
                this.selectEmployeeById(this.selectedEmployee.contactId);
            })
            .catch(error => {
                this.isLoadingWorkspace = false;
                this.showToast('Error', 'Failed to approve revision: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    handlePreviewLetter(event) {
        const salaryId = event.target.dataset.id;
        if (!salaryId) return;
        window.open('/apex/AppraisalLetterVF?id=' + encodeURIComponent(salaryId), '_blank');
    }

    handleSendLetter(event) {
        const salaryId = event.target.dataset.id;
        if (!salaryId) return;

        this.isLoadingWorkspace = true;
        sendAppraisalLetterEmail({ salaryId: salaryId })
            .then(res => {
                this.isLoadingWorkspace = false;
                this.showToast('Success', 'Appraisal Letter sent successfully to employee email.', 'success');
            })
            .catch(error => {
                this.isLoadingWorkspace = false;
                this.showToast('Error', 'Failed to send appraisal letter: ' + (error.body ? error.body.message : error.message), 'error');
            });
    }

    get hasNoHistory() {
        return !this.isLoadingWorkspace && (!this.salaryHistory || this.salaryHistory.length === 0);
    }

    formatCurrency(val) {
        if (!val || isNaN(val)) return '0.00';
        return Number(val).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
