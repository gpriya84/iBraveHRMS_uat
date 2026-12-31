/**
 * Service class to create and manage employee leave balances based on eligibility.
 * - Earned Leave (EL): carries forward unused prior-year EL (max 45 cap) and accrues
 *   continuously (+1/month after 12 months service), even after EL is used in the year.
 * - Casual & Sick Leave (QCL/CL, QSL/SL): prorated for same-year joiners; resets cleanly on Jan 1.
 * - Interns (Intern-Stipend, Unpaid Intern, Internship Completed (Not Retained)): not eligible for leave.
 * - Bulkified so batch / scheduler / yearly rollover stays well under SOQL/DML limits.
 */
public class LeaveBalanceService {

    private static final Decimal MAX_EL_CAP = 45;
    private static final Set<String> PRORATED_ANNUAL_CODES = new Set<String>{ 'CL', 'QCL', 'SL', 'QSL' };
    private static final Set<String> INTERN_CATEGORIES = new Set<String>{
        'Intern-Stipend',
        'Unpaid Intern',
        'Internship Completed (Not Retained)'
    };

    public static Boolean isInternUser(User emp) {
        if (emp == null) return false;
        if (String.isNotBlank(emp.Employee_Category__c) && INTERN_CATEGORIES.contains(emp.Employee_Category__c)) {
            return true;
        }
        if (String.isNotBlank(emp.Employment_Type__c) && emp.Employment_Type__c.toLowerCase().contains('intern')) {
            return true;
        }
        return false;
    }

    /**
     * Main method to create/refresh eligible leave balances for a single employee.
     */
    public static void createEligibleBalancesForEmployee(Id employeeId, String year) {
        try {
            if (employeeId == null || String.isBlank(year)) {
                throw new AuraHandledException('Employee and Year are required.');
            }
            // Validate numeric year early
            Integer.valueOf(year.trim());

            List<User> emps = [
                SELECT Id, Name, Date_of_Joining__c, Gender__c, Marital_Status__c,
                       Number_of_Children__c, Employment_Type__c, Employee_Category__c,
                       Email, Employee_IDs__c
                FROM User
                WHERE Id = :employeeId
                LIMIT 1
            ];
            if (emps.isEmpty()) {
                return;
            }
            syncBalancesForEmployees(emps, year);
        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw new AuraHandledException('Error creating leave balances: ' + e.getMessage());
        }
    }

