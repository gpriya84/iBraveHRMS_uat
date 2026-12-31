import { LightningElement, track, wire } from 'lwc';
import Id from '@salesforce/user/Id';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningAlert from 'lightning/alert';

// Apex
import getManagerInfo from '@salesforce/apex/WFH_Request.getManagerInfoforWFH';
import submitWorkFromHomeRequest from '@salesforce/apex/WFH_Request.submitWorkFromHomeRequest';
import getMyWFHRequests from '@salesforce/apex/WFH_Request.getMyWFHRequests';
import getPublicHolidaysForDateRange from '@salesforce/apex/WFH_Request.getPublicHolidaysForDateRange';
import checkOverlappingRequests from '@salesforce/apex/WFH_Request.checkOverlappingRequests';
import cancelWorkFromHomeRequest from '@salesforce/apex/WFH_Request.cancelWorkFromHomeRequest';
import revokeOrCancelWorkFromHomeRequest from '@salesforce/apex/WFH_Request.revokeOrCancelWorkFromHomeRequest';
import { refreshApex } from '@salesforce/apex';


export default class WorkFromHomeRequest extends LightningElement {

    // ================= UI STATE =================
    @track showForm = false;
    @track showCalculation = false;
    @track hasOverlap = false;
    @track overlapMessage = '';

    // ================= FORM DATA =================
    @track startDate;
    @track endDate;
    @track reason;
    // ================= CALCULATION DATA =================
    @track totalDays = 0;
    @track workingDays = 0;
    @track weekendDays = 0;
    @track holidayDays = 0;
    @track excludedDates = [];
    // ================= USER INFO =================
    employeeId = Id;
    @track employeeName = '';
    @track employmentType = '';
    @track managerId = '';
    @track managerName = '';
@track showManagementWarning = false;  // ✅ ADD — for 6+ days banner
    // ================= TABLE DATA =================
    @track requests = [];
    @track allRequests = [];
    @track paginatedRequests = [];
    @track currentPage = 1;
    @track recordsPerPage = 5;
    @track totalRecords = 0;
    @track totalPages = 1;
    @track paginationStart = 0;
    @track paginationEnd = 0;
    wiredResult;

    // Cancellation / Revoke modal tracking
    @track showCancelModal = false;
    @track selectedRequestToCancel = null;
    @track cancelReason = '';
    @track isCancelling = false;
    @track revokeEffectiveFromDate = '';
    @track minEffectiveDate = '';
    @track maxEffectiveDate = '';

    columns = [
        { 
            label: 'Start Date', 
            fieldName: 'Start_Date__c', 
            type: 'date',
            cellAttributes: { alignment: 'left' }
        },
        { 
            label: 'End Date', 
            fieldName: 'End_Date__c', 
            type: 'date',
            cellAttributes: { alignment: 'left' }
        },
        { 
            label: 'Working Days', 
            fieldName: 'Number_of_Days__c', 
            type: 'number',
            cellAttributes: { alignment: 'center' }
        },
        { 
            label: 'Reason', 
            fieldName: 'Reason__c',
            wrapText: true,
            cellAttributes: { alignment: 'left' }
        },
        { 
            label: 'Status', 
            fieldName: 'Status__c',
            type: 'text',
            cellAttributes: { 
                alignment: 'center',
                class: { fieldName: 'statusClass' }
            }
        },
        {
            type: 'button',
            typeAttributes: {
                label: { fieldName: 'actionLabel' },
                name: 'cancel_or_revoke',
                title: { fieldName: 'actionTitle' },
                variant: 'destructive-text',
                disabled: { fieldName: 'isCancelDisabled' }
            },
            cellAttributes: { alignment: 'center' }
        }
    ];

    // ================= LOAD TABLE =================
    @wire(getMyWFHRequests)
    wiredRequests(result) {
        this.wiredResult = result;
        if (result.data) {
            const todayStr = this.today;
            // Status-aware Cancel (Pending) vs Revoke (Approved) + past/terminal checks
            this.allRequests = result.data.map(record => {
                const isApproved = record.Status__c === 'Approved';
                const isCancelledOrRejected =
                    record.Status__c === 'Cancelled' ||
                    record.Status__c === 'Rejected' ||
                    record.Status__c === 'Completed';
                const isPast = record.End_Date__c < todayStr;
                return {
                    ...record,
                    statusClass: this.getStatusClass(record.Status__c),
                    actionLabel: isApproved ? 'Revoke' : 'Cancel',
                    actionTitle: isApproved ? 'Revoke Approved WFH Request' : 'Cancel Pending WFH Request',
                    isCancelDisabled: isCancelledOrRejected || isPast
                };
            });
            this.requests = this.allRequests;
            this.totalRecords = this.allRequests.length;
            this.calculateTotalPages();
            this.updatePaginatedData();
        } else if (result.error) {
            console.error('Error loading requests:', result.error);
            this.showToast('Error', 'Unable to load requests', 'error');
        }
    }

