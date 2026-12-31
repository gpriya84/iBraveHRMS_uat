import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import PDF_LIB_ENCRYPTOR from '@salesforce/resourceUrl/pdfLibEncryptor';
import verifyAndLoadMyPayslips from '@salesforce/apex/PayrollProcessingService.verifyAndLoadMyPayslips';
import getProtectedPayslipPDF from '@salesforce/apex/PayrollProcessingService.getProtectedPayslipPDF';

const MONTH_ORDER = {
    'January': 1, 'February': 2, 'March': 3, 'April': 4,
    'May': 5, 'June': 6, 'July': 7, 'August': 8,
    'September': 9, 'October': 10, 'November': 11, 'December': 12
};

const MONTH_LIST = [
    { fullName: 'January', shortName: 'Jan' },
    { fullName: 'February', shortName: 'Feb' },
    { fullName: 'March', shortName: 'Mar' },
    { fullName: 'April', shortName: 'Apr' },
    { fullName: 'May', shortName: 'May' },
    { fullName: 'June', shortName: 'Jun' },
    { fullName: 'July', shortName: 'Jul' },
    { fullName: 'August', shortName: 'Aug' },
    { fullName: 'September', shortName: 'Sep' },
    { fullName: 'October', shortName: 'Oct' },
    { fullName: 'November', shortName: 'Nov' },
    { fullName: 'December', shortName: 'Dec' }
];

export default class HrmsMyPayslips extends LightningElement {
    @track rawPayslips = [];
    @track selectedYear = '';
    @track selectedMonth = 'ALL';
    @track yearOptions = [];
    @track selectedPayslip = null; // Used for modal
    @track showModal = false;
    @track isLoading = false;
    @track showHistoryTable = false;
    @track isUnlocked = false;
    @track passwordInput = '';
    @track showPasswordText = false;
    @track unlockError = '';

    _verifiedPassword = '';
    _pdfLibLoaded = false;

    disconnectedCallback() {
        this.handleLockPayslips();
    }

    get passwordInputType() {
        return this.showPasswordText ? 'text' : 'password';
    }

    get passwordToggleIcon() {
        return this.showPasswordText ? 'utility:hide' : 'utility:preview';
    }

    handlePasswordChange(event) {
        this.passwordInput = event.detail.value || '';
        if (this.unlockError) this.unlockError = '';
    }

    handlePasswordKeyDown(event) {
        if (event.key === 'Enter') {
            this.handleUnlockPayslips();
        }
    }

    handleTogglePasswordVisibility() {
        this.showPasswordText = !this.showPasswordText;
    }

    handleLockPayslips() {
        this.isUnlocked = false;
        this._verifiedPassword = '';
        this.passwordInput = '';
        this.showPasswordText = false;
        this.unlockError = '';
        this.showModal = false;
        this.selectedPayslip = null;
        this.rawPayslips = [];
        this.yearOptions = [];
        this.selectedYear = '';
        this.selectedMonth = 'ALL';
    }

    async handleUnlockPayslips() {
        const entered = (this.passwordInput || '').trim();
        if (!entered) {
            this.unlockError = 'Please enter your payslip password.';
            return;
        }

        this.isLoading = true;
        this.unlockError = '';
        try {
            const res = await verifyAndLoadMyPayslips({ enteredPassword: entered });
            if (res && res.verified) {
                this._verifiedPassword = entered;
                this.passwordInput = '';
                this.populatePayslips(res.payslips || []);
                this.isUnlocked = true;
            } else {
                this.unlockError = (res && res.error) ? res.error : 'Incorrect password. Please try again.';
            }
        } catch (error) {
            this.unlockError = error.body ? error.body.message : error.message;
        } finally {
            this.isLoading = false;
        }
    }

