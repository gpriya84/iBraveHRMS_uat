import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getFilterMetadata from '@salesforce/apex/OrgAuditLogController.getFilterMetadata';
import getFieldsForObject from '@salesforce/apex/OrgAuditLogController.getFieldsForObject';
import getAuditLogs from '@salesforce/apex/OrgAuditLogController.getAuditLogs';
import exportAuditLogsCsvData from '@salesforce/apex/OrgAuditLogController.exportAuditLogsCsvData';
import getTransactionSiblings from '@salesforce/apex/OrgAuditLogController.getTransactionSiblings';

export default class OrgAuditLogConsole extends NavigationMixin(LightningElement) {
    @api recordId;
    @api objectApiName;

    @track isLoading = false;
    @track logs = [];
    @track totalCount = 0;
    @track distinctObjects = 0;
    @track updateCount = 0;
    @track insertCount = 0;
    @track deleteCount = 0;
    @track undeleteCount = 0;

    @track objectFilterOptions = [{ label: 'All Objects', value: '' }];
    @track fieldFilterOptions = [{ label: 'All Fields', value: '' }];
    @track userFilterOptions = [{ label: 'All Users', value: '' }];
    @track orgObjects = [];

    @track selectedObject = '';
    @track selectedField = '';
    @track selectedAction = '';
    @track selectedUser = '';
    @track searchTerm = '';
    @track fromDate = null;
    @track toDate = null;
    @track pageSize = 25;
    @track pageNumber = 1;

    @track showDiffModal = false;
    @track selectedLog = {};
    @track siblingLogs = [];

    @track showConfigModal = false;
    @track configSearchTerm = '';
    @track showTrackedOnly = false;

    _searchTimer;

    actionOptions = [
        { label: 'All Actions', value: '' },
        { label: 'Update', value: 'Update' },
        { label: 'Insert', value: 'Insert' },
        { label: 'Delete', value: 'Delete' },
        { label: 'Undelete', value: 'Undelete' }
    ];

    pageSizeOptions = [
        { label: '25 / page', value: '25' },
        { label: '50 / page', value: '50' },
        { label: '100 / page', value: '100' }
    ];

    connectedCallback() {
        if (this.objectApiName) {
            this.selectedObject = this.objectApiName;
        }
        this.initConsole();
    }

    async initConsole() {
        await this.loadFilterMetadata();
        if (this.selectedObject) {
            await this.loadObjectFields(this.selectedObject);
        }
        await this.loadLogs();
    }

    get isRecordScoped() {
        return Boolean(this.recordId);
    }

    get headerTitle() {
        return this.isRecordScoped ? 'Record Field Audit History' : 'Org-Wide Audit Log';
    }

    get headerSubtitle() {
        return this.isRecordScoped
            ? 'Permanent history of field changes, inserts, and restorations for this record.'
            : 'Permanent, cross-object history showing who changed what, when, and Old vs New values in one place.';
    }

    get isFieldFilterDisabled() {
        return !this.selectedObject;
    }

    get hasLogs() {
        return this.logs && this.logs.length > 0;
    }

    get isEmptyLogs() {
        return !this.hasLogs;
    }

    get insertAndUndeleteCount() {
        return (this.insertCount || 0) + (this.undeleteCount || 0);
    }

    get pageSizeStr() {
        return String(this.pageSize);
    }

    get totalPages() {
        return this.totalCount > 0 ? Math.ceil(this.totalCount / this.pageSize) : 1;
    }

    get isFirstPage() {
        return this.pageNumber <= 1;
    }

    get isLastPage() {
        return this.pageNumber >= this.totalPages;
    }

    get pageStart() {
        return this.totalCount === 0 ? 0 : (this.pageNumber - 1) * this.pageSize + 1;
    }

    get pageEnd() {
        return Math.min(this.pageNumber * this.pageSize, this.totalCount);
    }

    get hasSiblingLogs() {
        return this.siblingLogs && this.siblingLogs.length > 1;
    }

    get filteredOrgObjects() {
        const term = (this.configSearchTerm || '').trim().toLowerCase();
        return (this.orgObjects || []).filter(o => {
            if (this.showTrackedOnly && !o.isActive) return false;
            if (!term) return true;
            return (o.label || '').toLowerCase().includes(term) || (o.apiName || '').toLowerCase().includes(term);
        });
    }

    async loadFilterMetadata() {
        try {
            const meta = await getFilterMetadata();
            const objs = (meta && meta.objectOptions) ? meta.objectOptions : [];
            const users = (meta && meta.userOptions) ? meta.userOptions : [];
            this.objectFilterOptions = [{ label: 'All Objects', value: '' }, ...objs];
            this.userFilterOptions = [{ label: 'All Users', value: '' }, ...users];
            this.orgObjects = (meta && meta.orgObjects) ? meta.orgObjects : [];
        } catch (err) {
            console.error('Failed loading audit metadata', err);
        }
    }