    // ================= PAGINATION COMPUTED =================
    get isFirstPage() {
        return this.currentPage === 1;
    }

    get isLastPage() {
        return this.currentPage === this.totalPages;
    }

    get recordsPerPageOptions() {
        return [
            { label: '5', value: '5' },
            { label: '10', value: '10' },
            { label: '15', value: '15' },
            { label: '25', value: '25' }
        ];
    }

    // ================= PAGINATION LOGIC =================
    calculateTotalPages() {
        this.totalPages = Math.ceil(this.totalRecords / this.recordsPerPage);
        if (this.currentPage > this.totalPages && this.totalPages > 0) {
            this.currentPage = this.totalPages;
        }
    }

    updatePaginatedData() {
        const startIndex = (this.currentPage - 1) * this.recordsPerPage;
        const endIndex = Math.min(startIndex + this.recordsPerPage, this.totalRecords);

        this.paginatedRequests = this.allRequests.slice(startIndex, endIndex);

        this.paginationStart = this.totalRecords > 0 ? startIndex + 1 : 0;
        this.paginationEnd = endIndex;
    }

    // ================= PAGINATION HANDLERS =================
    handleFirstPage() {
        this.currentPage = 1;
        this.updatePaginatedData();
    }

    handlePreviousPage() {
        if (this.currentPage > 1) {
            this.currentPage--;
            this.updatePaginatedData();
        }
    }

    handleNextPage() {
        if (this.currentPage < this.totalPages) {
            this.currentPage++;
            this.updatePaginatedData();
        }
    }

    handleLastPage() {
        this.currentPage = this.totalPages;
        this.updatePaginatedData();
    }

    handleRecordsPerPageChange(event) {
        this.recordsPerPage = parseInt(event.detail.value, 10);
        this.currentPage = 1;
        this.calculateTotalPages();
        this.updatePaginatedData();
    }

    // ================= LIFECYCLE =================
    connectedCallback() {
        this.loadManagerInfo();
    }

    // ================= LOAD MANAGER INFO =================
    loadManagerInfo() {
        getManagerInfo({ employeeId: this.employeeId })
            .then(result => {
                this.managerId = result.managerId;
                this.managerName = result.managerName;
                this.employeeName = result.employeeName;
                this.employmentType = result.employmentType;
            })
            .catch(error => {
                console.error('Error loading manager info:', error);
                this.managerName = 'No manager assigned';
                this.showToast('Warning', 'Unable to load manager information', 'warning');
            });
    }

    // ================= FORM HANDLERS =================
   async handleChange(event) {
        const fieldName = event.target.name;
        const value = event.target.value;
        this[fieldName] = value;

        // Validate end date is after start date
        if (fieldName === 'endDate' && this.startDate && value < this.startDate) {
            event.target.setCustomValidity('End date must be after start date');
            event.target.reportValidity();
        } else if (fieldName === 'startDate' && this.endDate && value > this.endDate) {
            event.target.setCustomValidity('Start date must be before end date');
            event.target.reportValidity();
        } else {

            event.target.setCustomValidity('');
        }
    


        // Calculate working days when both dates are selected
        if (this.startDate && this.endDate && this.endDate >= this.startDate) {
            //this.calculateWorkingDays();
             await this.calculateWorkingDays();
            await this.checkForOverlaps();
        } else {
            this.showCalculation = false;
            this.hasOverlap = false;
        }
    }


    // ================= CHECK FOR OVERLAPPING REQUESTS =================
    async checkForOverlaps() {
        try {
            const result = await checkOverlappingRequests({
                startDate: this.startDate,
                endDate: this.endDate,
                employeeId: this.employeeId
            });

            this.hasOverlap = result.hasOverlap;
            this.overlapMessage = result.message || '';

        } catch (error) {
            console.error('Error checking overlaps:', error);
            this.hasOverlap = false;
            this.overlapMessage = '';
        }
    }