    populatePayslips(data) {
        if (data && data.length > 0) {
            const sortedData = [...data].sort((a, b) => {
                const yA = Number(a.Payroll_Period__r?.Year__c) || 0;
                const yB = Number(b.Payroll_Period__r?.Year__c) || 0;
                if (yA !== yB) return yB - yA;
                const mA = MONTH_ORDER[a.Payroll_Period__r?.Month__c] || 0;
                const mB = MONTH_ORDER[b.Payroll_Period__r?.Month__c] || 0;
                return mB - mA;
            });

            this.rawPayslips = sortedData.map((ps, index) => {
                const month = ps.Payroll_Period__r ? ps.Payroll_Period__r.Month__c : '';
                const year = ps.Payroll_Period__r ? String(ps.Payroll_Period__r.Year__c) : '';
                const periodLabel = (month && year) ? `${month} ${year}` : ps.Name;

                const gross = ps.Actual_Gross_Salary__c != null ? Number(ps.Actual_Gross_Salary__c) : 0;
                const ded = ps.Total_Deductions__c != null ? Number(ps.Total_Deductions__c) : 0;
                const net = ps.Net_Payable__c != null ? Number(ps.Net_Payable__c) : (gross - ded);
                const basic = ps.Basic_Pay__c != null ? Number(ps.Basic_Pay__c) : 0;
                const hra = ps.HRA__c != null ? Number(ps.HRA__c) : 0;
                const conv = ps.Conveyance_Allowance__c != null ? Number(ps.Conveyance_Allowance__c) : 0;
                const bucket = ps.Bucket_Allowance__c != null ? Number(ps.Bucket_Allowance__c) : 0;
                const varPay = ps.Variable_Pay_Earned__c != null ? Number(ps.Variable_Pay_Earned__c) : 0;
                const holidayPay = ps.Holiday_Pay__c != null ? Number(ps.Holiday_Pay__c) : 0;
                const arrears = ps.Arrears_Amount__c != null ? Number(ps.Arrears_Amount__c) : 0;
                const adhocBonus = ps.Adhoc_Bonus_Amount__c != null ? Number(ps.Adhoc_Bonus_Amount__c) : 0;
                const reimbAmt = ps.Reimbursement_Amount__c != null ? Number(ps.Reimbursement_Amount__c) : 0;

                const epf = ps.EPF_Employee__c != null ? Number(ps.EPF_Employee__c) : 0;
                const esi = ps.ESI_Employee__c != null ? Number(ps.ESI_Employee__c) : 0;
                const pt = ps.Professional_Tax__c != null ? Number(ps.Professional_Tax__c) : 0;
                const tds = ps.TDS__c != null ? Number(ps.TDS__c) : 0;
                const loan = ps.Loan_Advance__c != null ? Number(ps.Loan_Advance__c) : 0;
                const hold = ps.Hold_Salary__c != null ? Number(ps.Hold_Salary__c) : 0;
                const heldRelease = ps.Held_Salary_Release__c != null ? Number(ps.Held_Salary_Release__c) : 0;
                const releasedAmt = ps.Released_Amount__c != null ? Number(ps.Released_Amount__c) : 0;
                const retainedAmt = ps.Retained_Amount__c != null ? Number(ps.Retained_Amount__c) : 0;
                const settlementStatus = ps.Settlement_Status__c || '';
                const isPartialHoldSettled = hold > 0 && (settlementStatus === 'Settled' || settlementStatus === 'Fully Released' || settlementStatus === 'Fully Retained');

                const emp = ps.Employee__r || {};
                const workedDays = ps.Worked_Days__c != null ? ps.Worked_Days__c : 0;
                const totalDays = ps.Total_Days_in_Month__c != null ? ps.Total_Days_in_Month__c : 30;
                const lopDays = ps.LOP_Days__c != null ? ps.LOP_Days__c : (totalDays - workedDays);

                return {
                    ...ps,
                    isLatest: index === 0,
                    periodLabel: periodLabel,
                    month: month,
                    year: year,
                    grossFormatted: gross.toFixed(2),
                    dedFormatted: ded.toFixed(2),
                    netFormatted: net.toFixed(2),
                    basicFormatted: basic.toFixed(2),
                    hraFormatted: hra.toFixed(2),
                    convFormatted: conv.toFixed(2),
                    bucketFormatted: bucket.toFixed(2),
                    varPayFormatted: varPay.toFixed(2),
                    holidayPayFormatted: holidayPay.toFixed(2),
                    arrearsFormatted: arrears.toFixed(2),
                    adhocBonusFormatted: adhocBonus.toFixed(2),
                    reimbFormatted: reimbAmt.toFixed(2),
                    hasAdhocBonus: adhocBonus > 0,
                    hasReimbursement: reimbAmt > 0,
                    adhocRemarks: ps.Adhoc_Adjustment_Remarks__c || '',
                    epfFormatted: epf.toFixed(2),
                    esiFormatted: esi.toFixed(2),
                    ptFormatted: pt.toFixed(2),
                    tdsFormatted: tds.toFixed(2),
                    loanFormatted: loan.toFixed(2),
                    holdFormatted: hold.toFixed(2),
                    heldReleaseFormatted: heldRelease.toFixed(2),
                    releasedAmtFormatted: releasedAmt.toFixed(2),
                    retainedAmtFormatted: retainedAmt.toFixed(2),
                    hasLoan: loan > 0,
                    hasHoldSalary: hold > 0,
                    hasHeldSalaryRelease: heldRelease > 0,
                    holdReason: ps.Hold_Reason__c || '',
                    settlementStatus: settlementStatus,
                    settlementRemarks: ps.Settlement_Remarks__c || '',
                    isPartialHoldSettled: isPartialHoldSettled,
                    hasArrears: arrears > 0,
                    hasHolidayPay: holidayPay > 0,
                    workedDays: workedDays,
                    totalDays: totalDays,
                    lopDays: lopDays,
                    empName: emp.Name || '',
                    empId: emp.Employee_Id__c || '-',
                    designation: emp.User_Designation__c || '-',
                    department: emp.User_Department__c || '-',
                    pan: emp.PAN_Number__c || '-',
                    uan: emp.UAN_Number__c || '-',
                    doj: emp.Date_of_joining__c,
                    location: emp.Work_Location__c || 'Chennai'
                };
            });

            const distinctYears = [...new Set(this.rawPayslips.map(p => p.year).filter(Boolean))].sort((a, b) => Number(b) - Number(a));
            this.yearOptions = distinctYears.map(y => ({ label: `Year ${y}`, value: y }));

            if (distinctYears.length > 0 && (!this.selectedYear || !distinctYears.includes(this.selectedYear))) {
                this.selectedYear = distinctYears[0];
            }

            if (this.rawPayslips.length > 0 && this.selectedMonth === 'ALL') {
                const latestInYear = this.rawPayslips.find(p => p.year === this.selectedYear);
                if (latestInYear) {
                    this.selectedMonth = latestInYear.month;
                }
            }
        } else {
            this.rawPayslips = [];
        }
    }

