import { LightningElement, track } from 'lwc';
import getMyLoanDashboard from '@salesforce/apex/LoanManagementController.getMyLoanDashboard';

export default class HrmsMyLoans extends LightningElement {
    @track isLoading = true;
    @track maxAllowedLoan = 0;
    @track loans = [];

    connectedCallback() {
        this.loadMyLoans();
    }

    loadMyLoans() {
        this.isLoading = true;
        getMyLoanDashboard()
            .then(res => {
                this.maxAllowedLoan = res.maxAllowedLoan || 0;
                this.loans = (res.loans || []).map(l => this.decorateLoan(l));
                this.isLoading = false;
            })
            .catch(() => {
                this.isLoading = false;
                this.loans = [];
            });
    }

    decorateLoan(l) {
        const isActive = l.status === 'Active';
        const cardClass = isActive ? 'loan-card loan-card-active slds-m-bottom_medium' : 'loan-card loan-card-past slds-m-bottom_medium';
        let statusBadgeClass = 'status-badge ';
        if (isActive) statusBadgeClass += 'status-active';
        else if (l.status === 'On Hold') statusBadgeClass += 'status-hold';
        else if (l.status === 'Completed') statusBadgeClass += 'status-completed';
        else statusBadgeClass += 'status-cancelled';

        const reps = (l.repayments || []).map(rep => ({
            ...rep,
            amountFormatted: this.formatNum(rep.amountDeducted),
            sourceBadgeClass: rep.sourceType === 'Direct Repayment' ? 'source-badge source-direct' : 'source-badge source-payroll'
        }));

        return {
            ...l,
            isActive,
            cardClass,
            statusBadgeClass,
            loanAmountFormatted: this.formatNum(l.loanAmount),
            emiFormatted: this.formatNum(l.installmentAmount),
            repaidFormatted: this.formatNum(l.totalRepaid),
            balanceFormatted: this.formatNum(l.outstandingBalance),
            hasOverride: l.oneTimeOverride != null && l.oneTimeOverride > 0,
            overrideFormatted: this.formatNum(l.oneTimeOverride || 0),
            deductionStartDisplay: l.deductionStartDate || '—',
            progressStyle: `width: ${l.progressPercent || 0}%;`,
            repayments: reps,
            repaymentCount: reps.length,
            hasRepayments: reps.length > 0
        };
    }

    formatNum(val) {
        return Number(val || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    get formattedMaxEligible() {
        return this.formatNum(this.maxAllowedLoan);
    }

    get hasLoans() {
        return this.loans && this.loans.length > 0;
    }
}
