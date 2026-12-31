public without sharing class AppraisalLetterController {
    public Contact contact { get; private set; }
    public Salary_Details__c salaryDetails { get; private set; }
    public Boolean hasError { get; private set; }
    public String errorMessage { get; private set; }
    public String ctcInWords { get; set; }
    public String financialYear { get; set; }

    public String formattedEffectiveDate { get; set; }
    public String formattedGrossMonthly { get; set; }
    public String formattedGrossAnnual { get; set; }
    public String formattedBasicMonthly { get; set; }
    public String formattedBasicAnnual { get; set; }
    public String formattedHraMonthly { get; set; }
    public String formattedHraAnnual { get; set; }
    public String formattedFoodMonthly { get; set; }
    public String formattedFoodAnnual { get; set; }
    public String formattedProjectMonthly { get; set; }
    public String formattedProjectAnnual { get; set; }
    public String formattedPfEmpMonthly { get; set; }
    public String formattedPfEmpAnnual { get; set; }
    public String formattedEsiEmpMonthly { get; set; }
    public String formattedEsiEmpAnnual { get; set; }
    public String formattedPtMonthly { get; set; }
    public String formattedPtAnnual { get; set; }
    public String formattedTotalDedMonthly { get; set; }
    public String formattedTotalDedAnnual { get; set; }
    public String formattedNetMonthly { get; set; }
    public String formattedNetAnnual { get; set; }
    public String formattedPfErMonthly { get; set; }
    public String formattedPfErAnnual { get; set; }
    public String formattedEsiErMonthly { get; set; }
    public String formattedEsiErAnnual { get; set; }
    public String formattedHealthMonthly { get; set; }
    public String formattedHealthAnnual { get; set; }
    public String formattedGratuityMonthly { get; set; }
    public String formattedGratuityAnnual { get; set; }
    public String formattedTotalErMonthly { get; set; }
    public String formattedTotalErAnnual { get; set; }
    public String formattedVariableMonthly { get; set; }
    public String formattedVariableAnnual { get; set; }
    public String formattedCtcMonthly { get; set; }
    public String formattedCtcAnnual { get; set; }
    public Boolean isPromotion { get; set; }
    public String promotedDesignation { get; set; }
    public String promotionStatement { get; set; }
    public String letterHeadline { get; set; }

    public AppraisalLetterController() {
        init();
    }

    public AppraisalLetterController(ApexPages.StandardController stdController) {
        init();
    }

    private void init() {
        hasError = false;
        Id recordId = ApexPages.currentPage().getParameters().get('id');
        if (recordId == null) {
            recordId = ApexPages.currentPage().getParameters().get('salaryId');
        }

        if (recordId == null) {
            hasError = true;
            errorMessage = 'Invalid or missing Salary Details ID.';
            return;
        }

        if (!PayrollSecurityUtil.canAccessSalaryRevision(recordId)) {
            hasError = true;
            errorMessage = 'Access Denied: You are not authorized to view this appraisal letter.';
            return;
        }

        // Query Salary Details with parent Contact
        List<Salary_Details__c> salaries = [
            SELECT Id, Name, Contact__c, Contact__r.Name, Contact__r.FirstName, Contact__r.LastName,
                   Contact__r.Email, Contact__r.Employee_Id__c, Contact__r.User_Designation__c,
                   Contact__r.User_Department__c, Contact__r.Work_Location__c, Contact__r.Date_of_Joining__c,
                   Gross_Salary__c, Basic_Pay_PF_Retirement_Benefits__c, House_Rent_Allowance_HRA__c,
                   Bucket_Allowances__c, Other_Allowances_Total__c, Other_Basic_Pay_Manual__c,
                   EPF_Employee_Contribution_12__c, ESI_Employee_contribution_0_75__c,
                   PT_Annual__c, PT_Professional_Tax__c, Total_Deduction__c, Net_Salary_In_Hand__c,
                   PF_Contribution_Employer__c, ESI_Employer_contribution_3_25__c,
                   Health_Policy_Insurance__c, Gratuity__c, Total_company_Contribution__c,
                   Variable_Pay__c, Total_CTC__c, Effective_From_Date__c, Effective_To_Date__c,
                   Revision_Number__c, Salary_Version__c, Reason_for_Revision__c,
                   Appraisal_Type__c, New_Designation__c, Current_Designation__c
            FROM Salary_Details__c
            WHERE Id = :recordId
            LIMIT 1
        ];

        if (salaries.isEmpty()) {
            hasError = true;
            errorMessage = 'Salary Details record not found.';
            return;
        }

        salaryDetails = salaries[0];
        contact = salaryDetails.Contact__r;

        Date effDate = salaryDetails.Effective_From_Date__c != null ? salaryDetails.Effective_From_Date__c : Date.today();
        Integer m = effDate.month();
        Integer y = effDate.year();
        Integer fyStart = (m < 4) ? (y - 1) : y;
        financialYear = fyStart + '-' + (fyStart + 1);

        formattedEffectiveDate = Datetime.newInstance(effDate.year(), effDate.month(), effDate.day()).format('MMMM d, yyyy');

        Decimal grossA = salaryDetails.Gross_Salary__c != null ? salaryDetails.Gross_Salary__c : 0;
        Decimal grossM = (grossA / 12).setScale(2);
        formattedGrossAnnual = formatCurrency(grossA);
        formattedGrossMonthly = formatCurrency(grossM);

        Decimal basicA = salaryDetails.Basic_Pay_PF_Retirement_Benefits__c != null ? salaryDetails.Basic_Pay_PF_Retirement_Benefits__c : (grossA * 0.6);
        Decimal basicM = (basicA / 12).setScale(2);
        formattedBasicAnnual = formatCurrency(basicA);
        formattedBasicMonthly = formatCurrency(basicM);

        Decimal hraA = salaryDetails.House_Rent_Allowance_HRA__c != null ? salaryDetails.House_Rent_Allowance_HRA__c : (basicA * 0.5);
        Decimal hraM = (hraA / 12).setScale(2);
        formattedHraAnnual = formatCurrency(hraA);
        formattedHraMonthly = formatCurrency(hraM);

        Decimal otherA = salaryDetails.Other_Basic_Pay_Manual__c != null ? salaryDetails.Other_Basic_Pay_Manual__c : (salaryDetails.Other_Allowances_Total__c != null ? salaryDetails.Other_Allowances_Total__c : 0);
        Decimal otherM = (otherA / 12).setScale(2);
        formattedFoodAnnual = formatCurrency(otherA);
        formattedFoodMonthly = formatCurrency(otherM);

        Decimal bucketA = salaryDetails.Bucket_Allowances__c != null ? salaryDetails.Bucket_Allowances__c : Math.max(0, grossA - basicA - hraA - otherA);
        Decimal bucketM = (bucketA / 12).setScale(2);
        formattedProjectAnnual = formatCurrency(bucketA);
        formattedProjectMonthly = formatCurrency(bucketM);

        Integer effMonth = effDate.month();
        Integer effYear = effDate.year();
        PayrollCalculationService.StatutoryEffectiveProfile statProfile = PayrollCalculationService.getStatutoryProfileForPeriod(effMonth, effYear, financialYear);

        Decimal pfCeiling = (statProfile != null && statProfile.effectivePfWageCeiling != null) ? statProfile.effectivePfWageCeiling : 25000;
        Decimal pfEmpRate = (statProfile != null && statProfile.pfEmployeeRate != null) ? (statProfile.pfEmployeeRate / 100) : 0.12;
        Decimal pfErRate = ((statProfile != null && statProfile.pfEmployerEpfRate != null ? statProfile.pfEmployerEpfRate : 3.67) +
                            (statProfile != null && statProfile.pfEmployerEpsRate != null ? statProfile.pfEmployerEpsRate : 8.33) +
                            (statProfile != null && statProfile.pfAdminRate != null ? statProfile.pfAdminRate : 0.5) +
                            (statProfile != null && statProfile.pfDliRate != null ? statProfile.pfDliRate : 0.5)) / 100;

        Decimal esicCeiling = (statProfile != null && statProfile.esicWageCeiling != null) ? statProfile.esicWageCeiling : 21000;
        Decimal esiEmpRate = (statProfile != null && statProfile.esicEmployeeRate != null) ? (statProfile.esicEmployeeRate / 100) : 0.0075;
        Decimal esiErRate = (statProfile != null && statProfile.esicEmployerRate != null) ? (statProfile.esicEmployerRate / 100) : 0.0325;

        Decimal pfBaseM = Math.min(basicM, pfCeiling);
        Decimal pfEmpM = (pfBaseM * pfEmpRate).setScale(2);
        Decimal pfEmpA = (pfEmpM * 12).setScale(2);
        formattedPfEmpMonthly = formatCurrency(pfEmpM);
        formattedPfEmpAnnual = formatCurrency(pfEmpA);

        Decimal esiEmpM = (grossM <= esicCeiling) ? (grossM * esiEmpRate).setScale(2) : 0;
        Decimal esiEmpA = (esiEmpM * 12).setScale(2);
        formattedEsiEmpMonthly = formatCurrency(esiEmpM);
        formattedEsiEmpAnnual = formatCurrency(esiEmpA);

        Decimal ptA = salaryDetails.PT_Annual__c != null ? salaryDetails.PT_Annual__c : 2500;
        Decimal ptM = (ptA / 12).setScale(2);
        formattedPtMonthly = formatCurrency(ptM);
        formattedPtAnnual = formatCurrency(ptA);

        Decimal totDedM = (pfEmpM + esiEmpM + ptM).setScale(2);
        Decimal totDedA = (totDedM * 12).setScale(2);
        formattedTotalDedMonthly = formatCurrency(totDedM);
        formattedTotalDedAnnual = formatCurrency(totDedA);

        Decimal netM = (grossM - totDedM).setScale(2);
        Decimal netA = (grossA - totDedA).setScale(2);
        formattedNetMonthly = formatCurrency(netM);
        formattedNetAnnual = formatCurrency(netA);

        Decimal pfErM = (pfBaseM * pfErRate).setScale(2);
        Decimal pfErA = (pfErM * 12).setScale(2);
        formattedPfErMonthly = formatCurrency(pfErM);
        formattedPfErAnnual = formatCurrency(pfErA);

        Decimal esiErM = (grossM <= esicCeiling) ? (grossM * esiErRate).setScale(2) : 0;
        Decimal esiErA = (esiErM * 12).setScale(2);
        formattedEsiErMonthly = formatCurrency(esiErM);
        formattedEsiErAnnual = formatCurrency(esiErA);

        Decimal healthA = salaryDetails.Health_Policy_Insurance__c != null ? salaryDetails.Health_Policy_Insurance__c : 12000;
        Decimal healthM = (healthA / 12).setScale(2);
        formattedHealthMonthly = formatCurrency(healthM);
        formattedHealthAnnual = formatCurrency(healthA);

        Decimal gratuityA = salaryDetails.Gratuity__c != null && salaryDetails.Gratuity__c > 0 ? salaryDetails.Gratuity__c : (basicA * 0.0481).setScale(2);
        Decimal gratuityM = (gratuityA / 12).setScale(2);
        formattedGratuityMonthly = formatCurrency(gratuityM);
        formattedGratuityAnnual = formatCurrency(gratuityA);

        Decimal totErM = (pfErM + esiErM + healthM + gratuityM).setScale(2);
        Decimal totErA = (totErM * 12).setScale(2);
        formattedTotalErMonthly = formatCurrency(totErM);
        formattedTotalErAnnual = formatCurrency(totErA);

        Decimal varA = salaryDetails.Variable_Pay__c != null ? salaryDetails.Variable_Pay__c : 0;
        Decimal varM = (varA / 12).setScale(2);
        formattedVariableMonthly = formatCurrency(varM);
        formattedVariableAnnual = formatCurrency(varA);

        Decimal ctcA = (grossA + totErA + varA).setScale(2);
        Decimal ctcM = (ctcA / 12).setScale(2);
        formattedCtcMonthly = formatCurrency(ctcM);
        formattedCtcAnnual = formatCurrency(ctcA);

        isPromotion = (salaryDetails.Appraisal_Type__c == 'Promotion with Appraisal' ||
                      (salaryDetails.Reason_for_Revision__c != null && salaryDetails.Reason_for_Revision__c.toLowerCase().contains('promotion')));

        if (String.isNotBlank(salaryDetails.New_Designation__c)) {
            promotedDesignation = salaryDetails.New_Designation__c;
        } else if (contact != null && String.isNotBlank(contact.User_Designation__c)) {
            promotedDesignation = contact.User_Designation__c;
        } else {
            promotedDesignation = 'Valued Team Member';
        }

        if (isPromotion) {
            letterHeadline = 'Letter of Promotion & Compensation Revision';
            promotionStatement = 'You got Promoted to <strong>' + promotedDesignation + '</strong>. Your compensation has been revised based on the above process and the revised CTC is <strong>₹' + formattedCtcAnnual + '/-</strong> effective from <strong>' + formattedEffectiveDate + '</strong>.';
        } else {
            letterHeadline = 'Letter of Annual Compensation Appraisal';
            promotionStatement = 'Your compensation has been revised based on the annual performance review as <strong>' + (contact != null && String.isNotBlank(contact.User_Designation__c) ? contact.User_Designation__c : 'Employee') + '</strong> and the revised CTC is <strong>₹' + formattedCtcAnnual + '/-</strong> effective from <strong>' + formattedEffectiveDate + '</strong>.';
        }

        if (ctcA > 0) {
            try {
                ctcInWords = AmountToWordsUtil.convertAmount(ctcA.longValue());
            } catch (Exception ex) {
                ctcInWords = '';
            }
        }
    }

    private static String formatCurrency(Decimal d) {
        if (d == null) return '0.00';
        return d.setScale(2).format();
    }
}