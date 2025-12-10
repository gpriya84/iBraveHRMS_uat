import { LightningElement, track, wire } from 'lwc';
import fetchDashboardData from '@salesforce/apex/EmployeeDashboardController.fetchDashboardData';
import USER_ID from '@salesforce/user/Id';

export default class EmployeeDashboard extends LightningElement {
    @track dashboard = {};
    @track loading = true;
    @track chatHistory = [];
    @track chatInput = '';

    connectedCallback() {
        this.loadDashboard();
    }

    loadDashboard() {
        fetchDashboardData({ userId: USER_ID })
            .then(result => {
                this.dashboard = result;
                this.loading = false;
                this.chatHistory = [
                    { id: 1, sender: 'AI', text: result.aiChatWelcome }
                ];
            })
            .catch(error => {
                this.loading = false;
                // Handle error logging/reporting
            });
    }

    handleChatInput(event) {
        this.chatInput = event.target.value;
    }

    handleSendChat() {
        if (this.chatInput) {
            this.chatHistory = [...this.chatHistory, { id: Date.now(), sender: 'User', text: this.chatInput }];
            // Integrate AI service here, e.g., Salesforce Einstein or external API
            this.chatHistory = [...this.chatHistory, { id: Date.now() + 1, sender: 'AI', text: 'Your query has been received.' }];
            this.chatInput = '';
        }
    }
}