    /**
     * Bulkified sync for any list of employees for a given calendar year (3 SOQL + 1 DML total).
     */
    public static void syncBalancesForEmployees(List<User> employees, String year) {
        if (employees == null || employees.isEmpty() || String.isBlank(year)) {
            return;
        }

        Integer currentYearInt = Integer.valueOf(year.trim());
        String prevYear = String.valueOf(currentYearInt - 1);
        Date priorYearEnd = Date.newInstance(currentYearInt - 1, 12, 31);

        Set<Id> empIds = new Set<Id>();
        for (User u : employees) {
            if (u != null && u.Id != null) {
                empIds.add(u.Id);
            }
        }
        if (empIds.isEmpty()) {
            return;
        }

        // 1. Query all active Leave Types once
        List<Leave_Type__c> leaveTypes = [
            SELECT Id, Leave_Type_Name__c, Leave_Code__c, Default_Allocation__c,
                   Minimum_Service_Months__c, Applicable_Gender__c,
                   Requires_Marital_Status__c, Max_Lifetime_Occurrences__c,
                   Accrual_Type__c, Accrual_Start_Type__c,
                   Applicable_Employment_Types__c, Is_Fallback_Leave__c,
                   Carry_Forward_Allowed__c, Max_Carry_Forward_Days__c
            FROM Leave_Type__c
            WHERE Is_Active__c = true
            ORDER BY Sort_Order__c NULLS LAST
        ];

        // 2. Query existing balances for target year & previous year across all scoped employees
        Map<String, Employee_Leave_Balance__c> currentBalByKey = new Map<String, Employee_Leave_Balance__c>();
        Map<String, Employee_Leave_Balance__c> prevBalByKey = new Map<String, Employee_Leave_Balance__c>();
        Map<Id, Map<Id, Employee_Leave_Balance__c>> currentMapByEmp = new Map<Id, Map<Id, Employee_Leave_Balance__c>>();

        for (Employee_Leave_Balance__c bal : [
            SELECT Id, Employee__c, Leave_Type__c, Year__c,
                   Total_Allocated__c, Used__c, Booked__c, Pending_Approval__c,
                   Lifetime_Usage_Count__c, Carried_Forward__c, Available__c,
                   Is_Eligible__c, Eligibility_Reason__c, Is_Active__c
            FROM Employee_Leave_Balance__c
            WHERE Employee__c IN :empIds
            AND Year__c IN :new Set<String>{ year, prevYear }
        ]) {
            String key = String.valueOf(bal.Employee__c) + '_' + String.valueOf(bal.Leave_Type__c);
            if (bal.Year__c == year) {
                currentBalByKey.put(key, bal);
                if (!currentMapByEmp.containsKey(bal.Employee__c)) {
                    currentMapByEmp.put(bal.Employee__c, new Map<Id, Employee_Leave_Balance__c>());
                }
                currentMapByEmp.get(bal.Employee__c).put(bal.Leave_Type__c, bal);
            } else if (bal.Year__c == prevYear) {
                prevBalByKey.put(key, bal);
            }
        }

        List<Employee_Leave_Balance__c> balancesToUpsert = new List<Employee_Leave_Balance__c>();

        for (User emp : employees) {
            if (emp == null || emp.Id == null) continue;

            Map<Id, Employee_Leave_Balance__c> empCurrentMap = currentMapByEmp.containsKey(emp.Id)
                ? currentMapByEmp.get(emp.Id)
                : new Map<Id, Employee_Leave_Balance__c>();

            // Option A Intern policy: no leave balances created; deactivate any stray existing rows for target year
            if (isInternUser(emp)) {
                for (Employee_Leave_Balance__c strayBal : empCurrentMap.values()) {
                    if (strayBal.Is_Eligible__c == true || strayBal.Is_Active__c == true) {
                        strayBal.Is_Eligible__c = false;
                        strayBal.Is_Active__c = false;
                        strayBal.Eligibility_Reason__c = 'Interns are not eligible for leave';
                        balancesToUpsert.add(strayBal);
                    }
                }
                continue;
            }

            if (emp.Date_of_Joining__c == null) {
                System.debug('Employee has no Date of Joining: ' + emp.Name);
                continue;
            }

            Integer serviceMonths = calculateServiceMonthsAsOf(emp.Date_of_Joining__c, Date.today());
            Integer serviceMonthsPriorYearEnd = calculateServiceMonthsAsOf(emp.Date_of_Joining__c, priorYearEnd);
            Boolean allLeavesExhausted = checkIfAllLeavesExhausted(empCurrentMap, leaveTypes);

            for (Leave_Type__c lt : leaveTypes) {
                String empLtKey = String.valueOf(emp.Id) + '_' + String.valueOf(lt.Id);
                Employee_Leave_Balance__c balance = currentBalByKey.get(empLtKey);
                Employee_Leave_Balance__c prevBal = prevBalByKey.get(empLtKey);

                EligibilityResult eligibility = checkEligibility(emp, lt, serviceMonths);
                if (lt.Is_Fallback_Leave__c && !allLeavesExhausted) {
                    eligibility.isEligible = false;
                    eligibility.reason = 'Available only when all other leaves are exhausted';
                }

                Decimal carriedForward = calculateCarryForward(lt, prevBal);
                Decimal newAllocation = calculateAllocation(
                    emp, lt, currentYearInt, serviceMonths, serviceMonthsPriorYearEnd, prevBal, carriedForward
                );

                if (balance == null) {
                    if (!eligibility.isEligible) {
                        continue; // Skip creation for ineligible types
                    }
                    balancesToUpsert.add(
                        createNewBalance(emp, lt, year, newAllocation, carriedForward, eligibility)
                    );
                } else {
                    if (eligibility.isEligible && balance.Is_Active__c == false
                        && balance.Eligibility_Reason__c == 'Interns are not eligible for leave') {
                        balance.Is_Active__c = true;
                    }
                    balance.Is_Eligible__c = eligibility.isEligible;
                    balance.Eligibility_Reason__c = eligibility.reason;

                    // Preserve existing 2026 opening/manual Production balances (where no 2025 prior record exists)
                    Boolean preserveLegacy2026 = (currentYearInt <= 2026 && prevBal == null);
                    if (!preserveLegacy2026) {
                        if (lt.Leave_Code__c == 'EL') {
                            // EL carries forward unused prior balance and continues accruing monthly even after EL is used
                            if (prevBal != null) {
                                balance.Carried_Forward__c = carriedForward;
                            }
                            balance.Total_Allocated__c = newAllocation;
                        } else if (lt.Leave_Code__c != 'CO' &&
                            (balance.Used__c == null || balance.Used__c == 0) &&
                            (balance.Booked__c == null || balance.Booked__c == 0) &&
                            (balance.Pending_Approval__c == null || balance.Pending_Approval__c == 0)) {
                            if (prevBal != null) {
                                balance.Carried_Forward__c = carriedForward;
                            }
                            balance.Total_Allocated__c = newAllocation;
                        }
                    }
                    balancesToUpsert.add(balance);
                }
            }
        }

        if (!balancesToUpsert.isEmpty()) {
            upsert balancesToUpsert;
        }
    }

