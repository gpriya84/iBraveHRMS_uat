import { LightningElement, track, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getPeriods from '@salesforce/apex/PayrollProcessingService.getPeriods';
import getDashboardData from '@salesforce/apex/PayrollProcessingService.getDashboardData';
import runPayroll from '@salesforce/apex/PayrollProcessingService.runPayroll';
import generateBankDisbursementData from '@salesforce/apex/PayrollProcessingService.generateBankDisbursementData';
import sendSinglePayslipEmail from '@salesforce/apex/PayrollProcessingService.sendSinglePayslipEmail';
import sendBatchPayslipEmails from '@salesforce/apex/PayrollProcessingService.sendBatchPayslipEmails';
import generatePayrollRegisterData from '@salesforce/apex/PayrollProcessingService.generatePayrollRegisterData';
import generateConsolidatedPayrollRegister from '@salesforce/apex/PayrollReportingService.generateConsolidatedPayrollRegister';
import generateStatutoryComplianceReport from '@salesforce/apex/PayrollReportingService.generateStatutoryComplianceReport';
import generateConsolidatedStatutoryComplianceReport from '@salesforce/apex/PayrollReportingService.generateConsolidatedStatutoryComplianceReport';
import updateSalaryHoldStatus from '@salesforce/apex/PayrollProcessingService.updateSalaryHoldStatus';
import releaseSingleEmployeeSalary from '@salesforce/apex/PayrollProcessingService.releaseSingleEmployeeSalary';
import markPayrollPeriodAsPaid from '@salesforce/apex/PayrollProcessingService.markPayrollPeriodAsPaid';
import setPartialSalaryHold from '@salesforce/apex/PayrollProcessingService.setPartialSalaryHold';
import clearPartialSalaryHold from '@salesforce/apex/PayrollProcessingService.clearPartialSalaryHold';
import settlePartialSalaryHold from '@salesforce/apex/PayrollProcessingService.settlePartialSalaryHold';
import getAdhocAdjustments from '@salesforce/apex/PayrollProcessingService.getAdhocAdjustments';
import saveAdhocAdjustment from '@salesforce/apex/PayrollProcessingService.saveAdhocAdjustment';
import deleteAdhocAdjustment from '@salesforce/apex/PayrollProcessingService.deleteAdhocAdjustment';
import prepareAndGetVariablePayouts from '@salesforce/apex/PayrollVariablePayService.prepareAndGetVariablePayouts';
import pullEmployeeVariablePayout from '@salesforce/apex/PayrollVariablePayService.pullEmployeeVariablePayout';
import approveVariablePayout from '@salesforce/apex/PayrollVariablePayService.approveVariablePayout';
import excludeVariablePayout from '@salesforce/apex/PayrollVariablePayService.excludeVariablePayout';
import deferVariablePayout from '@salesforce/apex/PayrollVariablePayService.deferVariablePayout';
import bulkApproveEligiblePayouts from '@salesforce/apex/PayrollVariablePayService.bulkApproveEligiblePayouts';

export default class PayrollDashboard extends NavigationMixin(LightningElement) {
    @track selectedPeriodId;
    @track showNewPeriodModal = false;
    @track showBankModal = false;
    @track showEmailModal = false;
    @track showHoldModal = false;
    @track showUnholdModal = false;
    @track showPaidModal = false;
    @track showSettleModal = false;
    @track showConsolidatedModal = false;
    @track showComplianceModal = false;
    @track showAdhocModal = false;
    @track showVariablePayModal = false;
    @track isLoadingVarPay = false;
    @track isSavingVarPay = false;
    @track varPayRows = [];
    @track varPayPeriodPaid = false;
    @track varPayTargetPeriods = [];
    @track varPayPullOptions = [];
    @track selectedPullEmpId = '';
    @track showDeferDialog = false;
    @track deferPayoutId = null;
    @track deferEmpName = '';
    @track deferTargetPeriodId = '';
    @track deferRemarks = '';
    @track adhocEmployeeId = null;
    @track adhocAdjustmentType = 'Bonus / Incentive';
    @track adhocAmount = 0;
    @track adhocRemarks = '';
    @track adhocList = [];
    @track isLoadingAdhoc = false;
    @track isSavingAdhoc = false;
    @track selectedComplianceReport = 'PF_ECR_TXT';
    @track complianceScope = 'SINGLE';
    @track isExportingCompliance = false;
    @track selectedFyFilter = 'ALL';
    @track consolidatedRangeMode = 'CURRENT_FY_YTD';
    @track consFromMonth = '4';
    @track consFromYear = String(new Date().getFullYear());
    @track consToMonth = String(new Date().getMonth() + 1);
    @track consToYear = String(new Date().getFullYear());
    @track consExcludeDraft = false;
    @track isExportingConsolidated = false;
    @track holdType = 'FULL'; // 'FULL' or 'PARTIAL'
    @track isEditingPartialHold = false;
    @track partialHoldAmount = 0;
    @track maxHoldableAmount = 0;
    @track settleTotalHeld = 0;
    @track settleReleaseAmount = 0;
    @track settleRetainAmount = 0;
    @track settleRemarks = '';
    @track settleTargetPeriodId = null;
    @track isSubmittingSettlement = false;
    @track selectedPayslipId = null;
    @track selectedEmployeeName = '';
    @track selectedHoldReason = 'Notice Period Settlement & Clearance';
    @track customHoldNotes = '';
    @track currentHoldReasonDisplay = '';
    @track sendEmailOnUnhold = true;
    @track isUpdatingHold = false;
    @track isMarkingPaid = false;
    @track isSendingBatchEmail = false;
    @track selectedBankFormat = 'EXCEL_REGISTER';
    @track isDownloadingBankFile = false;
    @track periods = [];
    rawPeriodRecords = [];
    @track payslips = [];
    @track isLoading = false;
    @track searchKey = '';
    @track statusFilter = 'All';
    @track pageSize = 10;
    @track currentPage = 1;
    wiredPeriodsResult;
    wiredPayslipsResult;

    pageSizeOptions = [
        { label: '10 per page', value: '10' },
        { label: '25 per page', value: '25' },
        { label: '50 per page', value: '50' },
        { label: 'Show All', value: '9999' }
    ];

    statusFilterOptions = [
        { label: 'All Employees', value: 'All' },
        { label: 'Active Employees', value: 'Active' },
        { label: 'Exited Employees', value: 'Exited' }
    ];

    bankFormatOptions = [
        { label: 'Bank Disbursement Schedule (Excel with Colored Header)', value: 'EXCEL_REGISTER' },
        { label: 'Generic NEFT / RTGS (CSV with Bank Name)', value: 'GENERIC_NEFT' },
        { label: 'HDFC Bank CMS Format (CSV)', value: 'HDFC_CMS' },
        { label: 'ICICI Bank Eazypay Format (CSV)', value: 'ICICI_EAZYPAY' }
    ];

    holdTypeOptions = [
        { label: 'Full Salary Hold (100% Disbursement Withheld - Notice/Exit)', value: 'FULL' },
        { label: 'Partial Amount Hold (Conditional Deduction - Asset/Damage)', value: 'PARTIAL' }
    ];

    holdReasonOptions = [
        { label: 'Notice Period Settlement & Clearance', value: 'Notice Period Settlement & Clearance' },
        { label: 'Company Asset / Laptop Pending Return', value: 'Company Asset / Laptop Pending Return' },
        { label: 'Company Asset / Laptop Damaged (Repair Deduction)', value: 'Company Asset / Laptop Damaged (Repair Deduction)' },
        { label: 'Leave / Attendance Discrepancy', value: 'Leave / Attendance Discrepancy' },
        { label: 'Performance / Disciplinary Review', value: 'Performance / Disciplinary Review' },
        { label: 'Other / Management Discretion', value: 'Other / Management Discretion' }
    ];

    monthNumberOptions = [
        { label: 'January', value: '1' }, { label: 'February', value: '2' },
        { label: 'March', value: '3' }, { label: 'April', value: '4' },
        { label: 'May', value: '5' }, { label: 'June', value: '6' },
        { label: 'July', value: '7' }, { label: 'August', value: '8' },
        { label: 'September', value: '9' }, { label: 'October', value: '10' },
        { label: 'November', value: '11' }, { label: 'December', value: '12' }
    ];

    complianceReportOptions = [
        { label: 'EPFO PF ECR 2.0 Upload File (.txt — #~# delimited)', value: 'PF_ECR_TXT' },
        { label: 'PF Monthly Challan & ECR Verification Sheet (.xls)', value: 'PF_ECR_XLS' },
        { label: 'ESIC Monthly Contribution Statement (.xls)', value: 'ESIC_XLS' },
        { label: 'Professional Tax (PT) State-Wise Schedule (.xls)', value: 'PT_XLS' },
        { label: 'TDS Section 192 Monthly & YTD Schedule (.xls)', value: 'TDS_XLS' }
    ];

    adhocTypeOptions = [
        { label: 'Bonus / Incentive (Taxable Gross Addition — Excludes EPF)', value: 'Bonus / Incentive' },
        { label: 'Expense Reimbursement (Non-Taxable Net Payout)', value: 'Expense Reimbursement' }
    ];

    get currentFyStartYear() {
        const now = new Date();
        return (now.getMonth() + 1) >= 4 ? now.getFullYear() : now.getFullYear() - 1;
    }

    get consolidatedRangeOptions() {
        const fyStart = this.currentFyStartYear;
        const prevStart = fyStart - 1;
        return [
            { label: `Current Financial Year Till Date (Apr ${fyStart} – Present)`, value: 'CURRENT_FY_YTD' },
            { label: `Last Financial Year (Apr ${prevStart} – Mar ${fyStart})`, value: 'LAST_FY' },
            { label: 'Custom Month & Year Range', value: 'CUSTOM' }
        ];
    }

    get consolidatedYearOptions() {
        const years = new Set([String(this.currentFyStartYear - 1), String(this.currentFyStartYear), String(this.currentFyStartYear + 1)]);
        this.rawPeriodRecords.forEach(p => {
            if (p.Year__c) years.add(String(p.Year__c));
        });
        return [...years].sort((a, b) => Number(b) - Number(a)).map(y => ({ label: y, value: y }));
    }

    get isCustomConsolidatedRange() {
        return this.consolidatedRangeMode === 'CUSTOM';
    }

    get isComplianceEcrTxt() {
        return this.selectedComplianceReport === 'PF_ECR_TXT';
    }

    get isComplianceRangeMode() {
        return !this.isComplianceEcrTxt && this.complianceScope === 'RANGE';
    }

    get selectedPeriodName() {
        const match = this.rawPeriodRecords.find(p => p.Id === this.selectedPeriodId);
        return match ? match.Name : 'Selected Period';
    }

    get complianceScopeOptions() {
        return [
            { label: `Single Payroll Month (${this.selectedPeriodName})`, value: 'SINGLE' },
            { label: 'Consolidated Date Range (Multi-Month / Quarterly / FY)', value: 'RANGE' }
        ];
    }

    get isPartialHoldSelected() {
        return this.holdType === 'PARTIAL';
    }

    @wire(getPeriods)
    wiredPeriods(result) {
        this.wiredPeriodsResult = result;
        const { error, data } = result;
        if (data) {
            this.rawPeriodRecords = data;
            this.periods = data.map(record => ({
                label: record.Name,
                value: record.Id
            }));
            if (!this.selectedPeriodId && this.periods.length > 0) {
                this.selectedPeriodId = this.periods[0].value;
            }
        } else if (error) {
            console.error('Error fetching periods', error);
        }
    }

    getPeriodSerial(periodRec) {
        if (!periodRec) return 0;
        const monthMap = {
            January: 1, February: 2, March: 3, April: 4, May: 5, June: 6,
            July: 7, August: 8, September: 9, October: 10, November: 11, December: 12
        };
        const y = Number(periodRec.Year__c) || 0;
        const m = monthMap[periodRec.Month__c] || 0;
        return y * 100 + m;
    }

    get settlePeriodOptions() {
        const sourcePeriod = this.rawPeriodRecords.find(p => p.Id === this.selectedPeriodId);
        const sourceSerial = this.getPeriodSerial(sourcePeriod);

        const openOtherPeriods = this.rawPeriodRecords.filter(
            p => p.Id !== this.selectedPeriodId && p.Status__c !== 'Paid' && p.Status__c !== 'Released'
        );

        const futurePeriods = sourceSerial > 0
            ? openOtherPeriods.filter(p => this.getPeriodSerial(p) > sourceSerial)
            : [];

        const candidates = futurePeriods
            .slice()
            .sort((a, b) => this.getPeriodSerial(a) - this.getPeriodSerial(b));

        const opts = candidates.map(p => ({
            label: `${p.Name}${p.Status__c ? ' (' + p.Status__c + ')' : ''}`,
            value: p.Id
        }));

        opts.push({ label: 'Next Payroll Run (Auto-Credit when next period is run)', value: 'AUTO_NEXT' });
        return opts;
    }

    @track processedPayslips = [];

    @wire(getDashboardData, { periodId: '$selectedPeriodId' })
    wiredPayslips(result) {
        this.wiredPayslipsResult = result;
        const { data, error } = result;
        this.isLoading = true;
        if (data) {
            this.processedPayslips = data.map(wrapper => {
                const ps = wrapper.ps;
                const emp = ps.Employee__r || {};

                // Calculate Age
                let age = '-';
                if (emp.Birthdate) {
                    const birthDate = new Date(emp.Birthdate);
                    const today = new Date();
                    age = today.getFullYear() - birthDate.getFullYear();
                    const m = today.getMonth() - birthDate.getMonth();
                    if (m < 0 || (m === 0 && today.getDate() < birthDate.getDate())) {
                        age--;
                    }
                }

                const totalDed = (ps.Total_Deductions__c != null)
                    ? ps.Total_Deductions__c
                    : ((ps.EPF_Employee__c || 0) + (ps.ESI_Employee__c || 0) + (ps.Professional_Tax__c || 0) + (ps.TDS__c || 0) + (ps.LWF__c || 0) + (ps.Loan_Advance__c || 0) + (ps.Hold_Salary__c || 0));

                const pfAdminVal = (ps.PF_Admin_Charges__c != null || ps.EDLI_Charges__c != null)
                    ? ((ps.PF_Admin_Charges__c || 0) + (ps.EDLI_Charges__c || 0)).toFixed(2)
                    : (Math.min(ps.Basic_Pay__c || 0, 15000) * 0.01).toFixed(2);

                const isFullHeld = wrapper.isSalaryHeld === true;
                const isPartHeld = wrapper.isPartialHold === true || (ps.Hold_Salary__c != null && ps.Hold_Salary__c > 0 && !isFullHeld);
                const holdAmt = (ps.Hold_Salary__c != null && ps.Hold_Salary__c > 0) ? ps.Hold_Salary__c : (wrapper.holdSalaryAmount || 0);
                const relAmt = wrapper.releasedAmount || 0;
                const retAmt = wrapper.retainedAmount || 0;
                const settlStatus = wrapper.settlementStatus || (isPartHeld ? 'Pending Assessment' : '');
                const canSettle = isPartHeld && settlStatus === 'Pending Assessment';
                const isSettled = isPartHeld && (settlStatus === 'Settled' || settlStatus === 'Fully Released' || settlStatus === 'Fully Retained');
                let settlementBadgeClass = 'slds-badge';
                if (settlStatus === 'Pending Assessment') {
                    settlementBadgeClass = 'slds-badge slds-theme_warning';
                } else if (settlStatus === 'Settled' || settlStatus === 'Fully Released') {
                    settlementBadgeClass = 'slds-badge slds-theme_success';
                } else if (settlStatus === 'Fully Retained') {
                    settlementBadgeClass = 'slds-badge slds-theme_error';
                }
                const heldRel = wrapper.heldSalaryRelease || 0;

                return {
                    ...ps,
                    EmployeeName: emp.Name,
                    SalaryType: emp.Salary_Type__c || 'Salary',
                    Gender: emp.GenderIdentity || emp.Gender__c || '-',
                    EmpID: emp.Employee_Id__c || '-',
                    FatherName: emp.Father_Name__c || '-',
                    DOJ: emp.Date_of_joining__c,
                    ExitDate: emp.Exit_Date__c,
                    Band: emp.Band__c || '-',
                    Department: emp.User_Department__c || '-',
                    Designation: emp.User_Designation__c || '-',
                    DirectIndirect: emp.Direct_Indirect_Emp__c || 'Direct',
                    Location: emp.Work_Location__c || '-',
                    PAN: emp.PAN_Number__c || '-',
                    TDSSection: '92B',
                    BankAccount: wrapper.bankAccount || '-',
                    IFSC: wrapper.ifsc || '-',
                    ESIC: emp.ESIC_Number__c || '-',
                    PF: emp.UAN_Number__c || '-',
                    DOB: emp.Birthdate,
                    Age: age,
                    // Standard Monthly Values
                    stdBasic: wrapper.stdBasic,
                    stdHRA: wrapper.stdHRA,
                    stdBucket: wrapper.stdBucket,
                    stdConveyance: wrapper.stdConveyance,
                    stdVariable: wrapper.stdVariable,
                    stdTotal: wrapper.stdTotal,
                    stdGross: wrapper.stdGross,
                    // Actual Values
                    holidayPay: wrapper.holidayPay,
                    compOffDays: wrapper.compOffDays,
                    salaryArrears: wrapper.salaryArrears,
                    arrearsRemarks: wrapper.arrearsRemarks,
                    actualTotal: wrapper.actualTotal,
                    pfBase: ps.Basic_Pay__c,
                    pfCappedBase: wrapper.pfCappedBase != null ? wrapper.pfCappedBase : Math.min(ps.Basic_Pay__c || 0, wrapper.effectivePfCeiling || 15000),
                    pfEmployer: ps.EPF_Employee__c,
                    pfAdminDLI: pfAdminVal,
                    esiEligibility: ps.Actual_Gross_Salary__c <= 21000 ? 'Yes' : 'No',
                    esicEmployer: ps.ESI_Employer_Contribution__c,
                    dashCTC: ps.CTC__c,
                    esicEmployee: ps.ESI_Employee__c,
                    pfEmployee: ps.EPF_Employee__c,
                    vpf: 0,
                    tds: ps.TDS__c,
                    pt: ps.Professional_Tax__c != null ? ps.Professional_Tax__c : 0,
                    loan: ps.Loan_Advance__c != null ? ps.Loan_Advance__c : 0,
                    lwf: ps.LWF__c != null ? ps.LWF__c : 0,
                    totalB: totalDed,
                    totalAB: ps.Net_Payable__c,
                    holdSalary: ps.Hold_Salary__c != null ? ps.Hold_Salary__c : 0,
                    netPay: ps.Net_Payable__c,
                    pfApplicable: 'Yes',
                    esiApplicable: ps.Actual_Gross_Salary__c <= 21000 ? 'Yes' : 'No',
                    emailStatus: wrapper.emailStatus || 'Pending',
                    emailError: wrapper.emailError,
                    emailBadgeClass: wrapper.emailStatus === 'Delivered'
                        ? 'slds-badge slds-theme_success'
                        : (wrapper.emailStatus === 'Failed' ? 'slds-badge slds-theme_error' : 'slds-badge'),
                    payrollStatus: wrapper.payrollStatus,

                    // Salary Hold & Release Controls (PAY-29, PAY-30, PAY-32, PAY-33)
                    isSalaryHeld: wrapper.isSalaryHeld === true,
                    holdReason: wrapper.holdReason || (wrapper.isSalaryHeld === true ? 'Held by Management' : ''),
                    holdDate: wrapper.holdDate,
                    releaseStatus: wrapper.releaseStatus || (wrapper.isSalaryHeld === true ? 'Held' : 'Under Review'),
                    releaseStatusDisplay: wrapper.releaseStatus || (wrapper.isSalaryHeld === true ? 'Held' : 'Under Review'),
                    releaseBadgeClass: (wrapper.releaseStatus === 'Released')
                        ? 'slds-badge slds-theme_success font-semibold'
                        : (wrapper.releaseStatus === 'Paid')
                            ? 'slds-badge slds-theme_info font-semibold'
                            : (wrapper.isSalaryHeld === true || wrapper.releaseStatus === 'Held' ? 'slds-badge slds-theme_warning font-semibold' : 'slds-badge slds-theme_alt-inverse font-semibold'),
                    isNoticePeriod: wrapper.isNoticePeriod === true,
                    exitDateDisplay: wrapper.exitDate || '-',
                    sendEmailTitle: wrapper.isSalaryHeld === true ? 'Salary is on Hold (Email Blocked)' : 'Send / Resend Payslip Email',

                    // Partial Hold & Settlement Tracking
                    isPartialHold: isPartHeld,
                    holdSalaryAmount: holdAmt,
                    releasedAmount: relAmt,
                    retainedAmount: retAmt,
                    settlementStatus: settlStatus,
                    settlementRemarks: wrapper.settlementRemarks || '',
                    settlementDate: wrapper.settlementDate,
                    settlementPeriodName: wrapper.settlementPeriodName || '',
                    heldSalaryRelease: heldRel,
                    hasHeldSalaryRelease: heldRel > 0,
                    canSettleHold: canSettle,
                    canEditPartialHold: canSettle && wrapper.releaseStatus !== 'Paid',
                    isSettled: isSettled,
                    settlementBadgeClass: settlementBadgeClass,

                    // Module 5: Ad-Hoc Bonus & Reimbursements
                    adhocBonus: wrapper.adhocBonus || 0,
                    reimbursementAmount: wrapper.reimbursementAmount || 0,
                    hasReimbursement: (wrapper.reimbursementAmount || 0) > 0,
                    adhocRemarks: wrapper.adhocRemarks || '',
                    canEditAdhoc: wrapper.releaseStatus !== 'Paid',

                    // EPS Opt-Out / Exclusion Status
                    epsExcluded: wrapper.epsExcluded === true,
                    epsStatusReason: wrapper.epsStatusReason || 'Active EPS Member'
                };
            });
            this.isLoading = false;
        } else if (error) {
            this.showToast('Error', 'Error fetching payslips: ' + (error.body ? error.body.message : error), 'error');
            this.isLoading = false;
            this.processedPayslips = [];
        } else {
            this.isLoading = false;
            this.processedPayslips = [];
        }
    }

    getPeriodFinancialYear(periodRec) {
        if (!periodRec) return '';
        const monthMap = {
            January: 1, February: 2, March: 3, April: 4, May: 5, June: 6,
            July: 7, August: 8, September: 9, October: 10, November: 11, December: 12
        };
        const y = Number(periodRec.Year__c) || 0;
        const m = monthMap[periodRec.Month__c] || 0;
        if (!y || !m) return '';
        const startY = m >= 4 ? y : y - 1;
        const endShort = String(startY + 1).slice(-2);
        return `${startY}-${endShort}`;
    }

    get fyFilterOptions() {
        const fys = new Set();
        this.rawPeriodRecords.forEach(p => {
            const fy = this.getPeriodFinancialYear(p);
            if (fy) fys.add(fy);
        });
        const sorted = [...fys].sort((a, b) => b.localeCompare(a));
        return [
            { label: 'All Financial Years', value: 'ALL' },
            ...sorted.map(fy => {
                const startY = Number(fy.split('-')[0]);
                return { label: `FY ${fy} (Apr ${startY} – Mar ${startY + 1})`, value: fy };
            })
        ];
    }

    get periodOptions() {
        if (!this.rawPeriodRecords || this.rawPeriodRecords.length === 0) {
            return this.periods;
        }
        const filtered = this.selectedFyFilter === 'ALL'
            ? this.rawPeriodRecords
            : this.rawPeriodRecords.filter(p => this.getPeriodFinancialYear(p) === this.selectedFyFilter);
        return filtered
            .slice()
            .sort((a, b) => this.getPeriodSerial(b) - this.getPeriodSerial(a))
            .map(record => ({
                label: `${record.Name}${record.Status__c ? ' [' + record.Status__c + ']' : ''}`,
                value: record.Id
            }));
    }

    handleFyFilterChange(event) {
        this.selectedFyFilter = event.detail.value;
        const opts = this.periodOptions;
        if (opts.length > 0 && !opts.some(o => o.value === this.selectedPeriodId)) {
            this.selectedPeriodId = opts[0].value;
        }
    }

    get consolidatedMatchedPeriodsSummary() {
        const fSer = (Number(this.consFromYear) * 100) + Number(this.consFromMonth);
        const tSer = (Number(this.consToYear) * 100) + Number(this.consToMonth);
        const matched = this.rawPeriodRecords
            .filter(p => {
                if (this.consExcludeDraft && p.Status__c !== 'Paid' && p.Status__c !== 'Released') return false;
                const s = this.getPeriodSerial(p);
                return s >= fSer && s <= tSer;
            })
            .sort((a, b) => this.getPeriodSerial(a) - this.getPeriodSerial(b));
        if (matched.length === 0) {
            return 'No payroll periods match this date range.';
        }
        return `${matched.length} period(s): ${matched.map(p => p.Name).join(', ')}`;
    }

    get isRunDisabled() {
        return !this.selectedPeriodId || this.isLoading;
    }

    handleNewPeriod() {
        this.showNewPeriodModal = true;
    }

    handleCancelModal() {
        this.showNewPeriodModal = false;
    }

    handlePeriodCreated() {
        this.showNewPeriodModal = false;
        this.showToast('Success', 'Payroll Period Created', 'success');
        return refreshApex(this.wiredPeriodsResult);
    }

    handlePeriodChange(event) {
        this.selectedPeriodId = event.detail.value;
    }

    async handleRunPayroll() {
        this.isLoading = true;
        try {
            const result = await runPayroll({ periodId: this.selectedPeriodId });
            if (result.success) {
                this.showToast('Success', `Processed ${result.processedCount} payslips successfully.`, 'success');
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', result.message, 'error');
            }
        } catch (error) {
            this.showToast('System Error', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleOpenBankModal() {
        this.showBankModal = true;
    }

    handleCloseBankModal() {
        this.showBankModal = false;
    }

    handleBankFormatChange(event) {
        this.selectedBankFormat = event.detail.value;
    }

    async handleDownloadBankFile() {
        if (!this.selectedPeriodId) return;

        this.isDownloadingBankFile = true;
        try {
            const payload = await generateBankDisbursementData({
                periodId: this.selectedPeriodId,
                bankFormat: this.selectedBankFormat
            });

            if (payload && payload.downloadUrl) {
                // Navigate to standard Salesforce file download servlet URL (LWS safe)
                this[NavigationMixin.Navigate]({
                    type: 'standard__webPage',
                    attributes: {
                        url: payload.downloadUrl
                    }
                });

                this.showToast(
                    'Success',
                    `Generated ${payload.fileName} for ${payload.recordCount} employees (Total: ₹${payload.totalAmount})`,
                    'success'
                );
                this.showBankModal = false;
            } else {
                this.showToast('Warning', 'No payslip records found for this period to generate bank file.', 'warning');
            }
        } catch (error) {
            this.showToast('Error', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isDownloadingBankFile = false;
        }
    }

    async handleExportPayrollRegister() {
        if (!this.selectedPeriodId) return;

        this.isLoading = true;
        try {
            const payload = await generatePayrollRegisterData({
                periodId: this.selectedPeriodId
            });

            if (payload && payload.downloadUrl) {
                this[NavigationMixin.Navigate]({
                    type: 'standard__webPage',
                    attributes: {
                        url: payload.downloadUrl
                    }
                });

                this.showToast(
                    'Success',
                    `Generated ${payload.fileName} for ${payload.recordCount} employees (Total Net: ₹${payload.totalAmount})`,
                    'success'
                );
            } else {
                this.showToast('Warning', 'No payslip records found for this period to export.', 'warning');
            }
        } catch (error) {
            this.showToast('Error', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    navigateToDownload(downloadUrl) {
        this[NavigationMixin.Navigate]({
            type: 'standard__webPage',
            attributes: {
                url: downloadUrl
            }
        });
    }

    handleOpenConsolidatedModal() {
        this.consolidatedRangeMode = 'CURRENT_FY_YTD';
        this.consExcludeDraft = false;
        this.applyConsolidatedPreset('CURRENT_FY_YTD');
        this.showConsolidatedModal = true;
    }

    handleCloseConsolidatedModal() {
        this.showConsolidatedModal = false;
    }

    applyConsolidatedPreset(mode) {
        const fyStart = this.currentFyStartYear;
        if (mode === 'LAST_FY') {
            this.consFromMonth = '4';
            this.consFromYear = String(fyStart - 1);
            this.consToMonth = '3';
            this.consToYear = String(fyStart);
        } else if (mode === 'CURRENT_FY_YTD') {
            this.consFromMonth = '4';
            this.consFromYear = String(fyStart);
            const now = new Date();
            this.consToMonth = String(now.getMonth() + 1);
            this.consToYear = String(now.getFullYear());
        }
    }

    handleConsolidatedRangeModeChange(event) {
        this.consolidatedRangeMode = event.detail.value;
        this.applyConsolidatedPreset(this.consolidatedRangeMode);
    }

    handleConsFromMonthChange(event) {
        this.consFromMonth = event.detail.value;
    }

    handleConsFromYearChange(event) {
        this.consFromYear = event.detail.value;
    }

    handleConsToMonthChange(event) {
        this.consToMonth = event.detail.value;
    }

    handleConsToYearChange(event) {
        this.consToYear = event.detail.value;
    }

    handleConsExcludeDraftChange(event) {
        this.consExcludeDraft = event.target.checked;
    }

    getValidatedRangeParams() {
        const fM = parseInt(this.consFromMonth, 10);
        const fY = parseInt(this.consFromYear, 10);
        const tM = parseInt(this.consToMonth, 10);
        const tY = parseInt(this.consToYear, 10);

        if ((fY * 100 + fM) > (tY * 100 + tM)) {
            this.showToast('Validation Error', 'From Month/Year cannot be later than To Month/Year.', 'error');
            return null;
        }

        const mLabel = (mNum) => {
            const found = this.monthNumberOptions.find(o => Number(o.value) === mNum);
            return found ? found.label.slice(0, 3) : String(mNum);
        };
        return {
            fromMonth: fM,
            fromYear: fY,
            toMonth: tM,
            toYear: tY,
            excludeDraftUnderReview: this.consExcludeDraft,
            rangeLabel: `${mLabel(fM)}_${fY}_to_${mLabel(tM)}_${tY}`
        };
    }

    async handleDownloadConsolidatedReport() {
        const rangeParams = this.getValidatedRangeParams();
        if (!rangeParams) return;

        this.isExportingConsolidated = true;
        try {
            const payload = await generateConsolidatedPayrollRegister(rangeParams);
            if (payload && payload.downloadUrl) {
                this.navigateToDownload(payload.downloadUrl);
                this.showToast(
                    'Consolidated Export Ready',
                    `Generated ${payload.fileName} across ${payload.recordCount} payslip record(s) (Total Net: ₹${payload.totalAmount}).`,
                    'success'
                );
                this.showConsolidatedModal = false;
            }
        } catch (err) {
            this.showToast('Export Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isExportingConsolidated = false;
        }
    }

    get totalPayslipCount() {
        return this.processedPayslips ? this.processedPayslips.length : 0;
    }

    get totalCount() {
        return this.processedPayslips ? this.processedPayslips.length : 0;
    }

    get heldCount() {
        return this.processedPayslips ? this.processedPayslips.filter(p => p.isSalaryHeld || (p.isPartialHold && p.settlementStatus === 'Pending Assessment')).length : 0;
    }

    get releasedCount() {
        return this.processedPayslips ? this.processedPayslips.filter(p => p.releaseStatus === 'Released').length : 0;
    }

    get paidCount() {
        return this.processedPayslips ? this.processedPayslips.filter(p => p.releaseStatus === 'Paid').length : 0;
    }

    get eligibleSendCount() {
        return this.processedPayslips ? this.processedPayslips.filter(p => !p.isSalaryHeld).length : 0;
    }

    get periodStatusDisplay() {
        if (!this.processedPayslips || this.processedPayslips.length === 0) {
            return 'Under Review';
        }
        const total = this.totalCount;
        const held = this.heldCount;
        const released = this.releasedCount;
        const paid = this.paidCount;
        const eligible = this.eligibleSendCount;

        if (eligible > 0 && released === eligible) {
            return held > 0 ? 'Released (With Holds)' : 'Released';
        }
        if (eligible > 0 && paid === eligible) {
            return held > 0 ? 'Paid (With Holds)' : 'Paid';
        }
        if (released > 0) {
            return `Partially Released (${released}/${total})`;
        }
        if (paid > 0) {
            return `Partially Paid (${paid}/${total})`;
        }
        return 'Under Review';
    }

    handleOpenPaidModal() {
        this.showPaidModal = true;
    }

    handleOpenComplianceModal() {
        this.selectedComplianceReport = 'PF_ECR_TXT';
        this.complianceScope = 'SINGLE';
        this.consolidatedRangeMode = 'CURRENT_FY_YTD';
        this.consExcludeDraft = false;
        this.applyConsolidatedPreset('CURRENT_FY_YTD');
        this.showComplianceModal = true;
    }

    handleCloseComplianceModal() {
        this.showComplianceModal = false;
    }

    async handleOpenAdhocModal(event) {
        const psId = event.target.dataset.id;
        const match = this.processedPayslips.find(p => p.Id === psId);
        if (!match) return;
        this.selectedPayslipId = psId;
        this.adhocEmployeeId = match.Employee__c;
        this.selectedEmployeeName = match.EmployeeName;
        this.adhocAdjustmentType = 'Bonus / Incentive';
        this.adhocAmount = 0;
        this.adhocRemarks = '';
        this.showAdhocModal = true;
        await this.loadAdhocList();
    }

    handleCloseAdhocModal() {
        this.showAdhocModal = false;
    }

    handleAdhocTypeChange(event) {
        this.adhocAdjustmentType = event.detail.value;
    }

    handleAdhocAmountChange(event) {
        this.adhocAmount = parseFloat(event.detail.value) || 0;
    }

    handleAdhocRemarksChange(event) {
        this.adhocRemarks = event.detail.value;
    }

    async loadAdhocList() {
        if (!this.selectedPeriodId || !this.adhocEmployeeId) return;
        this.isLoadingAdhoc = true;
        try {
            const rows = await getAdhocAdjustments({
                periodId: this.selectedPeriodId,
                employeeId: this.adhocEmployeeId
            });
            this.adhocList = rows || [];
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoadingAdhoc = false;
        }
    }

    async handleSaveAdhocAdjustment() {
        if (!this.adhocAmount || this.adhocAmount <= 0) {
            this.showToast('Validation Error', 'Please enter a valid positive amount.', 'error');
            return;
        }
        if (!this.adhocRemarks || this.adhocRemarks.trim() === '') {
            this.showToast('Validation Error', 'Please enter remarks / description (e.g. Q2 Bonus, Client Travel Claim).', 'error');
            return;
        }
        this.isSavingAdhoc = true;
        try {
            const res = await saveAdhocAdjustment({
                periodId: this.selectedPeriodId,
                employeeId: this.adhocEmployeeId,
                adjustmentType: this.adhocAdjustmentType,
                amount: this.adhocAmount,
                remarks: this.adhocRemarks
            });
            if (res.success) {
                this.showToast('Adjustment Saved', res.message, 'success');
                this.adhocAmount = 0;
                this.adhocRemarks = '';
                await this.loadAdhocList();
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingAdhoc = false;
        }
    }

    async handleDeleteAdhocAdjustment(event) {
        const adjId = event.target.dataset.id;
        if (!adjId) return;
        this.isSavingAdhoc = true;
        try {
            const res = await deleteAdhocAdjustment({ adjustmentId: adjId });
            if (res.success) {
                this.showToast('Removed', res.message, 'success');
                await this.loadAdhocList();
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingAdhoc = false;
        }
    }

    handleComplianceReportChange(event) {
        this.selectedComplianceReport = event.detail.value;
        if (this.selectedComplianceReport === 'PF_ECR_TXT') {
            this.complianceScope = 'SINGLE';
        }
    }

    handleComplianceScopeChange(event) {
        this.complianceScope = event.detail.value;
    }

    async handleDownloadComplianceReport() {
        let rangeParams = null;
        if (this.isComplianceRangeMode) {
            rangeParams = this.getValidatedRangeParams();
            if (!rangeParams) return;
        } else if (!this.selectedPeriodId) {
            return;
        }

        this.isExportingCompliance = true;
        try {
            const payload = this.isComplianceRangeMode
                ? await generateConsolidatedStatutoryComplianceReport({
                    ...rangeParams,
                    reportType: this.selectedComplianceReport
                })
                : await generateStatutoryComplianceReport({
                    periodId: this.selectedPeriodId,
                    reportType: this.selectedComplianceReport
                });
            if (payload && payload.downloadUrl) {
                this.navigateToDownload(payload.downloadUrl);
                this.showToast(
                    'Compliance Report Generated',
                    `Generated ${payload.fileName} (${payload.recordCount} record(s), Total: ₹${payload.totalAmount}).`,
                    'success'
                );
                this.showComplianceModal = false;
            }
        } catch (err) {
            this.showToast('Compliance Export Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isExportingCompliance = false;
        }
    }

    handleClosePaidModal() {
        this.showPaidModal = false;
    }

    async handleConfirmMarkAsPaid() {
        if (!this.selectedPeriodId) return;
        this.isMarkingPaid = true;
        try {
            const res = await markPayrollPeriodAsPaid({ periodId: this.selectedPeriodId });
            if (res.success) {
                this.showToast('Salaries Marked as Paid', res.message, 'success');
                this.showPaidModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isMarkingPaid = false;
        }
    }

    handleHoldTypeChange(event) {
        this.holdType = event.detail.value;
        if (this.holdType === 'PARTIAL') {
            this.selectedHoldReason = 'Company Asset / Laptop Damaged (Repair Deduction)';
        } else {
            this.selectedHoldReason = 'Notice Period Settlement & Clearance';
        }
    }

    handlePartialHoldAmountChange(event) {
        this.partialHoldAmount = parseFloat(event.detail.value) || 0;
    }

    handleOpenHoldModal(event) {
        this.selectedPayslipId = event.target.dataset.id;
        this.selectedEmployeeName = event.target.dataset.name;
        const match = this.processedPayslips.find(p => p.Id === this.selectedPayslipId);
        const isEditing = event.target.dataset.edit === 'true' && match && match.isPartialHold;

        this.isEditingPartialHold = Boolean(isEditing);
        if (isEditing) {
            this.holdType = 'PARTIAL';
            this.partialHoldAmount = match.holdSalaryAmount || 0;
            this.maxHoldableAmount = Number(((match.netPay || 0) + (match.holdSalaryAmount || 0)).toFixed(2));
            this.selectedHoldReason = 'Company Asset / Laptop Damaged (Repair Deduction)';
            this.customHoldNotes = match.holdReason || '';
        } else {
            this.holdType = 'FULL';
            this.partialHoldAmount = 0;
            this.maxHoldableAmount = Number((match ? (match.netPay || 0) : 0).toFixed(2));
            this.selectedHoldReason = 'Notice Period Settlement & Clearance';
            this.customHoldNotes = '';
        }
        this.showHoldModal = true;
    }

    async handleClearPartialHold() {
        if (!this.selectedPayslipId) return;
        this.isUpdatingHold = true;
        try {
            const res = await clearPartialSalaryHold({ payslipId: this.selectedPayslipId });
            if (res.success) {
                this.showToast('Partial Hold Cleared', res.message, 'success');
                this.showHoldModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isUpdatingHold = false;
        }
    }

    handleCloseHoldModal() {
        this.showHoldModal = false;
    }

    handleHoldReasonChange(event) {
        this.selectedHoldReason = event.detail.value;
    }

    handleCustomNotesChange(event) {
        this.customHoldNotes = event.detail.value;
    }

    async handleConfirmHoldSalary() {
        if (!this.selectedPayslipId) return;
        this.isUpdatingHold = true;
        let finalReason = this.selectedHoldReason;
        if (this.customHoldNotes) {
            finalReason += ' - ' + this.customHoldNotes;
        }
        try {
            let res;
            if (this.holdType === 'PARTIAL') {
                if (!this.partialHoldAmount || this.partialHoldAmount <= 0) {
                    this.showToast('Validation Error', 'Please enter a valid partial hold amount greater than ₹0.', 'error');
                    this.isUpdatingHold = false;
                    return;
                }
                if (this.partialHoldAmount > this.maxHoldableAmount) {
                    this.showToast('Validation Error', `Partial hold amount (₹${this.partialHoldAmount}) cannot exceed available Net Pay (₹${this.maxHoldableAmount}).`, 'error');
                    this.isUpdatingHold = false;
                    return;
                }
                res = await setPartialSalaryHold({
                    payslipId: this.selectedPayslipId,
                    holdAmount: this.partialHoldAmount,
                    holdReason: finalReason
                });
            } else {
                res = await updateSalaryHoldStatus({
                    payslipId: this.selectedPayslipId,
                    isHeld: true,
                    holdReason: finalReason
                });
            }

            if (res.success) {
                this.showToast(this.holdType === 'PARTIAL' ? 'Partial Hold Applied' : 'Salary Held', res.message, 'warning');
                this.showHoldModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isUpdatingHold = false;
        }
    }

    handleOpenSettleModal(event) {
        this.selectedPayslipId = event.target.dataset.id;
        this.selectedEmployeeName = event.target.dataset.name;
        const match = this.processedPayslips.find(p => p.Id === this.selectedPayslipId);
        this.settleTotalHeld = match ? (match.holdSalaryAmount || match.holdSalary || 0) : 0;
        this.currentHoldReasonDisplay = match ? (match.holdReason || '') : '';
        this.settleReleaseAmount = this.settleTotalHeld;
        this.settleRetainAmount = 0;
        this.settleRemarks = '';
        const eligibleOpts = this.settlePeriodOptions;
        this.settleTargetPeriodId = eligibleOpts.length > 0 ? eligibleOpts[0].value : 'AUTO_NEXT';
        this.showSettleModal = true;
    }

    handleCloseSettleModal() {
        this.showSettleModal = false;
    }

    handleSettleReleaseAmountChange(event) {
        const val = parseFloat(event.detail.value) || 0;
        this.settleReleaseAmount = Math.max(0, Math.min(val, this.settleTotalHeld));
        this.settleRetainAmount = Number((this.settleTotalHeld - this.settleReleaseAmount).toFixed(2));
    }

    handleSettleRetainAmountChange(event) {
        const val = parseFloat(event.detail.value) || 0;
        this.settleRetainAmount = Math.max(0, Math.min(val, this.settleTotalHeld));
        this.settleReleaseAmount = Number((this.settleTotalHeld - this.settleRetainAmount).toFixed(2));
    }

    handleSettleRemarksChange(event) {
        this.settleRemarks = event.detail.value;
    }

    handleSettleTargetPeriodChange(event) {
        this.settleTargetPeriodId = event.detail.value;
    }

    async handleConfirmSettleHold() {
        if (!this.selectedPayslipId) return;
        const rel = parseFloat(this.settleReleaseAmount) || 0;
        const ret = parseFloat(this.settleRetainAmount) || 0;
        const total = parseFloat(this.settleTotalHeld) || 0;

        if (Math.abs((rel + ret) - total) > 0.01) {
            this.showToast('Validation Error', `Sum of Release (₹${rel}) and Retain (₹${ret}) must equal Total Held (₹${total}).`, 'error');
            return;
        }
        if (!this.settleRemarks || this.settleRemarks.trim() === '') {
            this.showToast('Validation Error', 'Please enter settlement remarks / recovery justification.', 'error');
            return;
        }

        this.isSubmittingSettlement = true;
        try {
            const targetId = (this.settleTargetPeriodId && this.settleTargetPeriodId !== 'AUTO_NEXT')
                ? this.settleTargetPeriodId
                : null;
            const res = await settlePartialSalaryHold({
                payslipId: this.selectedPayslipId,
                releaseAmount: rel,
                retainAmount: ret,
                settlementRemarks: this.settleRemarks,
                targetPeriodId: targetId
            });
            if (res.success) {
                this.showToast('Settlement Confirmed', res.message, 'success');
                this.showSettleModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isSubmittingSettlement = false;
        }
    }

    handleOpenUnholdModal(event) {
        this.selectedPayslipId = event.target.dataset.id;
        this.selectedEmployeeName = event.target.dataset.name;
        const match = this.processedPayslips.find(p => p.Id === this.selectedPayslipId);
        this.currentHoldReasonDisplay = match ? match.holdReason : 'Held by Management';
        this.sendEmailOnUnhold = true;
        this.showUnholdModal = true;
    }

    handleCloseUnholdModal() {
        this.showUnholdModal = false;
    }

    handleSendEmailOnUnholdChange(event) {
        this.sendEmailOnUnhold = event.target.checked;
    }

    async handleConfirmUnholdSalary() {
        if (!this.selectedPayslipId) return;
        this.isUpdatingHold = true;
        try {
            const res = await releaseSingleEmployeeSalary({
                payslipId: this.selectedPayslipId,
                sendEmailNow: this.sendEmailOnUnhold
            });
            if (res.success) {
                this.showToast('Salary Released', res.message, 'success');
                this.showUnholdModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (e) {
            this.showToast('Error', e.body ? e.body.message : e.message, 'error');
        } finally {
            this.isUpdatingHold = false;
        }
    }

    handleOpenEmailModal() {
        this.showEmailModal = true;
    }

    handleCloseEmailModal() {
        this.showEmailModal = false;
    }

    async handleConfirmSendBatchEmails() {
        if (!this.selectedPeriodId) return;

        this.isSendingBatchEmail = true;
        try {
            const res = await sendBatchPayslipEmails({ periodId: this.selectedPeriodId });
            if (res.success) {
                this.showToast('Success', res.message, 'success');
                this.showEmailModal = false;
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Error', res.message, 'error');
            }
        } catch (err) {
            this.showToast('System Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSendingBatchEmail = false;
        }
    }

    async handleResendSingleEmail(event) {
        const payslipId = event.target.dataset.id;
        if (!payslipId) return;

        this.isLoading = true;
        try {
            const res = await sendSinglePayslipEmail({ payslipId: payslipId });
            if (res.success) {
                this.showToast('Success', res.message, 'success');
                await refreshApex(this.wiredPayslipsResult);
            } else {
                this.showToast('Failed to Send', res.message, 'error');
                await refreshApex(this.wiredPayslipsResult);
            }
        } catch (err) {
            this.showToast('System Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // View Payslip in new tab
    handleViewPayslip(event) {
        const payslipId = event.target.dataset.id;
        if (payslipId) {
            window.open('/apex/MonthlyPayslipPDF?id=' + payslipId, '_blank');
        }
    }

    // Filtering & Pagination Getters
    get filteredPayslips() {
        if (!this.processedPayslips || this.processedPayslips.length === 0) {
            return [];
        }
        const key = (this.searchKey || '').toLowerCase().trim();
        return this.processedPayslips.filter(ps => {
            const matchesSearch = !key ||
                (ps.EmployeeName && ps.EmployeeName.toLowerCase().includes(key)) ||
                (ps.EmpID && ps.EmpID.toLowerCase().includes(key)) ||
                (ps.Department && ps.Department.toLowerCase().includes(key)) ||
                (ps.Designation && ps.Designation.toLowerCase().includes(key)) ||
                (ps.PAN && ps.PAN.toLowerCase().includes(key));

            const matchesStatus = this.statusFilter === 'All' ||
                (this.statusFilter === 'Active' && ps.payrollStatus === 'Active') ||
                (this.statusFilter === 'Exited' && ps.payrollStatus === 'Exited');

            return matchesSearch && matchesStatus;
        });
    }

    get totalFilteredRecords() {
        return this.filteredPayslips.length;
    }

    get totalPages() {
        const size = parseInt(this.pageSize, 10);
        if (size >= 9999 || this.totalFilteredRecords === 0) return 1;
        return Math.ceil(this.totalFilteredRecords / size) || 1;
    }

    get isFirstPage() {
        return this.currentPage <= 1;
    }

    get isLastPage() {
        return this.currentPage >= this.totalPages;
    }

    get pagedPayslips() {
        const size = parseInt(this.pageSize, 10);
        if (size >= 9999) return this.filteredPayslips;
        const start = (this.currentPage - 1) * size;
        return this.filteredPayslips.slice(start, start + size);
    }

    get paginationRangeDisplay() {
        if (this.totalFilteredRecords === 0) return '0 of 0 employees';
        const size = parseInt(this.pageSize, 10);
        const start = (this.currentPage - 1) * size + 1;
        const end = Math.min(start + size - 1, this.totalFilteredRecords);
        return `${start} - ${end} of ${this.totalFilteredRecords} employees`;
    }

    handleSearchChange(event) {
        this.searchKey = event.target.value;
        this.currentPage = 1;
    }

    handleStatusFilterChange(event) {
        this.statusFilter = event.detail.value;
        this.currentPage = 1;
    }

    handlePageSizeChange(event) {
        this.pageSize = parseInt(event.detail.value, 10);
        this.currentPage = 1;
    }

    handlePrevPage() {
        if (this.currentPage > 1) {
            this.currentPage--;
        }
    }

    handleNextPage() {
        if (this.currentPage < this.totalPages) {
            this.currentPage++;
        }
    }

    // ─── Variable Pay & Eligibility Engine (PAY-21..24) ──────────────────────────

    get hasVarPayRows() {
        return this.varPayRows && this.varPayRows.length > 0;
    }

    get hasPullableEmployees() {
        return !this.varPayPeriodPaid && this.varPayPullOptions && this.varPayPullOptions.length > 0;
    }

    async handleOpenVariablePayModal() {
        if (!this.selectedPeriodId) return;
        this.showVariablePayModal = true;
        this.selectedPullEmpId = '';
        await this.loadVariablePayWorkspace();
    }

    handleCloseVariablePayModal() {
        this.showVariablePayModal = false;
        this.showDeferDialog = false;
    }

    async loadVariablePayWorkspace() {
        if (!this.selectedPeriodId) return;
        this.isLoadingVarPay = true;
        try {
            const res = await prepareAndGetVariablePayouts({ periodId: this.selectedPeriodId });
            this.varPayPeriodPaid = res.isPeriodPaid === true;
            this.varPayTargetPeriods = res.targetPeriodOptions || [];
            this.varPayPullOptions = res.pullableEmployeeOptions || [];
            this.varPayRows = (res.payouts || []).map(r => {
                let eligBadge = 'slds-badge slds-theme_success';
                if (r.eligibilityStatus === 'Override Eligible') eligBadge = 'slds-badge slds-theme_info';
                else if (r.isIneligibleFlag) eligBadge = 'slds-badge slds-theme_error';

                let appBadge = 'slds-badge slds-theme_warning';
                if (r.approvalStatus === 'Approved' || r.approvalStatus === 'Paid') appBadge = 'slds-badge slds-theme_success';
                else if (r.approvalStatus === 'Excluded') appBadge = 'slds-badge slds-theme_error';
                else if (r.approvalStatus === 'Deferred') appBadge = 'slds-badge slds-theme_shade';

                return {
                    ...r,
                    hasDeferredIncoming: (r.deferredAmount || 0) > 0,
                    eligBadgeClass: eligBadge,
                    appBadgeClass: appBadge,
                    approveBtnLabel: r.isIneligibleFlag ? 'Override & Approve' : 'Approve',
                    isRowDisabled: this.varPayPeriodPaid || this.isSavingVarPay
                };
            });
        } catch (err) {
            this.showToast('Variable Pay Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoadingVarPay = false;
        }
    }

    handlePullEmpChange(event) {
        this.selectedPullEmpId = event.detail.value;
    }

    async handleTriggerPullEmployee() {
        if (!this.selectedPullEmpId) {
            this.showToast('Select Employee', 'Choose an employee to trigger Variable Pay in this period.', 'warning');
            return;
        }
        this.isSavingVarPay = true;
        try {
            await pullEmployeeVariablePayout({ periodId: this.selectedPeriodId, employeeId: this.selectedPullEmpId });
            this.selectedPullEmpId = '';
            await this.loadVariablePayWorkspace();
            this.showToast('Triggered', 'Employee added to this period Variable Pay review list.', 'success');
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingVarPay = false;
        }
    }

    handleVarPayAmountEdit(event) {
        const pId = event.currentTarget.dataset.id;
        const val = parseFloat(event.target.value) || 0;
        this.varPayRows = this.varPayRows.map(r => r.payoutId === pId ? { ...r, approvedAmount: val } : r);
    }

    async handleApproveSingleVarPay(event) {
        const pId = event.currentTarget.dataset.id;
        const row = this.varPayRows.find(r => r.payoutId === pId);
        if (!row) return;
        this.isSavingVarPay = true;
        try {
            await approveVariablePayout({
                payoutId: pId,
                approvedAmount: row.approvedAmount || 0,
                isOverride: row.isIneligibleFlag,
                remarks: row.isIneligibleFlag ? 'Management Override Approved' : 'Approved for payroll payout'
            });
            await Promise.all([this.loadVariablePayWorkspace(), refreshApex(this.wiredPayslipsResult)]);
            this.showToast('Approved', `Approved ₹${row.approvedAmount || 0} Variable Pay for ${row.employeeName}.`, 'success');
        } catch (err) {
            this.showToast('Approval Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingVarPay = false;
        }
    }

    async handleExcludeSingleVarPay(event) {
        const pId = event.currentTarget.dataset.id;
        const row = this.varPayRows.find(r => r.payoutId === pId);
        if (!row) return;
        this.isSavingVarPay = true;
        try {
            await excludeVariablePayout({ payoutId: pId, remarks: 'Excluded by HR for this cycle' });
            await Promise.all([this.loadVariablePayWorkspace(), refreshApex(this.wiredPayslipsResult)]);
            this.showToast('Excluded', `Excluded ${row.employeeName} from this cycle Variable Pay.`, 'info');
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingVarPay = false;
        }
    }

    async handleBulkApproveVarPay() {
        if (!this.selectedPeriodId) return;
        this.isSavingVarPay = true;
        try {
            const cnt = await bulkApproveEligiblePayouts({ periodId: this.selectedPeriodId });
            await Promise.all([this.loadVariablePayWorkspace(), refreshApex(this.wiredPayslipsResult)]);
            this.showToast('Bulk Approved', `Approved ${cnt} eligible Variable Pay record(s).`, 'success');
        } catch (err) {
            this.showToast('Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingVarPay = false;
        }
    }

    handleOpenDeferDialog(event) {
        const pId = event.currentTarget.dataset.id;
        const row = this.varPayRows.find(r => r.payoutId === pId);
        if (!row) return;
        this.deferPayoutId = pId;
        this.deferEmpName = row.employeeName;
        this.deferTargetPeriodId = this.varPayTargetPeriods.length > 0 ? this.varPayTargetPeriods[0].value : '';
        this.deferRemarks = 'Deferred to subsequent payroll cycle';
        this.showDeferDialog = true;
    }

    handleCloseDeferDialog() {
        this.showDeferDialog = false;
    }

    handleDeferTargetChange(event) {
        this.deferTargetPeriodId = event.detail.value;
    }

    handleDeferRemarksChange(event) {
        this.deferRemarks = event.detail.value;
    }

    async handleConfirmDefer() {
        if (!this.deferPayoutId || !this.deferTargetPeriodId) {
            this.showToast('Select Period', 'Please choose a target future period for deferral.', 'warning');
            return;
        }
        this.isSavingVarPay = true;
        try {
            await deferVariablePayout({
                payoutId: this.deferPayoutId,
                targetPeriodId: this.deferTargetPeriodId,
                remarks: this.deferRemarks
            });
            this.showDeferDialog = false;
            await Promise.all([this.loadVariablePayWorkspace(), refreshApex(this.wiredPayslipsResult)]);
            this.showToast('Deferred', `Variable Pay for ${this.deferEmpName} carried forward to selected target period.`, 'success');
        } catch (err) {
            this.showToast('Deferral Error', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isSavingVarPay = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
