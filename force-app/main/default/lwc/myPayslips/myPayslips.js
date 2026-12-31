import { LightningElement, wire, track } from 'lwc';
import getMyPayslips from '@salesforce/apex/PayrollProcessingService.getMyPayslips';
import getPayslipPDFBase64 from '@salesforce/apex/PayrollProcessingService.getPayslipPDFBase64';

export default class MyPayslips extends LightningElement {
    @track payslips = [];
    isLoading = false;

    @wire(getMyPayslips)
    wiredPayslips({ error, data }) {
        if (data) {
            this.payslips = data;
        } else if (error) {
            console.error('Error fetching payslips', error);
        }
    }

    handleDownload(event) {
        const payslipId = event.target.dataset.id;
        this.isLoading = true;
        getPayslipPDFBase64({ payslipId: payslipId })
            .then(base64Data => {
                const byteCharacters = atob(base64Data);
                const byteNumbers = new Array(byteCharacters.length);
                for (let i = 0; i < byteCharacters.length; i++) {
                    byteNumbers[i] = byteCharacters.charCodeAt(i);
                }
                const byteArray = new Uint8Array(byteNumbers);
                const blob = new Blob([byteArray], {type: 'application/pdf'});
                const blobUrl = URL.createObjectURL(blob);
                window.open(blobUrl, '_blank');
                this.isLoading = false;
            })
            .catch(error => {
                console.error('Error generating PDF: ', error);
                this.isLoading = false;
            });
    }
}