    get hasPayslips() {
        return this.rawPayslips && this.rawPayslips.length > 0;
    }

    get displayPayslip() {
        if (!this.hasPayslips) return null;
        if (this.selectedMonth && this.selectedMonth !== 'ALL') {
            return this.rawPayslips.find(p => p.year === this.selectedYear && p.month === this.selectedMonth) || null;
        }
        return this.rawPayslips.find(p => p.year === this.selectedYear) || this.rawPayslips[0];
    }

    get displayPayslipBadgeLabel() {
        if (!this.displayPayslip) return '';
        if (this.displayPayslip.isLatest) return 'Latest Payout';
        return `Selected Period: ${this.displayPayslip.month} ${this.displayPayslip.year}`;
    }

    get monthPills() {
        const availableMonths = new Set(
            this.rawPayslips
                .filter(p => p.year === this.selectedYear)
                .map(p => p.month)
        );

        return [
            {
                key: 'ALL',
                label: 'All Months',
                fullName: 'All Months',
                value: 'ALL',
                hasPayslip: availableMonths.size > 0,
                btnClass: 'month-pill' + (this.selectedMonth === 'ALL' ? ' active' : '')
            },
            ...MONTH_LIST.map(m => {
                const hasData = availableMonths.has(m.fullName);
                const isSel = this.selectedMonth === m.fullName;
                let cls = 'month-pill';
                if (isSel) cls += ' active';
                if (hasData) cls += ' has-data';
                else cls += ' disabled';

                return {
                    key: m.fullName,
                    label: m.shortName,
                    fullName: m.fullName,
                    value: m.fullName,
                    hasPayslip: hasData,
                    btnClass: cls
                };
            })
        ];
    }

    get filteredYearPayslips() {
        const currentSelectedId = this.displayPayslip ? this.displayPayslip.Id : null;
        return this.rawPayslips
            .filter(p => p.year === this.selectedYear)
            .map(p => ({
                ...p,
                isSelectedInHero: p.Id === currentSelectedId,
                rowClass: 'table-data-row' + (p.Id === currentSelectedId ? ' row-highlighted' : '')
            }));
    }

    get yearPayslipsCount() {
        return this.filteredYearPayslips.length;
    }

    get toggleHistoryButtonLabel() {
        return this.showHistoryTable ? 'Hide Payslip History' : 'View Payslip History';
    }

    get toggleHistoryIcon() {
        return this.showHistoryTable ? 'utility:chevrondown' : 'utility:chevronright';
    }

    get toggleHistoryVariant() {
        return this.showHistoryTable ? 'neutral' : 'brand-outline';
    }

    get historyCardClass() {
        return 'history-card' + (this.showHistoryTable ? ' is-expanded' : ' is-collapsed');
    }

    handleToggleHistory() {
        this.showHistoryTable = !this.showHistoryTable;
    }

    handleToggleHistoryButton(event) {
        if (event && event.stopPropagation) event.stopPropagation();
        this.showHistoryTable = !this.showHistoryTable;
    }

