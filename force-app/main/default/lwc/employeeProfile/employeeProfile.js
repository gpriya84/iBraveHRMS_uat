import { LightningElement, track, wire,api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';
import getEmployeeProfile from '@salesforce/apex/EmployeeProfileController.getEmployeeProfile';
import getEducationDetails from '@salesforce/apex/EmployeeProfileController.getEducationDetails';
import uploadCertificate from '@salesforce/apex/EmployeeProfileController.uploadCertificate';
import uploadProfilePhoto from '@salesforce/apex/EmployeeProfileController.uploadProfilePhoto';
import deleteFile from '@salesforce/apex/EmployeeProfileController.deleteFile';
import deleteEducationRecord from '@salesforce/apex/EmployeeProfileController.deleteEducationRecord';
import getContactPhotoFiles from '@salesforce/apex/EmployeeProfileController.getContactPhotoFiles';

export default class EmployeeProfile extends LightningElement {
    @api currentPhotoUrl;
    @track employeeData;
    @track educationList = [];
    @track isLoading = true;
    @track showPhotoUpload = false;
    @track showCertificateUpload = false;
    @track isUploadingCertificate = false;
   

    @track certificateData = {
        name: '',
        type: '',
        institution: '',
        issueDate: '',
        certificateNumber: '',
        fileName: '',
        base64: ''
    };

    certificateTypeOptions = [
        { label: 'Degree Certificate', value: 'Degree Certificate' },
        { label: 'Experience Letter', value: 'Experience Letter' },
        { label: 'Identity Proof', value: 'Identity Proof' },
        { label: 'Professional Certification', value: 'Professional Certification' },
        { label: 'Training Certificate', value: 'Training Certificate' },
        { label: 'Other', value: 'Other' }
    ];

    connectedCallback() {
        this.loadEmployeeData();
        this.loadEducationData();
         // Debug: Check what photos are linked to contact
        this.debugContactPhotos();
    }
 debugContactPhotos() {
        getContactPhotoFiles()
            .then(photoInfo => {
                console.log('=== CONTACT PHOTO DEBUG INFO ===');
                photoInfo.forEach(info => console.log(info));
                console.log('================================');
            })
            .catch(error => {
                console.error('Error fetching photo debug info:', error);
            });
    }
    loadEmployeeData() {
        console.log('=== Loading Employee Data ===');
        this.isLoading = true;
        getEmployeeProfile()
            .then(data => {
                console.log('Employee data received:', data);
                console.log('Photo URL:', data.photoUrl);
                console.log('Has Photo:', data.hasPhoto);
                this.employeeData = data;
                this.isLoading = false;
            })
            .catch(error => {
                console.error('Error loading employee data:', error);
                this.showToast('Error', this.getErrorMessage(error), 'error');
                this.isLoading = false;
            });
    }

    loadEducationData() {
        getEducationDetails()
            .then(data => {
                this.educationList = data;
            })
            .catch(error => {
                this.showToast('Error', this.getErrorMessage(error), 'error');
            });
    }

    get hasEducation() {
        return this.educationList && this.educationList.length > 0;
    }

    get displayPhotoUrl() {
        if (this.employeeData?.photoUrl) {
            // Photo uploaded by HR from Contact record
            // Add timestamp to prevent caching issues
            const timestamp = new Date().getTime();
            const baseUrl = this.employeeData.photoUrl.split('&t=')[0];
            return `${baseUrl}&t=${timestamp}`;
        }
        // Default avatar if HR hasn't uploaded a photo yet
        return '/assets/images/profile_avatar_200.png';
    }
 get hasHRUploadedPhoto() {
        return this.employeeData?.hasPhoto === true;
    }

    get formattedAddress() {
        return this.employeeData?.address || 'Not provided';
    }

    get formattedEmergencyContact() {
        return this.employeeData?.emergencyContact || 'Not provided';
    }

    // FIXED: Inverted the validation logic
    get isCertificateFormValid() {
        return !(this.certificateData.name && 
                 this.certificateData.type && 
                 this.certificateData.base64);
    }
 get uploadCertificateButtonLabel() {
        return this.isUploadingCertificate ? 'Uploading...' : 'Upload Certificate';
    }

    get uploadCertificateIcon() {
        return this.isUploadingCertificate ? 'utility:spinner' : null;
    }

    get isCertificateUploadDisabled() {
        return this.isUploadingCertificate || 
               !this.certificateData.name || 
               !this.certificateData.type || 
               !this.certificateData.base64;
    }
    /*handlePhotoUploadClick() {
        this.showPhotoUpload = true;
    }

    handlePhotoUploadCancel() {
        this.showPhotoUpload = false;
        this.uploadedPhotoName = '';
        // Reset file input
        const fileInput = this.template.querySelector('#photoFileInput');
        if (fileInput) {
            fileInput.value = '';
        }
    }

    handlePhotoFileChange(event) {
        const file = event.target.files[0];
        if (file) {
            this.uploadedPhotoName = file.name;
            
            const allowedTypes = ['image/jpeg', 'image/jpg', 'image/png'];
            if (!allowedTypes.includes(file.type)) {
                this.showToast('Error', 'Please upload JPG, JPEG, or PNG image only', 'error');
                this.uploadedPhotoName = '';
                event.target.value = '';
                return;
            }

            if (file.size > 5242880) {
                this.showToast('Error', 'File size should not exceed 5MB', 'error');
                this.uploadedPhotoName = '';
                event.target.value = '';
                return;
            }

            const reader = new FileReader();
            reader.onload = () => {
                const base64 = reader.result.split(',')[1];
                this.uploadPhoto(base64, file.name);
            };
            reader.readAsDataURL(file);
        }
    }

    uploadPhoto(base64Data, fileName) {
        uploadProfilePhoto({ base64Data, fileName })
            .then(() => {
                this.showToast('Success', 'Profile photo uploaded successfully', 'success');
                this.showPhotoUpload = false;
                this.uploadedPhotoName = '';
                // Reload employee data to get new photo
                this.loadEmployeeData();
            })
            .catch(error => {
                this.showToast('Error', this.getErrorMessage(error), 'error');
                this.uploadedPhotoName = '';
            });
    }*/

    handleAddCertificateClick() {
        this.resetCertificateForm();
        this.showCertificateUpload = true;
    }

    handleCertificateUploadCancel() {
        this.showCertificateUpload = false;
        this.resetCertificateForm();
    }

    handleCertificateFieldChange(event) {
        const field = event.target.dataset.field;
        this.certificateData[field] = event.target.value;
        // Force reactivity update
        this.certificateData = { ...this.certificateData };
    }

    handleCertificateFileChange(event) {
        const file = event.target.files[0];
        if (file) {
            const allowedTypes = [
                'application/pdf',
                'image/jpeg', 'image/jpg', 'image/png',
                'application/msword',
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
            ];
            
            if (!allowedTypes.includes(file.type)) {
                this.showToast('Error', 'Please upload PDF, Image, or Word document only', 'error');
                event.target.value = '';
                return;
            }

            if (file.size > 10485760) {
                this.showToast('Error', 'File size should not exceed 10MB', 'error');
                event.target.value = '';
                return;
            }

            this.certificateData.fileName = file.name;

            const reader = new FileReader();
            reader.onload = () => {
                const base64 = reader.result.split(',')[1];
                this.certificateData.base64 = base64;
                // Force reactivity update
                this.certificateData = { ...this.certificateData };
            };
            reader.readAsDataURL(file);
        }
    }

    handleCertificateUpload() {
        // FIXED: Added proper validation check
        if (!this.certificateData.name || !this.certificateData.type || !this.certificateData.base64) {
            this.showToast('Error', 'Please fill all required fields and upload a file', 'error');
            return;
        }

        uploadCertificate({
            certificateName: this.certificateData.name,
            certificateType: this.certificateData.type,
            institution: this.certificateData.institution,
            issueDate: this.certificateData.issueDate,
            certificateNumber: this.certificateData.certificateNumber,
            base64Data: this.certificateData.base64,
            fileName: this.certificateData.fileName
        })
        .then(() => {
             console.log('Certificate uploaded successfully. ID:', result);
            this.showToast('Success', 'Certificate uploaded successfully', 'success');
            this.showCertificateUpload = false;
            this.resetCertificateForm();
            this.isUploadingCertificate = false;
            // Reload education data
            this.loadEducationData();
        })
        .catch(error => {
              console.error('Certificate upload error:', error);
            this.showToast('Error', this.getErrorMessage(error), 'error');
            this.isUploadingCertificate = false;
        });
    }

    resetCertificateForm() {
        this.certificateData = {
            name: '',
            type: '',
            institution: '',
            issueDate: '',
            certificateNumber: '',
            fileName: '',
            base64: ''
        };
        // Reset file input
        const fileInput = this.template.querySelector('.file-input');
        if (fileInput) {
            fileInput.value = '';
        }
    }

    handleFileDownload(event) {
        const downloadUrl = event.currentTarget.dataset.url;
        window.open(downloadUrl, '_blank');
    }

    handleFileDelete(event) {
        const contentDocumentId = event.currentTarget.dataset.fileid;
        
        if (confirm('Are you sure you want to delete this file?')) {
            deleteFile({ contentDocumentId })
                .then(() => {
                    this.showToast('Success', 'File deleted successfully', 'success');
                    this.loadEducationData();
                })
                .catch(error => {
                    this.showToast('Error', this.getErrorMessage(error), 'error');
                });
        }
    }

    handleEducationDelete(event) {
        const educationId = event.currentTarget.dataset.id;
        
        if (confirm('Are you sure you want to delete this certificate? All associated files will also be deleted.')) {
            deleteEducationRecord({ educationId })
                .then(() => {
                    this.showToast('Success', 'Certificate deleted successfully', 'success');
                    this.loadEducationData();
                })
                .catch(error => {
                    this.showToast('Error', this.getErrorMessage(error), 'error');
                });
        }
    }

    getErrorMessage(error) {
        if (error.body && error.body.message) {
            return error.body.message;
        } else if (error.message) {
            return error.message;
        }
        return 'An unknown error occurred';
    }

    showToast(title, message, variant) {
        const event = new ShowToastEvent({
            title,
            message,
            variant
        });
        this.dispatchEvent(event);
    }
}