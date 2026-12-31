import { LightningElement, track } from 'lwc';

export default class AttendanceManagementTabs extends LightningElement {
    @track activeTab = 'attendanceSheets';

    handleTabChange(event) {
        this.activeTab = event.target.value;
    }
}