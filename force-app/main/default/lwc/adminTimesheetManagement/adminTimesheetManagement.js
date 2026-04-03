import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';
import getDashboardStats from '@salesforce/apex/TimesheetAdminController.getDashboardStats';
import getTimesheetEntries from '@salesforce/apex/TimesheetAdminController.getTimesheetEntries';
import searchFilterOptions from '@salesforce/apex/TimesheetAdminController.searchFilterOptions';
import getFilterOptions from '@salesforce/apex/TimesheetAdminController.getFilterOptions';
import getAdminTimesheetSummary from '@salesforce/apex/TimesheetAdminController.getAdminTimesheetSummary';

export default class AdminTimesheetManagement extends LightningElement {
    
    @track stats = {
        totalHours: 0,
        targetHours: 0,
        pendingApprovals: 0,
        pendingHours: 0,
        approvedHours: 0,
        rejectedEntries: 0,
        rejectedHours: 0,
        totalEmployees: 0,
        totalLeaveHours: 0,
        totalLeaveDays: 0,
        avgProductivity: 0
    };

    @track employeeProductivity = [];
    @track tsSummaryRows = [];
    @track tsSummaryLoading = false;
    summaryView = 'monthly'; // 'today' | 'weekly' | 'monthly'

    // Drill-down UI state
    @track selectedDrillEmployee = null;
    @track drillEntries = [];
    @track drillProjectSummary = [];
    
    get showDrillDown() { return this.selectedDrillEmployee != null; }

    get tsBtnToday()   { return this.summaryView === 'today'   ? 'sv-btn sv-btn-active' : 'sv-btn'; }
    get tsBtnWeekly()  { return this.summaryView === 'weekly'  ? 'sv-btn sv-btn-active' : 'sv-btn'; }
    get tsBtnMonthly() { return this.summaryView === 'monthly' ? 'sv-btn sv-btn-active' : 'sv-btn'; }

    get hasTsSummaryRows() { return this.tsSummaryRows.length > 0; }

    // Totals row for footer
    get tsTotalLogBill()    { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.loggedBillable,   0).toFixed(2)); }
    get tsTotalLogNonBill() { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.loggedNonBillable,0).toFixed(2)); }
    get tsTotalLogShadow()  { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.loggedShadow,    0).toFixed(2)); }
    get tsTotalLogged()     { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.loggedTotal,     0).toFixed(2)); }
    get tsTotalAppBill()    { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.approvedBillable,   0).toFixed(2)); }
    get tsTotalAppNonBill() { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.approvedNonBillable,0).toFixed(2)); }
    get tsTotalAppShadow()  { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.approvedShadow,    0).toFixed(2)); }
    get tsTotalApproved()   { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.approvedTotal,    0).toFixed(2)); }
    get tsTotalRejBill()    { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.rejectedBillable,   0).toFixed(2)); }
    get tsTotalRejNonBill() { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.rejectedNonBillable,0).toFixed(2)); }
    get tsTotalRejShadow()  { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.rejectedShadow,    0).toFixed(2)); }
    get tsTotalRejected()   { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.rejectedTotal,   0).toFixed(2)); }
    get tsTotalLeave()      { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.leaveHours,      0).toFixed(2)); }
    get tsTotalTarget()     { return this.formatHrs(this.tsSummaryRows.reduce((a,r) => a + r.targetHours,     0).toFixed(2)); }
    get tsAvgProd() {
        if (!this.tsSummaryRows.length) return '0%';
        const avg = this.tsSummaryRows.reduce((a,r) => a + r.productivityRate, 0) / this.tsSummaryRows.length;
        return avg.toFixed(1) + '%';
    }
    
@track employeeSearch = '';
@track departmentSearch = '';
@track projectSearch = '';

@track filteredEmployeeResults = [];
@track filteredDepartmentResults = [];
@track filteredProjectResults = [];

