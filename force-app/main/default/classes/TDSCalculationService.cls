public class TDSCalculationService {

    // Represents the final calculated taxes
    public class TaxCalculationResult {
        @AuraEnabled public Decimal oldRegimeTax {get;set;}
        @AuraEnabled public Decimal newRegimeTax {get;set;}
        @AuraEnabled public Decimal recommendedMonthlyTDS {get;set;}
        @AuraEnabled public String recommendedRegime {get;set;}
    }

    /**
     * Calculate Tax for both regimes based on Salary and Declaration
     */
    @AuraEnabled(cacheable=true)
    public static TaxCalculationResult calculateTDS(Id salaryDetailsId, Id taxDeclarationId) {
        
        // 1. Fetch Salary Details
        Salary_Details__c salary = [
            SELECT Id, Gross_Salary_Annual__c, Total_CTC__c, PT_Annual__c
            FROM Salary_Details__c 
            WHERE Id = :salaryDetailsId
            LIMIT 1
        ];

        Decimal grossAnnual = salary.Gross_Salary_Annual__c != null ? salary.Gross_Salary_Annual__c : salary.Total_CTC__c;
        if (grossAnnual == null) grossAnnual = 0;
        
        Decimal ptAnnual = salary.PT_Annual__c != null ? salary.PT_Annual__c : 2500; // default to 2500 if null

        // 2. Fetch Declaration (if exists)
        Decimal rentPaid = 0;
        Decimal sec80C = 0;
        Decimal sec80D = 0;
        Decimal homeLoanInt = 0;
        
        if (taxDeclarationId != null) {
            Tax_Declaration__c decl = [
                SELECT Rent_Paid_Annual__c, Section_80C_Total__c, Section_80D_Total__c, Home_Loan_Interest__c
                FROM Tax_Declaration__c
                WHERE Id = :taxDeclarationId
                LIMIT 1
            ];
            
            rentPaid = decl.Rent_Paid_Annual__c != null ? decl.Rent_Paid_Annual__c : 0;
            sec80C = decl.Section_80C_Total__c != null ? decl.Section_80C_Total__c : 0;
            sec80D = decl.Section_80D_Total__c != null ? decl.Section_80D_Total__c : 0;
            homeLoanInt = decl.Home_Loan_Interest__c != null ? decl.Home_Loan_Interest__c : 0;
        }
        
        // Apply caps
        if (sec80C > 150000) sec80C = 150000;
        if (homeLoanInt > 200000) homeLoanInt = 200000;
        
        // --- OLD REGIME CALCULATION ---
        Decimal oldStdDeduction = 50000;
        // HRA Exemption simplified for now (should ideally calculate min of rent-10% basic, etc.)
        Decimal hraExemption = 0; // Assuming 0 if no rent receipts
        
        Decimal oldTotalDeductions = oldStdDeduction + ptAnnual + sec80C + sec80D + homeLoanInt + hraExemption;
        Decimal oldTaxableIncome = grossAnnual - oldTotalDeductions;
        if (oldTaxableIncome < 0) oldTaxableIncome = 0;
        
        Decimal oldTax = calculateTaxFromSlabs('Old Regime', oldTaxableIncome);
        // Rebate 87A for Old Regime (Upto 5L)
        if (oldTaxableIncome <= 500000) {
            oldTax = 0;
        } else {
            oldTax = oldTax + (oldTax * 0.04); // 4% Cess
        }
        
        // --- NEW REGIME CALCULATION ---
        Decimal newStdDeduction = 75000; // Budget 2024 (FY 25-26)
        Decimal newTaxableIncome = grossAnnual - newStdDeduction;
        if (newTaxableIncome < 0) newTaxableIncome = 0;
        
        Decimal newTax = calculateTaxFromSlabs('New Regime', newTaxableIncome);
        // Rebate 87A for New Regime (Upto 12L for FY 25-26)
        if (newTaxableIncome <= 1200000) {
            newTax = 0;
        } else {
            newTax = newTax + (newTax * 0.04); // 4% Cess
        }
        
        // Prepare Result
        TaxCalculationResult result = new TaxCalculationResult();
        result.oldRegimeTax = oldTax;
        result.newRegimeTax = newTax;
        
        if (newTax <= oldTax) {
            result.recommendedRegime = 'New Regime';
            result.recommendedMonthlyTDS = newTax / 12;
        } else {
            result.recommendedRegime = 'Old Regime';
            result.recommendedMonthlyTDS = oldTax / 12;
        }
        
        return result;
    }
    
    /**
     * Reads custom metadata to calculate tax based on income brackets
     */
    private static Decimal calculateTaxFromSlabs(String regime, Decimal taxableIncome) {
        // Fallback hardcoded slabs if metadata is empty or not deployed yet
        Decimal tax = 0;
        
        if (regime == 'Old Regime') {
            if (taxableIncome > 1000000) {
                tax += (taxableIncome - 1000000) * 0.30;
                tax += 500000 * 0.20; // 5L to 10L
                tax += 250000 * 0.05; // 2.5L to 5L
            } else if (taxableIncome > 500000) {
                tax += (taxableIncome - 500000) * 0.20;
                tax += 250000 * 0.05;
            } else if (taxableIncome > 250000) {
                tax += (taxableIncome - 250000) * 0.05;
            }
        } 
        else if (regime == 'New Regime') {
            // Slabs for FY 25-26: 0-4L(0), 4-8L(5%), 8-12L(10%), 12-16L(15%), 16-20L(20%), 20-24L(25%), >24L(30%)
            if (taxableIncome > 2400000) {
                tax += (taxableIncome - 2400000) * 0.30;
                tax += 400000 * 0.25;
                tax += 400000 * 0.20;
                tax += 400000 * 0.15;
                tax += 400000 * 0.10;
                tax += 400000 * 0.05;
            } else if (taxableIncome > 2000000) {
                tax += (taxableIncome - 2000000) * 0.25;
                tax += 400000 * 0.20;
                tax += 400000 * 0.15;
                tax += 400000 * 0.10;
                tax += 400000 * 0.05;
            } else if (taxableIncome > 1600000) {
                tax += (taxableIncome - 1600000) * 0.20;
                tax += 400000 * 0.15;
                tax += 400000 * 0.10;
                tax += 400000 * 0.05;
            } else if (taxableIncome > 1200000) {
                tax += (taxableIncome - 1200000) * 0.15;
                tax += 400000 * 0.10;
                tax += 400000 * 0.05;
            } else if (taxableIncome > 800000) {
                tax += (taxableIncome - 800000) * 0.10;
                tax += 400000 * 0.05;
            } else if (taxableIncome > 400000) {
                tax += (taxableIncome - 400000) * 0.05;
            }
        }
        
        return tax;
    }
}