    /**
     * Eligibility Result Wrapper
     */
    public class EligibilityResult {
        public Boolean isEligible;
        public String reason;

        public EligibilityResult(Boolean eligible, String msg) {
            isEligible = eligible;
            reason = msg;
        }
    }

    /**
     * Eligibility check logic
     */
    private static EligibilityResult checkEligibility(User emp, Leave_Type__c lt, Integer serviceMonths) {
        if (isInternUser(emp)) {
            return new EligibilityResult(false, 'Interns are not eligible for leave');
        }

        if (lt.Minimum_Service_Months__c != null && serviceMonths < lt.Minimum_Service_Months__c) {
            return new EligibilityResult(false,
                'Requires ' + lt.Minimum_Service_Months__c + ' months of service');
        }

        if (String.isNotBlank(lt.Applicable_Gender__c) &&
            lt.Applicable_Gender__c != 'All' &&
            lt.Applicable_Gender__c != emp.Gender__c) {
            return new EligibilityResult(false, 'Applicable only for ' + lt.Applicable_Gender__c);
        }

        if (String.isNotBlank(lt.Requires_Marital_Status__c) &&
            lt.Requires_Marital_Status__c != 'Any') {

            if (String.isBlank(emp.Marital_Status__c) ||
                emp.Marital_Status__c != lt.Requires_Marital_Status__c) {
                return new EligibilityResult(false,
                    'Requires marital status: ' + lt.Requires_Marital_Status__c);
            }
        }

        if (String.isNotBlank(lt.Applicable_Employment_Types__c) &&
            String.isNotBlank(emp.Employment_Type__c)) {

            Set<String> allowedTypes = new Set<String>(lt.Applicable_Employment_Types__c.split(';'));
            if (!allowedTypes.contains(emp.Employment_Type__c)) {
                return new EligibilityResult(false,
                    'Not applicable for ' + emp.Employment_Type__c);
            }
        }

        return new EligibilityResult(true, 'Eligible');
    }

    /**
     * Create new balance
     */
    private static Employee_Leave_Balance__c createNewBalance(
        User emp, Leave_Type__c lt, String year,
        Decimal allocation, Decimal carriedForward, EligibilityResult eligibility
    ) {
        return new Employee_Leave_Balance__c(
            Employee__c = emp.Id,
            Leave_Type__c = lt.Id,
            Year__c = year,
            Total_Allocated__c = allocation,
            Used__c = 0,
            Booked__c = 0,
            Pending_Approval__c = 0,
            Carried_Forward__c = carriedForward != null ? carriedForward : 0,
            Lifetime_Usage_Count__c = 0,
            Is_Active__c = true,
            Auto_Created__c = true,
            Eligible_From_Date__c = calculateEligibleFromDate(emp.Date_of_Joining__c, lt),
            Is_Eligible__c = eligibility.isEligible,
            Eligibility_Reason__c = eligibility.reason
        );
    }

    /**
     * Calculate carry-forward days from the previous year balance.
     * Earned Leave (EL) always carries forward unused balance up to MAX_EL_CAP (45).
     */
    private static Decimal calculateCarryForward(Leave_Type__c lt, Employee_Leave_Balance__c prevBal) {
        if (prevBal == null || lt == null) {
            return 0;
        }
        Decimal prevAvailable = prevBal.Available__c != null
            ? prevBal.Available__c
            : ((prevBal.Total_Allocated__c != null ? prevBal.Total_Allocated__c : 0)
                - (prevBal.Used__c != null ? prevBal.Used__c : 0)
                - (prevBal.Booked__c != null ? prevBal.Booked__c : 0)
                - (prevBal.Pending_Approval__c != null ? prevBal.Pending_Approval__c : 0)
                + (prevBal.Carried_Forward__c != null ? prevBal.Carried_Forward__c : 0));
        prevAvailable = Math.max(0, prevAvailable);

        if (lt.Leave_Code__c == 'EL') {
            Decimal cap = (lt.Max_Carry_Forward_Days__c != null && lt.Max_Carry_Forward_Days__c > 0)
                ? Math.min(lt.Max_Carry_Forward_Days__c, MAX_EL_CAP)
                : MAX_EL_CAP;
            return Math.min(prevAvailable, cap);
        }

        if (lt.Carry_Forward_Allowed__c == true) {
            if (lt.Max_Carry_Forward_Days__c != null && lt.Max_Carry_Forward_Days__c > 0) {
                return Math.min(prevAvailable, lt.Max_Carry_Forward_Days__c);
            }
            return prevAvailable;
        }

        return 0;
    }