@track showEmployeeDropdown = false;
@track showDepartmentDropdown = false;
@track showProjectDropdown = false;

    @track filteredEntries = [];
    @track allEntries = [];
    @track paginatedEntries = [];
    @track employeeOptions = [];
    @track departmentOptions = [];
    @track projectOptions = [];
    @track statusOptions = [];
    
     debounceTimeout;
    selectedEmployee = '';
    selectedDepartment = '';
    selectedProject = '';
    selectedStatus = '';
    searchTerm = '';
  // Pagination properties
    pageSize = 10;
    
    // Summary Pagination
    sumCurrentPage = 1;
    sumTotalPages = 1;
    @track sumPageNumbers = [];
    @track paginatedSummaryRows = [];

    // Drill-Down Pagination
    drillCurrentPage = 1;
    drillTotalPages = 1;
    @track drillPageNumbers = [];
    @track paginatedDrillEntries = [];

    get pageSizeOptions() {
        return [
            { label: '5', value: '5' },
            { label: '10', value: '10' },
            { label: '20', value: '20' },
            { label: '50', value: '50' }
        ];
    }

    currentMonth = new Date().getMonth();
    currentYear = new Date().getFullYear();
    currentWeekStart = null;
    currentDate = new Date();
    viewMode = 'monthly'; // 'monthly', 'weekly', or 'daily'

    isLoading = false;
    selectedEntryId = '';
   
    wiredStatsResult;
    wiredEntriesResult;

    connectedCallback() {
        const today = new Date();
        this.currentWeekStart = this.getWeekStartDate(today);
        this.loadFilterOptions();
        this.loadData();
    }
    
    // Get Monday of the current week
    getWeekStartDate(date) {
        const d = new Date(date);
        const day = d.getDay();
        const diff = d.getDate() - day + (day === 0 ? -6 : 1);
        return new Date(d.setDate(diff));
    }

    // Get date range label based on view mode
    get dateRangeLabel() {
        if (this.viewMode === 'weekly') {
            const weekEnd = new Date(this.currentWeekStart);
            weekEnd.setDate(weekEnd.getDate() + 6);
            
            const startStr = this.formatShortDate(this.currentWeekStart);
            const endStr = this.formatShortDate(weekEnd);
            
            return `${startStr} - ${endStr}`;
        } else if (this.viewMode === 'daily') {
            return this.formatFullDate(this.currentDate);
        } else {
            const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 
                               'July', 'August', 'September', 'October', 'November', 'December'];
            return `${monthNames[this.currentMonth]} ${this.currentYear}`;
        }
    }

    get viewModeLabel() {
        if (this.viewMode === 'monthly') return 'Switch to Weekly';
        if (this.viewMode === 'weekly') return 'Switch to Daily';
        return 'Switch to Monthly';
    }

    get hasEntries() {
        return this.filteredEntries && this.filteredEntries.length > 0;
    }