    async loadObjectFields(objApi) {
        if (!objApi) {
            this.fieldFilterOptions = [{ label: 'All Fields', value: '' }];
            return;
        }
        try {
            const flds = await getFieldsForObject({ objectApiName: objApi });
            this.fieldFilterOptions = [
                { label: 'All Fields', value: '' },
                { label: 'Record Lifecycle (__RECORD__)', value: '__RECORD__' },
                ...(flds || []).map(f => ({ label: f.label, value: f.value }))
            ];
        } catch (err) {
            console.error('Failed loading fields', err);
        }
    }

    async loadLogs() {
        this.isLoading = true;
        try {
            const res = await getAuditLogs({
                objectApiName: this.selectedObject || null,
                fieldApiName: this.selectedField || null,
                actionType: this.selectedAction || null,
                changedById: this.selectedUser || null,
                recordIdFilter: this.recordId || null,
                searchTerm: this.searchTerm || null,
                fromDate: this.fromDate || null,
                toDate: this.toDate || null,
                pageSize: this.pageSize,
                pageNumber: this.pageNumber
            });

            this.totalCount = res.totalCount || 0;
            this.distinctObjects = res.distinctObjects || 0;
            const ac = res.actionCounts || {};
            this.updateCount = ac.Update || 0;
            this.insertCount = ac.Insert || 0;
            this.deleteCount = ac.Delete || 0;
            this.undeleteCount = ac.Undelete || 0;

            this.logs = (res.records || []).map(r => ({
                ...r,
                changedByName: r.Changed_By__r ? r.Changed_By__r.Name : 'System',
                formattedDate: this.formatDateTime(r.Changed_Date__c),
                oldPreview: this.truncateText(r.Old_Value__c, 70),
                newPreview: this.truncateText(r.New_Value__c, 70),
                oldFullDisplay: r.Old_Value__c || '(empty)',
                newFullDisplay: r.New_Value__c || '(empty)',
                actionBadgeClass: this.getActionBadgeClass(r.Action_Type__c)
            }));
        } catch (err) {
            this.showToast('Error Loading Audit Logs', err.body ? err.body.message : err.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    formatDateTime(iso) {
        if (!iso) return '-';
        try {
            return new Intl.DateTimeFormat('en-IN', {
                day: '2-digit', month: 'short', year: 'numeric',
                hour: '2-digit', minute: '2-digit', second: '2-digit'
            }).format(new Date(iso));
        } catch (e) {
            return iso;
        }
    }

    truncateText(val, maxLen) {
        if (!val) return '—';
        return val.length > maxLen ? val.slice(0, maxLen) + '...' : val;
    }

    getActionBadgeClass(act) {
        if (act === 'Insert') return 'badge-act-insert';
        if (act === 'Update') return 'badge-act-update';
        if (act === 'Delete') return 'badge-act-delete';
        if (act === 'Undelete') return 'badge-act-undelete';
        return 'slds-badge';
    }

    async handleObjectChange(event) {
        this.selectedObject = event.detail.value;
        this.selectedField = '';
        this.pageNumber = 1;
        await this.loadObjectFields(this.selectedObject);
        await this.loadLogs();
    }

    handleFieldChange(event) {
        this.selectedField = event.detail.value;
        this.pageNumber = 1;
        this.loadLogs();
    }

    handleActionChange(event) {
        this.selectedAction = event.detail.value;
        this.pageNumber = 1;
        this.loadLogs();
    }

    handleUserChange(event) {
        this.selectedUser = event.detail.value;
        this.pageNumber = 1;
        this.loadLogs();
    }

    handleFromDateChange(event) {
        this.fromDate = event.detail.value || null;
        this.pageNumber = 1;
        this.loadLogs();
    }

    handleToDateChange(event) {
        this.toDate = event.detail.value || null;
        this.pageNumber = 1;
        this.loadLogs();
    }

    handleSearchChange(event) {
        this.searchTerm = event.detail.value;
        clearTimeout(this._searchTimer);
        this._searchTimer = setTimeout(() => {
            this.pageNumber = 1;
            this.loadLogs();
        }, 350);
    }

    toIsoDate(d) {
        return d.toISOString().slice(0, 10);
    }

    handlePresetToday() {
        const now = new Date();
        this.fromDate = this.toIsoDate(now);
        this.toDate = this.toIsoDate(now);
        this.pageNumber = 1;
        this.loadLogs();
    }

    handlePreset7Days() {
        const end = new Date();
        const start = new Date();
        start.setDate(end.getDate() - 7);
        this.fromDate = this.toIsoDate(start);
        this.toDate = this.toIsoDate(end);
        this.pageNumber = 1;
        this.loadLogs();
    }

    handlePreset30Days() {
        const end = new Date();
        const start = new Date();
        start.setDate(end.getDate() - 30);
        this.fromDate = this.toIsoDate(start);
        this.toDate = this.toIsoDate(end);
        this.pageNumber = 1;
        this.loadLogs();
    }

    handlePresetAllTime() {
        this.fromDate = null;
        this.toDate = null;
        this.pageNumber = 1;
        this.loadLogs();
    }

    async handleClearFilters() {
        if (!this.isRecordScoped) {
            this.selectedObject = '';
            this.fieldFilterOptions = [{ label: 'All Fields', value: '' }];
        }
        this.selectedField = '';
        this.selectedAction = '';
        this.selectedUser = '';
        this.searchTerm = '';
        this.fromDate = null;
        this.toDate = null;
        this.pageNumber = 1;
        await this.loadLogs();
    }

    async handleRefresh() {
        await this.loadFilterMetadata();
        await this.loadLogs();
    }

    handlePageSizeChange(event) {
        this.pageSize = parseInt(event.detail.value, 10);
        this.pageNumber = 1;
        this.loadLogs();
    }

    handlePrevPage() {
        if (!this.isFirstPage) {
            this.pageNumber -= 1;
            this.loadLogs();
        }
    }

    handleNextPage() {
        if (!this.isLastPage) {
            this.pageNumber += 1;
            this.loadLogs();
        }
    }

    handleNavigateRecord(event) {
        const recId = event.currentTarget.dataset.id;
        const objApi = event.currentTarget.dataset.obj;
        if (!recId) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: {
                recordId: recId,
                objectApiName: objApi || undefined,
                actionName: 'view'
            }
        });
    }

    async handleOpenDiffModal(event) {
        const logId = event.currentTarget.dataset.id;
        const match = this.logs.find(l => l.Id === logId);
        if (!match) return;
        this.selectedLog = match;
        this.siblingLogs = [];
        this.showDiffModal = true;
        if (match.Transaction_Id__c) {
            try {
                this.siblingLogs = await getTransactionSiblings({ transactionId: match.Transaction_Id__c });
            } catch (ignore) {}
        }
    }

    handleCloseDiffModal() {
        this.showDiffModal = false;
        this.selectedLog = {};
        this.siblingLogs = [];
    }

    handleOpenSelectedRecord() {
        if (this.selectedLog && this.selectedLog.Record_Id__c) {
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: {
                    recordId: this.selectedLog.Record_Id__c,
                    objectApiName: this.selectedLog.Object_API_Name__c || undefined,
                    actionName: 'view'
                }
            });
        }
    }

    handleOpenConfigModal() {
        this.showConfigModal = true;
    }

    handleCloseConfigModal() {
        this.showConfigModal = false;
    }

    handleConfigSearchChange(event) {
        this.configSearchTerm = event.detail.value;
    }

    handleShowTrackedOnlyChange(event) {
        this.showTrackedOnly = event.detail.checked;
    }

    handleCopyTriggerSnippet(event) {
        const apiName = event.currentTarget.dataset.api;
        const obj = this.orgObjects.find(o => o.apiName === apiName);
        if (obj && navigator.clipboard) {
            navigator.clipboard.writeText(obj.triggerSnippet);
            this.showToast('Copied Trigger Snippet', `1-line audit trigger for ${apiName} copied to clipboard.`, 'success');
        }
    }

    async handleExportCsv() {
        try {
            const rows = await exportAuditLogsCsvData({
                objectApiName: this.selectedObject || null,
                fieldApiName: this.selectedField || null,
                actionType: this.selectedAction || null,
                changedById: this.selectedUser || null,
                recordIdFilter: this.recordId || null,
                searchTerm: this.searchTerm || null,
                fromDate: this.fromDate || null,
                toDate: this.toDate || null
            });

            if (!rows || rows.length === 0) {
                this.showToast('No Data', 'No matching audit rows to export.', 'warning');
                return;
            }

            const esc = v => `"${String(v == null ? '' : v).replace(/"/g, '""')}"`;
            const headers = [
                'Log Number', 'Changed Date', 'Changed By', 'Object Label', 'Object API',
                'Record Name', 'Record Id', 'Action', 'Field Label', 'Field API', 'Old Value', 'New Value', 'Transaction Id'
            ];
            const csvLines = [headers.map(esc).join(',')];
            rows.forEach(r => {
                csvLines.push([
                    r.Name,
                    r.Changed_Date__c,
                    r.Changed_By__r ? r.Changed_By__r.Name : 'System',
                    r.Object_Label__c,
                    r.Object_API_Name__c,
                    r.Record_Name__c,
                    r.Record_Id__c,
                    r.Action_Type__c,
                    r.Field_Label__c,
                    r.Field_API_Name__c,
                    r.Old_Value__c,
                    r.New_Value__c,
                    r.Transaction_Id__c
                ].map(esc).join(','));
            });

            const blob = new Blob([csvLines.join('\n')], { type: 'text/csv;charset=utf-8;' });
            const url = URL.createObjectURL(blob);
            const a = document.createElement('a');
            a.href = url;
            a.download = `Org_Audit_Log_${new Date().toISOString().slice(0, 10)}.csv`;
            document.body.appendChild(a);
            a.click();
            document.body.removeChild(a);
            URL.revokeObjectURL(url);

            this.showToast('Exported CSV', `${rows.length} audit log row(s) exported.`, 'success');
        } catch (err) {
            this.showToast('Export Failed', err.body ? err.body.message : err.message, 'error');
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