    // ================= CALCULATE WORKING DAYS =================
    async calculateWorkingDays() {
        try {
            const start = new Date(this.startDate);
            const end = new Date(this.endDate);
            
            // Get public holidays from server
            const holidays = await getPublicHolidaysForDateRange({
                startDate: this.startDate,
                endDate: this.endDate
            });

            const holidaySet = new Set(holidays.map(h => h.Holiday_Date__c));
            
            let totalDays = 0;
            let workingDays = 0;
            let weekendDays = 0;
            let holidayDays = 0;
            const excludedDates = [];

            let currentDate = new Date(start);
            
            while (currentDate <= end) {
                totalDays++;
                const dateString = this.formatDate(currentDate);
                const dayOfWeek = currentDate.getDay(); // 0=Sunday, 6=Saturday
                
                const isWeekend = (dayOfWeek === 0 || dayOfWeek === 6);
                const isHoliday = holidaySet.has(dateString);
                
                if (isWeekend) {
                    weekendDays++;
                    excludedDates.push({
                        date: this.formatDateDisplay(currentDate),
                        reason: 'Weekend',
                        class: 'weekend-tag'
                    });
                } else if (isHoliday) {
                    holidayDays++;
                    excludedDates.push({
                        date: this.formatDateDisplay(currentDate),
                        reason: 'Holiday',
                        class: 'holiday-tag'
                    });
                } else {
                    workingDays++;
                }
                
                currentDate.setDate(currentDate.getDate() + 1);
            }

            this.totalDays = totalDays;
            this.workingDays = workingDays;
            this.weekendDays = weekendDays;
            this.holidayDays = holidayDays;
            this.excludedDates = excludedDates;
            this.showCalculation = true;
            this.showManagementWarning = (workingDays >= 6);

        } catch (error) {
            console.error('Error calculating working days:', error);
            this.showCalculation = false;
            // ✅ ADD: Show Management warning banner for 6+ days
this.showManagementWarning = (workingDays >= 6);
        }
    }



    handleNewRequest() {
        if (!this.managerName || this.managerName === 'No manager assigned') {
            this.showToast(
                'Error', 
                'You must have a manager assigned to submit a WFH request', 
                'error'
            );
            return;
        }
        this.resetForm();
        this.showForm = true;
    }

    handleCancel() {
        this.showForm = false;
        this.resetForm();
    }

    // ================= SUBMIT (REAL SAVE) =================
    handleSubmit() {
        console.log('🔵 Submit clicked');
        // Validate all required fields
        if (!this.startDate || !this.endDate || !this.reason) {
           // this.showToast('Error', 'Please fill all required fields', 'error');
            LightningAlert.open({
    message: 'Please fill all required fields',
    theme: 'error',   // error | warning | success | info
    label: 'Error'
});
            return;
        }

        // Additional date validation
        if (this.endDate < this.startDate) {
            //this.showToast('Error', 'End date must be after start date', 'error');
            LightningAlert.open({
    message: 'End date must be after start date',
    theme: 'error',   // error | warning | success | info
    label: 'Error'
});
            return;
        }

        // ✅ Check for overlapping requests
        if (this.hasOverlap) {
            LightningAlert.open({
                message: this.overlapMessage,
                theme: 'warning',
                label: 'Overlapping Request Found'
            });
            return;
        }

        if (this.workingDays === 0) {
            LightningAlert.open({
                message: 'No working days found in selected date range. Please select dates that include at least one working day.',
                theme: 'error',
                label: 'Error'
            });
            return;
        }
        // ✅ Block 6+ days
if (this.workingDays >= 6) {
    LightningAlert.open({
        message: 'WFH requests above 5 days require Management approval. ' +
                 'Please contact your Manager and HR directly to get approval.',
        theme: 'warning',
        label: 'Management Approval Required'
    });
    return;
}

console.log('✅ All validations passed');
    console.log('📅 Start Date:', this.startDate);
    console.log('📅 End Date:', this.endDate);
    console.log('📝 Reason:', this.reason);
    console.log('📊 Working Days:', this.workingDays);



        const requestRec = {
            Start_Date__c: this.startDate,
            End_Date__c: this.endDate,
            Reason__c: this.reason
        };

          console.log('🚀 Calling Apex with:', JSON.stringify(requestRec));


        submitWorkFromHomeRequest({ wfhRequest: requestRec })
            .then(() => {
                // this.showToast(
                //     'Success',
                //     'Work From Home request submitted successfully. Your manager will be notified.',
                //     'success'
                // );
 LightningAlert.open({
    message: 'Work From Home request submitted successfully. Your manager will be notified.',
    theme: 'success', // success | error | warning | info
    label: 'Success'
});


                this.showForm = false;
                this.resetForm();
                return refreshApex(this.wiredResult);
            })
            .catch(error => {
                console.error('Error submitting request:', error);
                console.error('Full error object:', JSON.stringify(error, null, 2));
            console.error('Error body:', error.body);
            console.error('Error message:', error.body?.message);
            console.error('Error output:', error.body?.output);
            console.error('Error stackTrace:', error.body?.stackTrace);
                //const errorMessage = error.body?.message || 'An error occurred while submitting your request';
                //this.showToast('Error', errorMessage, 'error');
                // Extract the actual error message
            let errorMessage = 'An error occurred while submitting your request';
            
            if (error.body?.message) {
                errorMessage = error.body.message;
            } else if (error.body?.output?.errors && error.body.output.errors.length > 0) {
                errorMessage = error.body.output.errors[0].message;
            } else if (error.message) {
                errorMessage = error.message;
            }
            
            console.log('📢 Displaying error to user:', errorMessage);
            console.log('📢 Full error details:', {
                status: error.status,
                statusText: error.statusText,
                message: errorMessage
            });
            
            // Show detailed error to user
            LightningAlert.open({
                message: errorMessage + ' (Check browser console for details)',
                theme: 'error',
                label: 'Submission Failed'
            });
        
            });
    }

