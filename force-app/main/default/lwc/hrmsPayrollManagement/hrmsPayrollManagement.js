import { LightningElement, track, wire } from 'lwc';
import getPeriods from '@salesforce/apex/PayrollProcessingService.getPeriods';
import getDashboardData from '@salesforce/apex/PayrollProcessingService.getDashboardData';
import runPayroll from '@salesforce/apex/PayrollProcessingService.runPayroll';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';

export default class HrmsPayrollManagement extends LightningElement {
    @track selectedPeriodId;
    @track periodOptions = [];
    @track dashboardData;
    @track isProcessing = false;
    wiredDashboardResult;

    @wire(getPeriods)
    wiredPeriods({ data, error }) {
        if (data) {
            this.periodOptions = data.map(p => ({ label: p.Name, value: p.Id }));
        }
    }

    @wire(getDashboardData, { periodId: '$selectedPeriodId' })
    wiredData(result) {
        this.wiredDashboardResult = result;
        if (result.data) {
            this.dashboardData = result.data.map(row => ({
                ...row,
                statusClass: row.payrollStatus === 'Active' ? 'slds-badge slds-theme_success' : 'slds-badge'
            }));
        }
    }

    handlePeriodChange(event) {
        this.selectedPeriodId = event.detail.value;
    }

    get isRunDisabled() {
        return !this.selectedPeriodId || this.isProcessing;
    }

    async handleRunPayroll() {
        this.isProcessing = true;
        try {
            const result = await runPayroll({ periodId: this.selectedPeriodId });
            if (result.success) {
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Success',
                        message: `Processed payroll for ${result.processedCount} employees.`,
                        variant: 'success'
                    })
                );
                await refreshApex(this.wiredDashboardResult);
            } else {
                throw new Error(result.message);
            }
        } catch (e) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error Running Payroll',
                    message: e.message || e.body.message,
                    variant: 'error'
                })
            );
        } finally {
            this.isProcessing = false;
        }
    }
}