    /**
     * Allocation calculation
     */
    private static Decimal calculateAllocation(
        User emp,
        Leave_Type__c lt,
        Integer currentYear,
        Integer serviceMonths,
        Integer serviceMonthsPriorYearEnd,
        Employee_Leave_Balance__c prevBal,
        Decimal carriedForward
    ) {
        Decimal allocation = lt.Default_Allocation__c == null ? 0 : lt.Default_Allocation__c;
        Integer joinYear = emp.Date_of_Joining__c.year();
        String codeUpper = lt.Leave_Code__c != null ? lt.Leave_Code__c.toUpperCase() : '';

        // Casual & Sick Leave: prorate for mid-year joiners (supports both QCL/QSL and CL/SL)
        if (joinYear == currentYear && PRORATED_ANNUAL_CODES.contains(codeUpper)) {
            Integer remainingMonths = 12 - emp.Date_of_Joining__c.month() + 1;
            allocation = Math.floor((allocation / 12) * remainingMonths);
        }

        // Earned Leave (EL): starts after 12 months service (+1/month, max balance cap 45)
        if (codeUpper == 'EL') {
            if (serviceMonths < 12) {
                allocation = 0;
            } else if (prevBal != null) {
                Integer earnedUpToPriorYear = Math.max(0, serviceMonthsPriorYearEnd - 12);
                Integer earnedLifetimeNow = Math.max(0, serviceMonths - 12);
                Integer newAccrualThisYear = Math.max(0, earnedLifetimeNow - earnedUpToPriorYear);
                Decimal capRoom = Math.max(0, MAX_EL_CAP - (carriedForward != null ? carriedForward : 0));
                allocation = Math.min(newAccrualThisYear, capRoom);
            } else {
                Integer monthsEarning = serviceMonths - 12;
                allocation = Math.min(monthsEarning, MAX_EL_CAP);
            }
        }

        return allocation;
    }

    private static Integer calculateServiceMonthsAsOf(Date doj, Date asOfDate) {
        if (doj == null || asOfDate == null || asOfDate < doj) return 0;
        return doj.daysBetween(asOfDate) / 30;
    }

    private static Date calculateEligibleFromDate(Date doj, Leave_Type__c lt) {
        return (doj == null || lt.Minimum_Service_Months__c == null)
            ? doj
            : doj.addMonths(Integer.valueOf(lt.Minimum_Service_Months__c));
    }

    /**
     * Check if all non-fallback leaves exhausted
     */
    private static Boolean checkIfAllLeavesExhausted(
        Map<Id, Employee_Leave_Balance__c> balancesMap,
        List<Leave_Type__c> leaveTypes
    ) {
        for (Leave_Type__c lt : leaveTypes) {
            if (lt.Is_Fallback_Leave__c) continue;

            Employee_Leave_Balance__c bal = balancesMap.get(lt.Id);
            if (bal != null && bal.Is_Eligible__c) {
                Decimal available =
                    (bal.Total_Allocated__c != null ? bal.Total_Allocated__c : 0)
                    - (bal.Used__c != null ? bal.Used__c : 0)
                    - (bal.Booked__c != null ? bal.Booked__c : 0)
                    - (bal.Pending_Approval__c != null ? bal.Pending_Approval__c : 0)
                    + (bal.Carried_Forward__c != null ? bal.Carried_Forward__c : 0);
                if (available > 0) return false;
            }
        }
        return true;
    }

    /**
     * Create balances for all active employees (bulkified)
     */
    public static void createBalancesForAllEmployees(String year) {
        List<User> employees = [
            SELECT Id, Name, Date_of_Joining__c, Gender__c, Marital_Status__c,
                   Number_of_Children__c, Employment_Type__c, Employee_Category__c,
                   Email, Employee_IDs__c
            FROM User
            WHERE IsActive = true
            AND Employee_IDs__c != null
            AND Date_of_Joining__c != null
            LIMIT 1000
        ];
        syncBalancesForEmployees(employees, year);
    }

    /**
     * Reset / roll over balances for new year (bulkified)
     */
    public static void resetBalancesForNewYear(String newYear) {
        createBalancesForAllEmployees(newYear);
    }
}