    // ================= HELPER METHODS =================
    resetForm() {
        this.startDate = null;
        this.endDate = null;
        this.reason = '';
        this.showCalculation = false;
        this.hasOverlap = false;
        this.overlapMessage = '';
        this.workingDays = 0;
        this.totalDays = 0;
        this.weekendDays = 0;
        this.holidayDays = 0;
        this.excludedDates = [];
         this.showManagementWarning = false; // ✅ ADD THIS
        
        // Clear any validation errors
        const inputs = this.template.querySelectorAll('lightning-input, lightning-textarea');
        inputs.forEach(input => {
            if (input.setCustomValidity) {
                input.setCustomValidity('');
                input.reportValidity();
            }
        });
    }

    formatDate(date) {
        const year = date.getFullYear();
        const month = String(date.getMonth() + 1).padStart(2, '0');
        const day = String(date.getDate()).padStart(2, '0');
        return `${year}-${month}-${day}`;
    }

    formatDateDisplay(date) {
        const options = { weekday: 'short', month: 'short', day: 'numeric' };
        return date.toLocaleDateString('en-US', options);
    }

    getStatusClass(status) {
        if (!status) return '';
        
        const statusLower = status.toLowerCase();
        if (statusLower.includes('approved')) {
            return 'status-approved';
        } else if (statusLower.includes('rejected')) {
            return 'status-rejected';
        } else if (statusLower.includes('pending')) {
            return 'status-pending';
        } else if (statusLower.includes('cancelled')) {
            return 'status-cancelled';
        }
        return '';
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({ 
                title, 
                message, 
                variant,
                mode: 'dismissable'
            })
        );
    }

    // Inside your WorkFromHomeRequest class