get hasActiveFilters() {
        return this.selectedEmployee || this.selectedDepartment || this.selectedProject || this.selectedStatus;
    }
    get paginationLabel() {
        const start = (this.currentPage - 1) * this.pageSize + 1;
        const end = Math.min(this.currentPage * this.pageSize, this.filteredEntries.length);
        return `Showing ${start} to ${end} of ${this.filteredEntries.length} entries`;
    }

    get canPreviousPage() {
        return this.currentPage > 1;
    }

    get canNextPage() {
        return this.currentPage < this.totalPages;
    }
    formatShortDate(date) {
        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
        return `${months[date.getMonth()]} ${date.getDate()}`;
    }

    formatFullDate(date) {
        const months = ['January', 'February', 'March', 'April', 'May', 'June', 
                       'July', 'August', 'September', 'October', 'November', 'December'];
        return `${months[date.getMonth()]} ${date.getDate()}, ${date.getFullYear()}`;
    }

    // Calculate start date based on view mode
    get startDate() {
        if (this.viewMode === 'weekly') {
            return this.formatDateForAPI(this.currentWeekStart);
        } else {
            const firstDay = new Date(this.currentYear, this.currentMonth, 1);
            return this.formatDateForAPI(firstDay);
        }
    }

    // Calculate end date based on view mode
    get endDate() {
        if (this.viewMode === 'weekly') {
            const weekEnd = new Date(this.currentWeekStart);
            weekEnd.setDate(weekEnd.getDate() + 6);
            return this.formatDateForAPI(weekEnd);
        } else {
            const lastDay = new Date(this.currentYear, this.currentMonth + 1, 0);
            return this.formatDateForAPI(lastDay);
        }
    }

    get actualStartDate() {
        if (this.viewMode === 'daily') {
            return this.formatDateForAPI(this.currentDate);
        }
        return this.startDate;
    }

    get actualEndDate() {
        let date;
        if (this.viewMode === 'daily') {
            date = this.currentDate;
        } else {
            date = this.endDate;
        }
        
        // Cap at today for productivity calculations if the range extends into the future
        const apiDate = typeof date === 'string' ? date : this.formatDateForAPI(date);
        const todayStr = this.formatDateForAPI(new Date());
        return apiDate > todayStr ? todayStr : apiDate;
    }

    // Format date to YYYY-MM-DD for API calls
    formatDateForAPI(date) {
        const year = date.getFullYear();
        const month = String(date.getMonth() + 1).padStart(2, '0');
        const day = String(date.getDate()).padStart(2, '0');
        return `${year}-${month}-${day}`;
    }

    // Load filter options from server
    async loadFilterOptions() {
        try {
            const results = await Promise.all([
                getFilterOptions({ filterType: 'employees' }),
                getFilterOptions({ filterType: 'departments' }),
                getFilterOptions({ filterType: 'projects' }),
                getFilterOptions({ filterType: 'status' })
            ]);

            this.employeeOptions = [
                { label: 'All Employees', value: '' },
                ...results[0].map(e => ({ label: e, value: e }))
            ];
            this.departmentOptions = [
                { label: 'All Departments', value: '' },
                ...results[1].map(d => ({ label: d, value: d }))
            ];
            this.projectOptions = [
                { label: 'All Projects', value: '' },
                ...results[2].map(p => ({ label: p, value: p }))
            ];
            this.statusOptions = [
                { label: 'All Status', value: '' },
                ...results[3].map(s => ({ label: s, value: s }))
            ];
           
        

        } catch (error) {
            console.error('Error loading filter options:', error);
            this.showToast('Error', 'Failed to load filter options', 'error');
        }
    }

    // Load timesheet data
    async loadData() {
        this.isLoading = true;
        try {
            const [statsData, entriesData, summaryData] = await Promise.all([
                getDashboardStats({ 
                    startDate: this.actualStartDate, 
                    endDate: this.actualEndDate 
                }),
                getTimesheetEntries({
                    startDate: this.actualStartDate,
                    endDate: this.actualEndDate,
                    employeeFilter: this.selectedEmployee,
                    departmentFilter: this.selectedDepartment,
                    projectFilter: this.selectedProject,
                    statusFilter: this.selectedStatus
                }),
                getAdminTimesheetSummary({
                    startDateStr: this.actualStartDate,
                    endDateStr: this.actualEndDate,
                    departmentFilter: this.selectedDepartment,
                    employeeFilter: this.selectedEmployee
                })
            ]);
            console.log('Stats received:', statsData);
            console.log('Entries received:', entriesData.length);
            console.log('Summary rows:', summaryData.length);

            this.stats = statsData;
            this.allEntries = entriesData.map(entry => ({
                ...entry,
                statusClass: this.getStatusClass(entry.status)
            }));
            this.tsSummaryRows = summaryData.map(row => ({
                ...row,
                initials: this.getInitials(row.name),
                loggedBillableDisplay:    this.formatHrs(row.loggedBillable),
                loggedNonBillableDisplay: this.formatHrs(row.loggedNonBillable),
                loggedShadowDisplay:      this.formatHrs(row.loggedShadow),
                loggedTotalDisplay:       this.formatHrs(row.loggedTotal),
                approvedBillableDisplay:    this.formatHrs(row.approvedBillable),
                approvedNonBillableDisplay: this.formatHrs(row.approvedNonBillable),
                approvedShadowDisplay:      this.formatHrs(row.approvedShadow),
                approvedTotalDisplay:       this.formatHrs(row.approvedTotal),
                rejectedBillableDisplay:    this.formatHrs(row.rejectedBillable),
                rejectedNonBillableDisplay: this.formatHrs(row.rejectedNonBillable),
                rejectedShadowDisplay:      this.formatHrs(row.rejectedShadow),
                rejectedTotalDisplay:       this.formatHrs(row.rejectedTotal),
                prodBillableDisplay:    row.prodBillable    + '%',
                prodNonBillableDisplay: row.prodNonBillable + '%',
                prodShadowDisplay:      row.prodShadow      + '%',
                prodTotalDisplay:       row.productivityRate + '%',
                prodTotalClass:         this.getProdClass(row.productivityRate),
                targetDisplay:          this.formatHrs(row.targetHours),
                leaveDisplay:           this.formatHrs(row.leaveHours),
                leaveDaysDisplay:       row.leaveDays + 'd'
            }));
            
            this.sumCurrentPage = 1;
            this.updateSumPagination();

            this.applyFilters();
            
            // If a drill down is active, refresh its data
            if (this.selectedDrillEmployee) {
                this.drillEntries = this.allEntries.filter(e => e.employeeName === this.selectedDrillEmployee);
                this.calculateProjectSummary(this.drillEntries);
                this.drillCurrentPage = 1;
                this.updateDrillPagination();
            }

            if (this.filteredEntries.length === 0) {
                console.warn('No entries found after filtering');
            }
        } catch (error) {
            console.error('Error loading data:', error);
            this.showToast('Error', error.body?.message || 'Failed to load data', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Apply local filters to entries
    applyFilters() {
        let filtered = [...this.allEntries];

        if (this.searchTerm) {
            const term = this.searchTerm.toLowerCase();
            filtered = filtered.filter(entry => 
                entry.employeeName?.toLowerCase().includes(term) ||
                entry.description?.toLowerCase().includes(term) ||
                entry.projectName?.toLowerCase().includes(term)
            );
        }

       console.log('Applied filters - Before:', this.allEntries.length, 'After:', filtered.length);
        this.filteredEntries = filtered;
        
    }
 // Update pagination
    updatePagination() {
        this.totalPages = Math.ceil(this.filteredEntries.length / this.pageSize) || 1;
        this.currentPage = Math.min(this.currentPage, this.totalPages);
        
        const start = (this.currentPage - 1) * this.pageSize;
        const end = start + this.pageSize;
        this.paginatedEntries = this.filteredEntries.slice(start, end);
        
        this.generatePageNumbers();
    }

    // Generate page number array for display
    generatePageNumbers() {
        this.pageNumbers = [];
        const maxPagesToShow = 5;
        let startPage = 1;
        let endPage = this.totalPages;

        if (this.totalPages > maxPagesToShow) {
            startPage = Math.max(1, this.currentPage - Math.floor(maxPagesToShow / 2));
            endPage = Math.min(this.totalPages, startPage + maxPagesToShow - 1);

            if (endPage - startPage + 1 < maxPagesToShow) {
                startPage = Math.max(1, endPage - maxPagesToShow + 1);
            }
        }

       for (let i = startPage; i <= endPage; i++) {
            this.pageNumbers.push({
                number: i,
                isActive: i === this.currentPage
            });
        }
    }

    formatHrs(val) {
        if (!val || val === 0) return '—';
        return val + 'h';
    }

    getInitials(name) {
        if (!name) return '?';
        return name.split(' ').map(w => w[0]).join('').substring(0, 2).toUpperCase();
    }

    getProdClass(pct) {
        if (pct >= 90) return 'prod-total-chip prod-high';
        if (pct >= 75) return 'prod-total-chip prod-medium';
        return 'prod-total-chip prod-low';
    }

    // Get CSS class for status badges
    getStatusClass(status) {
        const classes = {
            'Pending': 'status-pending',
            'Approved': 'status-approved',
            'Rejected': 'status-rejected'
        };
        return classes[status] || 'status-pending';
    }

    // Get CSS class for productivity
    getProductivityClass(pct) {
        if (pct >= 90) return 'prod-high';
        if (pct >= 75) return 'prod-medium';
        return 'prod-low';
    }

    // Summary view toggle (Today / Week / Month)
    handleSummaryViewChange(event) {
        const view = event.target.dataset.view;
        this.summaryView = view;
        
        // Sync with main viewMode
        if (view === 'today') {
            this.viewMode = 'daily';
            this.currentDate = new Date(); // Reset to today
        } else if (view === 'weekly') {
            this.viewMode = 'weekly';
            this.currentWeekStart = this.getWeekStartDate(new Date()); // Reset to current week
        } else if (view === 'monthly') {
            this.viewMode = 'monthly';
            const today = new Date();
            this.currentMonth = today.getMonth();
            this.currentYear = today.getFullYear();
        }
        
        this.loadData();
    }

    // Drill-Down handlers
    handleEmployeeClick(event) {
        const empName = event.currentTarget.dataset.name;
        if (!empName) return;

        this.selectedDrillEmployee = empName;
        // Filter entries
        this.drillEntries = this.allEntries.filter(e => e.employeeName === empName);
        this.calculateProjectSummary(this.drillEntries);
        this.drillCurrentPage = 1;
        this.updateDrillPagination();
        
        // Scroll to drill-down panel
        setTimeout(() => {
            const panel = this.template.querySelector('.drill-panel');
            if (panel) panel.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 100);
    }

    closeDrillDown() {
        this.selectedDrillEmployee = null;
        this.drillEntries = [];
        this.drillProjectSummary = [];
    }

    calculateProjectSummary(entries) {
        const projMap = {};
        
        entries.forEach(e => {
            const proj = e.projectName || 'N/A';
            const bill = e.billingStatus ? e.billingStatus.toLowerCase().trim() : 'billable';
            const status = e.status ? e.status.toLowerCase() : '';
            
            const isBill = bill === 'billable';
            const isNonB = bill.includes('non') || bill === 'non-billable';
            const displayBill = isBill ? 'Billable' : (isNonB ? 'Non-Billable' : 'Shadow');
            
            const key = proj + '|' + displayBill;
            
            if(!projMap[key]) {
                projMap[key] = {
                    id: key,
                    projectName: proj,
                    billingStatus: displayBill,
                    billClass: isBill ? 'bill-pill billable' : (isNonB ? 'bill-pill nonbg' : 'bill-pill shadow'),
                    logged: 0,
                    approved: 0,
                    rejected: 0
                };
            }
            
            const hrs = e.hours || 0;
            projMap[key].logged += hrs;
            
            if(status.includes('approved')) {
                projMap[key].approved += hrs;
            } else if (status.includes('rejected')) {
                projMap[key].rejected += hrs;
            }
        });
        
        this.drillProjectSummary = Object.values(projMap).map(p => ({
            ...p,
            loggedDisplay: this.formatHrs(p.logged),
            approvedDisplay: this.formatHrs(p.approved),
            rejectedDisplay: this.formatHrs(p.rejected)
        })).sort((a,b) => a.projectName.localeCompare(b.projectName));
    }

    // Navigation handlers
    handlePreviousMonth() {
        if (this.viewMode === 'weekly') {
            this.currentWeekStart = new Date(this.currentWeekStart);
            this.currentWeekStart.setDate(this.currentWeekStart.getDate() - 7);
        } else if (this.viewMode === 'daily') {
            this.currentDate = new Date(this.currentDate);
            this.currentDate.setDate(this.currentDate.getDate() - 1);
        } else {
            if (this.currentMonth === 0) {
                this.currentMonth = 11;
                this.currentYear--;
            } else {
                this.currentMonth--;
            }
        }
        this.loadData();
    }

    handleNextMonth() {
        if (this.viewMode === 'weekly') {
            this.currentWeekStart = new Date(this.currentWeekStart);
            this.currentWeekStart.setDate(this.currentWeekStart.getDate() + 7);
        } else if (this.viewMode === 'daily') {
            this.currentDate = new Date(this.currentDate);
            this.currentDate.setDate(this.currentDate.getDate() + 1);
        } else {
            if (this.currentMonth === 11) {
                this.currentMonth = 0;
                this.currentYear++;
            } else {
                this.currentMonth++;
            }
        }
        this.loadData();
    }

    // Toggle between view modes
    handleMonthViewToggle() {
        if (this.viewMode === 'monthly') {
            this.viewMode = 'weekly';
            this.summaryView = 'weekly';
            this.currentWeekStart = this.getWeekStartDate(new Date());
        } else if (this.viewMode === 'weekly') {
            this.viewMode = 'daily';
            this.summaryView = 'today';
            this.currentDate = new Date();
        } else {
            this.viewMode = 'monthly';
            this.summaryView = 'monthly';
            const today = new Date();
            this.currentMonth = today.getMonth();
            this.currentYear = today.getFullYear();
        }
        this.loadData();
    }

   // Filter handlers - these now trigger data load immediately
    handleEmployeeChange(event) {
        this.selectedEmployee = event.detail.value || '';
        console.log('Employee selected:', this.selectedEmployee);
        this.loadData();
    }

    handleDepartmentChange(event) {
        this.selectedDepartment = event.detail.value || '';
        console.log('Department selected:', this.selectedDepartment);
        this.loadData();
    }

    handleProjectChange(event) {
        this.selectedProject = event.detail.value || '';
                console.log('Project selected:', this.selectedProject);
                this.loadData();
    }

    handleStatusChange(event) {
        this.selectedStatus = event.detail.value || '';
        console.log('Status selected:', this.selectedStatus);
        this.loadData();
    }

    /*handleApplyFilters() {
        this.loadData();
    }*/
handleApplyFilters() {
       // Convert 'All' values to empty string for proper filtering
       this.selectedEmployee = this.selectedEmployee === 'All Employees' ? '' : this.selectedEmployee;
       this.selectedDepartment = this.selectedDepartment === 'All Departments' ? '' : this.selectedDepartment;
       this.selectedProject = this.selectedProject === 'All Projects' ? '' : this.selectedProject;
       this.selectedStatus = this.selectedStatus === 'All Status' ? '' : this.selectedStatus;
       this.loadData();
   }
    handleClearFilters() {
        this.selectedEmployee = '';
        this.selectedDepartment = '';
        this.selectedProject = '';
        this.selectedStatus = '';
        this.searchTerm = '';
        this.loadData();
    }
// Individual pill clear handlers
    handleClearEmployee() {
        this.selectedEmployee = '';
        this.loadData();
    }

    handleClearDepartment() {
        this.selectedDepartment = '';
        this.loadData();
    }

    handleClearProject() {
        this.selectedProject = '';
        this.loadData();
    }

    handleClearStatus() {
        this.selectedStatus = '';
        this.loadData();
    }
    
// Summary Pagination Handlers
    get sumDisablePrev() { return this.sumCurrentPage <= 1; }
    get sumDisableNext() { return this.sumCurrentPage >= this.sumTotalPages; }

    updateSumPagination() {
        this.sumTotalPages = Math.ceil(this.tsSummaryRows.length / this.pageSize) || 1;
        const start = (this.sumCurrentPage - 1) * this.pageSize;
        this.paginatedSummaryRows = this.tsSummaryRows.slice(start, start + this.pageSize);
        
        this.sumPageNumbers = [];
        for (let i = 1; i <= this.sumTotalPages; i++) {
            this.sumPageNumbers.push({ number: i, variant: i === this.sumCurrentPage ? 'brand' : 'neutral' });
        }
    }

    handleSumFirst() { this.sumCurrentPage = 1; this.updateSumPagination(); }
    handleSumPrev() { if(!this.sumDisablePrev) { this.sumCurrentPage--; this.updateSumPagination(); } }
    handleSumNext() { if(!this.sumDisableNext) { this.sumCurrentPage++; this.updateSumPagination(); } }
    handleSumLast() { this.sumCurrentPage = this.sumTotalPages; this.updateSumPagination(); }
    handleSumPage(event) {
        this.sumCurrentPage = parseInt(event.currentTarget.dataset.page, 10);
        this.updateSumPagination();
    }

// Drill-Down Pagination Handlers
    get drillDisablePrev() { return this.drillCurrentPage <= 1; }
    get drillDisableNext() { return this.drillCurrentPage >= this.drillTotalPages; }

    updateDrillPagination() {
        this.drillTotalPages = Math.ceil(this.drillEntries.length / this.pageSize) || 1;
        const start = (this.drillCurrentPage - 1) * this.pageSize;
        this.paginatedDrillEntries = this.drillEntries.slice(start, start + this.pageSize);
        
        this.drillPageNumbers = [];
        for (let i = 1; i <= this.drillTotalPages; i++) {
            this.drillPageNumbers.push({ number: i, variant: i === this.drillCurrentPage ? 'brand' : 'neutral' });
        }
    }

    handleDrillFirst() { this.drillCurrentPage = 1; this.updateDrillPagination(); }
    handleDrillPrev() { if(!this.drillDisablePrev) { this.drillCurrentPage--; this.updateDrillPagination(); } }
    handleDrillNext() { if(!this.drillDisableNext) { this.drillCurrentPage++; this.updateDrillPagination(); } }
    handleDrillLast() { this.drillCurrentPage = this.drillTotalPages; this.updateDrillPagination(); }
    handleDrillPage(event) {
        this.drillCurrentPage = parseInt(event.currentTarget.dataset.page, 10);
        this.updateDrillPagination();
    }

    handlePageSizeChange(event) {
        this.pageSize = parseInt(event.detail.value, 10);
        this.sumCurrentPage = 1; this.updateSumPagination();
        this.drillCurrentPage = 1; this.updateDrillPagination();
    }


    // Export CSV
    handleExportCSV() {
        try {
            if (!this.filteredEntries || this.filteredEntries.length === 0) {
                this.showToast('Warning', 'No data to export', 'warning');
                return;
            }

            let csv = 'Employee,Department,Project,Date,Description,Hours,Status\n';
            
            this.filteredEntries.forEach(entry => {
                const employee = entry.employeeName || '';
                const department = entry.department || '';
                const project = entry.projectName || '';
                const date = entry.entryDate || '';
                const description = (entry.description || '').replace(/"/g, '""');
                const hours = entry.hours || 0;               
                const status = entry.status || '';
                
                csv += `"${employee}","${department}","${project}","${date}","${description}","${hours}","${status}"\n`;
            });

            
 // Use data URI instead of blob for Lightning Web Security compatibility
            const encodedUri = encodeURI('data:text/csv;charset=utf-8,' + csv);
            const link = document.createElement('a');
            link.setAttribute('href', encodedUri);
            link.setAttribute('download', `timesheet_export_${this.startDate}_to_${this.endDate}.csv`);
            link.style.visibility = 'hidden';
            document.body.appendChild(link);
            link.click();
            document.body.removeChild(link);
            this.showToast('Success', 'CSV exported successfully', 'success');
        } catch (error) {
            console.error('Export error:', error);
            this.showToast('Error', 'Failed to export CSV: ' + error.message, 'error');
        }
    }

    // Toast notification
    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title: title,
                message: message,
                variant: variant
            })
        );
    }
    /* ---------------- EMPLOYEE AUTOCOMPLETE ---------------- */
handleEmployeeSearchChange(event) {
    const search = event.target.value;
    this.employeeSearch = search;
   clearTimeout(this.debounceTimeout);
    this.debounceTimeout = setTimeout(() => {
        if (search && search.length > 1) {
            this.fetchFilterResults('employees', search, 'employee');
        } else {
            this.filteredEmployeeResults = [];
            this.showEmployeeDropdown = false;
        }
    }, 300);
}

handleEmployeeSelect(event) {
    const value = event.currentTarget.dataset.value;
    this.selectedEmployee = value;
    this.employeeSearch = value;
    this.showEmployeeDropdown = false;
    this.loadData();
}

/* ---------------- DEPARTMENT AUTOCOMPLETE ---------------- */
handleDepartmentSearchChange(event) {
    const search = event.target.value;
    this.departmentSearch = search;
    clearTimeout(this.debounceTimeout);
    this.debounceTimeout = setTimeout(() => {
        if (search && search.length > 1) {
            this.fetchFilterResults('departments', search, 'department');
        } else {
            this.filteredDepartmentResults = [];
            this.showDepartmentDropdown = false;
        }
    }, 300);
}

handleDepartmentSelect(event) {
    const value = event.currentTarget.dataset.value;
    this.selectedDepartment = value;
    this.departmentSearch = value;
    this.showDepartmentDropdown = false;
    this.loadData();
}

/* ---------------- PROJECT AUTOCOMPLETE ---------------- */
handleProjectSearchChange(event) {
    const search = event.target.value;
    this.projectSearch = search;
    clearTimeout(this.debounceTimeout);
    this.debounceTimeout = setTimeout(() => {
        if (search && search.length > 1) {
            this.fetchFilterResults('projects', search, 'project');
        } else {
            this.filteredProjectResults = [];
            this.showProjectDropdown = false;
        }
    }, 300);
}

handleProjectSelect(event) {
    const value = event.currentTarget.dataset.value;
    this.selectedProject = value;
    this.projectSearch = value;
    this.showProjectDropdown = false;
    this.loadData();
}

/* ---------------- SHARED FETCH LOGIC ---------------- */
async fetchFilterResults(type, term, context) {
    try {
        const results = await searchFilterOptions({ filterType: type, searchTerm: term });
        const mapped = results.map(r => ({ label: r, value: r }));
        if (context === 'employee') {
            this.filteredEmployeeResults = mapped;
            this.showEmployeeDropdown = mapped.length > 0;
        } else if (context === 'department') {
            this.filteredDepartmentResults = mapped;
            this.showDepartmentDropdown = mapped.length > 0;
        } else if (context === 'project') {
            this.filteredProjectResults = mapped;
            this.showProjectDropdown = mapped.length > 0;
        }
    } catch (error) {
        console.error('Filter search error', error);
    }
}
}