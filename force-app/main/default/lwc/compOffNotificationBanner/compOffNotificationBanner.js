import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningAlert from 'lightning/alert';
import Id from '@salesforce/user/Id';
import getEligibleCompOffRequests from '@salesforce/apex/CompOffRequestController.getEligibleCompOffRequests';
import submitCompOffRequest from '@salesforce/apex/CompOffRequestController.submitCompOffRequest';

export default class CompOffNotificationBanner extends LightningElement {

    employeeId = Id;

    @track eligibleRequests = [];
    @track showModal        = false;
    @track selectedRequest  = {};
    @track selectedCompType = 'Full Day';
    @track notes            = '';
    @track isSubmitting     = false;

    compTypeOptions = [
        { label: 'Full Day', value: 'Full Day' },
        { label: 'Half Day', value: 'Half Day' }
    ];

    connectedCallback() {
        this.loadEligibleRequests();
    }

    loadEligibleRequests() {
        getEligibleCompOffRequests({ employeeId: this.employeeId })
            .then(result => {
                this.eligibleRequests = result.map(req => ({
                    ...req,
                    formattedDate:   this.formatDate(req.Worked_Date__c),
                    formattedExpiry: this.formatDate(req.Expiry_Date__c)
                }));
            })
            .catch(error => {
                console.error('Error loading comp off requests:', error);
            });
    }

    get hasEligibleRequests() {
        return this.eligibleRequests && this.eligibleRequests.length > 0;
    }

    handleApply(event) {
        const reqId = event.currentTarget.dataset.id;
        this.selectedRequest  = this.eligibleRequests.find(r => r.Id === reqId) || {};
        this.selectedCompType = 'Full Day';
        this.notes            = '';
        this.showModal        = true;
    }

    closeModal() {
        this.showModal = false;
    }

    handleCompTypeChange(event) {
        this.selectedCompType = event.detail.value;
    }

    handleNotesChange(event) {
        this.notes = event.target.value;
    }

    async confirmSubmit() {
        if (!this.selectedRequest.Id) return;
        this.isSubmitting = true;

        try {
            const result = await submitCompOffRequest({
                compOffId: this.selectedRequest.Id,
                compType:  this.selectedCompType,
                notes:     this.notes
            });

            if (result.success) {
                await LightningAlert.open({
                    label:   'Request Submitted',
                    message: 'Your comp off request has been submitted for approval.',
                    theme:   'success'
                });
                this.showModal = false;
                this.loadEligibleRequests();
                // Notify parent dashboard to refresh leave balance card
                this.dispatchEvent(new CustomEvent('compoffsubmitted'));
            } else {
                await LightningAlert.open({
                    label:   'Error',
                    message: result.error,
                    theme:   'error'
                });
            }
        } catch (e) {
            await LightningAlert.open({
                label:   'Error',
                message: e.body?.message || e.message,
                theme:   'error'
            });
        } finally {
            this.isSubmitting = false;
        }
    }

    formatDate(dateStr) {
        if (!dateStr) return '--';
        const d = new Date(dateStr);
        return d.toLocaleDateString('en-IN', {
            day: '2-digit', month: 'short', year: 'numeric'
        });
    }
}