handleRefresh() {
    this.showToast('Loading', 'Refreshing requests...', 'info');
    return refreshApex(this.wiredResult);
}

    // ================= GETTERS =================
    get today() {
        return this.formatDate(new Date());
    }

    get hasRequests() {
        return this.requests && this.requests.length > 0;
    }

    // ✅ FIXED: Added missing getter for excluded dates
    get hasExcludedDates() {
        return this.excludedDates && this.excludedDates.length > 0;
    }

    // ================= CANCELLATION / REVOKE HANDLERS =================
    handleRowAction(event) {
        const actionName = event.detail.action.name;
        const row = event.detail.row;

        if (actionName === 'cancel_or_revoke' || actionName === 'cancel') {
            this.selectedRequestToCancel = row;
            this.cancelReason = '';
            const todayStr = this.today;
            this.minEffectiveDate = row.Start_Date__c > todayStr ? row.Start_Date__c : todayStr;
            this.maxEffectiveDate = row.End_Date__c;
            this.revokeEffectiveFromDate = this.minEffectiveDate;
            this.showCancelModal = true;
        }
    }

    closeCancelModal() {
        this.showCancelModal = false;
        this.selectedRequestToCancel = null;
        this.cancelReason = '';
        this.revokeEffectiveFromDate = '';
        this.minEffectiveDate = '';
        this.maxEffectiveDate = '';
        this.isCancelling = false;
    }

    handleCancelReasonChange(event) {
        this.cancelReason = event.target.value;
    }

    handleRevokeDateChange(event) {
        this.revokeEffectiveFromDate = event.target.value;
    }

    get isModalRevoke() {
        return this.selectedRequestToCancel && this.selectedRequestToCancel.Status__c === 'Approved';
    }

    get showRevokeDatePicker() {
        return (
            this.isModalRevoke &&
            this.selectedRequestToCancel.Start_Date__c < this.selectedRequestToCancel.End_Date__c &&
            this.minEffectiveDate <= this.maxEffectiveDate
        );
    }

    get modalActionTitle() {
        return this.isModalRevoke ? 'Revoke Approved WFH Request' : 'Cancel Work From Home Request';
    }

    get modalConfirmButtonLabel() {
        return this.isModalRevoke ? 'Confirm Revoke' : 'Confirm Cancellation';
    }

    get modalActionVerbLower() {
        return this.isModalRevoke ? 'revoke' : 'cancel';
    }

    get modalReasonLabel() {
        return this.isModalRevoke ? 'Reason for Revoking' : 'Reason for Cancellation';
    }

    get modalHeaderStyle() {
        return this.isModalRevoke
            ? 'background:#fff7ed; border-bottom: 1px solid #fed7aa;'
            : 'background:#fef2f2; border-bottom: 1px solid #fee2e2;';
    }

    get modalHeadingStyle() {
        return this.isModalRevoke
            ? 'color: #c2410c; font-weight: 600;'
            : 'color: #b91c1c; font-weight: 600;';
    }

    get isPartialRevokeSelected() {
        return (
            this.isModalRevoke &&
            this.revokeEffectiveFromDate &&
            this.selectedRequestToCancel &&
            this.revokeEffectiveFromDate > this.selectedRequestToCancel.Start_Date__c
        );
    }

    get partialRevokeSummaryText() {
        if (!this.selectedRequestToCancel) return '';
        if (this.isPartialRevokeSelected) {
            return `Only days from ${this.revokeEffectiveFromDate} to ${this.selectedRequestToCancel.End_Date__c} will be revoked; earlier completed WFH days will remain Approved.`;
        }
        return `The entire approved WFH (${this.selectedRequestToCancel.Start_Date__c} to ${this.selectedRequestToCancel.End_Date__c}) will be revoked.`;
    }

    get cancelModalDateRange() {
        if (!this.selectedRequestToCancel) return '';
        return `${this.selectedRequestToCancel.Start_Date__c} to ${this.selectedRequestToCancel.End_Date__c}`;
    }

    get cancelModalDays() {
        return this.selectedRequestToCancel ? this.selectedRequestToCancel.Number_of_Days__c : 0;
    }

    get cancelModalDaysPlural() {
        return this.cancelModalDays > 1 ? 's' : '';
    }

    async confirmCancelRequest() {
        if (!this.cancelReason || !this.cancelReason.trim()) {
            LightningAlert.open({
                message: `Please provide a reason for ${this.isModalRevoke ? 'revoking' : 'cancelling'} your WFH request.`,
                theme: 'error',
                label: 'Reason Required'
            });
            return;
        }

        if (this.showRevokeDatePicker) {
            if (!this.revokeEffectiveFromDate ||
                this.revokeEffectiveFromDate < this.minEffectiveDate ||
                this.revokeEffectiveFromDate > this.maxEffectiveDate) {
                LightningAlert.open({
                    message: `Please choose an effective revoke date between ${this.minEffectiveDate} and ${this.maxEffectiveDate}.`,
                    theme: 'error',
                    label: 'Invalid Date'
                });
                return;
            }
        }

        this.isCancelling = true;
        try {
            const res = this.isModalRevoke
                ? await revokeOrCancelWorkFromHomeRequest({
                    wfhRequestId: this.selectedRequestToCancel.Id,
                    cancelReason: this.cancelReason.trim(),
                    effectiveFromDate: this.revokeEffectiveFromDate || null
                })
                : await cancelWorkFromHomeRequest({
                    wfhRequestId: this.selectedRequestToCancel.Id,
                    cancelReason: this.cancelReason.trim()
                });

            const successMsg = (res && res.message)
                ? `${res.message} Your manager has been notified.`
                : `Your Work From Home request has been ${this.isModalRevoke ? 'revoked' : 'cancelled'}. Your manager has been notified.`;

            LightningAlert.open({
                message: successMsg,
                theme: 'success',
                label: this.isModalRevoke ? 'WFH Revoked' : 'Request Cancelled'
            });

            this.closeCancelModal();
            await refreshApex(this.wiredResult);
        } catch (error) {
            console.error('Error cancelling/revoking WFH request:', error);
            let errorMsg = `Failed to ${this.isModalRevoke ? 'revoke' : 'cancel'} WFH request.`;
            if (error.body && error.body.message) {
                errorMsg = error.body.message;
            } else if (error.message) {
                errorMsg = error.message;
            }
            LightningAlert.open({
                message: errorMsg,
                theme: 'error',
                label: this.isModalRevoke ? 'Revoke Failed' : 'Cancellation Failed'
            });
        } finally {
            this.isCancelling = false;
        }
    }
}
