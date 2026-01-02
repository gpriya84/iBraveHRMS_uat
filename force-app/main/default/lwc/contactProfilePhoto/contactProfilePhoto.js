import { LightningElement,api,wire } from 'lwc';
import getUserRecord from '@salesforce/apex/ProfilePhotoUploadController.getUserRecordId';

export default class ContactProfilePhoto extends LightningElement {
    @api recordId

    @wire(getUserRecord, { contactId: '$recordId' })
    getUserRecord(result) {
        if (result.data) {
            console.log('User Record:', JSON.stringify(result.data));
        }
        if (result.error) {
            console.error('Error fetching user record:', result.error);
        }
    }
      
    }