    handleYearChange(event) {
        this.selectedYear = event.detail.value;
        const latestInYear = this.rawPayslips.find(p => p.year === this.selectedYear);
        this.selectedMonth = latestInYear ? latestInYear.month : 'ALL';
    }

    handleMonthSelect(event) {
        const val = event.currentTarget.dataset.value;
        if (val) {
            this.selectedMonth = val;
            if (val === 'ALL') {
                this.showHistoryTable = true;
            }
        }
    }

    handleRowClick(event) {
        const payslipId = event.currentTarget.dataset.id;
        const found = this.rawPayslips.find(p => p.Id === payslipId);
        if (found) {
            this.selectedMonth = found.month;
        }
    }

    stopProp(event) {
        event.stopPropagation();
    }

    handleViewPayslip(event) {
        if (event && event.stopPropagation) event.stopPropagation();
        const payslipId = event.target.dataset.id || event.currentTarget.dataset.id;
        const found = this.rawPayslips.find(p => p.Id === payslipId);
        if (found) {
            this.selectedPayslip = found;
            this.showModal = true;
        }
    }

    handleCloseModal() {
        this.showModal = false;
        this.selectedPayslip = null;
    }

    async ensurePdfEncryptorLoaded() {
        if (!this._pdfLibLoaded) {
            await loadScript(this, PDF_LIB_ENCRYPTOR);
            this._pdfLibLoaded = true;
        }
        const pdfLib = (typeof window !== 'undefined' && window.PDFLib) ? window.PDFLib : globalThis.PDFLib;
        if (!pdfLib || !pdfLib.PDFDocument) {
            throw new Error('PDF encryption library failed to initialize.');
        }
        return pdfLib;
    }

    async handleDownload(event) {
        if (event && event.stopPropagation) event.stopPropagation();
        if (!this.isUnlocked || !this._verifiedPassword) {
            this.showToast('Locked', 'Please unlock your payslips first.', 'warning');
            return;
        }

        const payslipId = event.target.dataset.id || event.currentTarget.dataset.id;
        const payslip = this.rawPayslips.find(p => p.Id === payslipId);
        const fileName = (payslip && payslip.month && payslip.year)
            ? `Payslip_${payslip.month}_${payslip.year}.pdf`
            : 'Monthly_Payslip.pdf';

        this.isLoading = true;
        try {
            const [res, pdfLib] = await Promise.all([
                getProtectedPayslipPDF({ payslipId: payslipId, enteredPassword: this._verifiedPassword }),
                this.ensurePdfEncryptorLoaded()
            ]);

            if (!res || !res.success || !res.pdfBase64) {
                throw new Error((res && res.error) ? res.error : 'Unable to generate protected PDF.');
            }

            const byteCharacters = atob(res.pdfBase64);
            const byteArray = new Uint8Array(byteCharacters.length);
            for (let i = 0; i < byteCharacters.length; i++) {
                byteArray[i] = byteCharacters.charCodeAt(i);
            }

            const pdfDoc = await pdfLib.PDFDocument.load(byteArray);
            const userPwd = res.pdfPassword || this._verifiedPassword;
            await pdfDoc.encrypt({
                userPassword: userPwd,
                ownerPassword: `${userPwd}#QbayHRAdmin`,
                permissions: {
                    printing: 'highResolution',
                    modifying: false,
                    copying: true,
                    annotating: false,
                    fillingForms: false,
                    contentAccessibility: true,
                    documentAssembly: false
                }
            });
            const encryptedBytes = await pdfDoc.save();
            const blob = new Blob([encryptedBytes], { type: 'application/pdf' });

            const blobUrl = URL.createObjectURL(blob);
            const link = document.createElement('a');
            link.href = blobUrl;
            link.download = fileName;
            document.body.appendChild(link);
            link.click();
            document.body.removeChild(link);
            URL.revokeObjectURL(blobUrl);

            this.showToast(
                'Password-Protected PDF Downloaded',
                `${fileName} saved. Open with your password (First 4 letters CAPS + Birth Year).`,
                'success'
            );
        } catch (error) {
            console.error('Error downloading protected PDF:', error);
            this.showToast(
                'Download Failed',
                error.body ? error.body.message : error.message,
                'error'
            );
        } finally {
            this.isLoading = false;
        }
    }

    handleDownloadFromModal() {
        if (this.selectedPayslip) {
            this.handleDownload({ 
                stopPropagation: () => {}, 
                target: { dataset: { id: this.selectedPayslip.Id } } 
            });
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
