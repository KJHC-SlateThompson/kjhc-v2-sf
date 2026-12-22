/*
*   File: KJ_Engine_Job.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/2/2026
*   Description: This class is built to hold the operations needed for the Job object
*
*   Index:
*       Constants                   private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_Job.md
*           Lookups                 findParentAccounts, findProjectsWithOpenFollowUp
*/
public with sharing class KJ_Engine_Job {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_ACCOUNT_ERROR       = 'No Parent Account. Parent Account required.';
    private static final String NO_PROJECT_ERROR       = 'No Parent Project. Parent Project required.';
    private static final String NO_PROPERTY_ERROR      = 'No Customer Property. Customer Property required.';
    private static final String INVALID_SCHEDULE_ERROR = 'Scheduled end is before (or the same as) scheduled start.';
    private static final String INVALID_ACTUALS_ERROR  = 'Actual end is before (or the same as) actual start.';
    private static final String INVALID_TRAVEL_ERROR   = 'Travel end is before (or the same as) Travel start.';

    private static final String NEEDS_SCHEDULING    = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.NEEDS_SCHEDULING);
    private static final String SCHEDULED           = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.SCHEDULED);
    private static final String COMPLETED           = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.COMPLETED);
    private static final String CANCELED            = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.CANCELED);
    private static final String CANNOT_COMPLETE     = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.CANNOT_COMPLETE);
    private static final String PROJECT_IN_PROGRESS = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.ProjectStatus.IN_PROGRESS);
    private static final String CURRENT_CUSTOMER    = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.AccountStatus.CURRENT_CUSTOMER);

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // The Project first, since it fills a blank Account and Property
        Set<Id> parentProjectIds = new Set<Id>();
        for(Job__c record : (List<Job__c>) ctx.newList){
            parentProjectIds.add(record.Parent_Project__c);
        }
        Map<Id, Project__c> parentProjects = new Map<Id, Project__c>([
            SELECT Parent_Account__c, Customer_Property__c, Primary_Contact__c, Sector__c, Service_Type__c,
                Branch_Territory__c, Project_Priority_Level__c, Job_Notes__c
            FROM Project__c
            WHERE Id IN :parentProjectIds
        ]);

        Set<Id> parentAccountIds = new Set<Id>();
        Set<Id> accountIdsWithoutProperty = new Set<Id>();
        for(Job__c record : (List<Job__c>) ctx.newList){
            Project__c parentProject = parentProjects.get(record.Parent_Project__c);

            fillParentAccount(record, parentProject);
            fillCustomerProperty(record, parentProject?.Customer_Property__c);

            parentAccountIds.add(record.Parent_Account__c);
            if(record.Customer_Property__c == null && record.Parent_Account__c != null){
                accountIdsWithoutProperty.add(record.Parent_Account__c);
            }
        }

        // Then the Account, whose only Property fills one that's still blank
        Map<Id, Account> parentAccounts = new Map<Id, Account>([
            SELECT Account_Sector__c, Account_Primary_Contact__c, Branch_Territory__c
            FROM Account
            WHERE Id IN :parentAccountIds
        ]);
        if(!accountIdsWithoutProperty.isEmpty()){
            Map<Id, Customer_Property__c> onlyProperties = KJ_Engine_CustomerProperty.findOnlyProperties(accountIdsWithoutProperty);
            for(Job__c record : (List<Job__c>) ctx.newList){
                fillCustomerProperty(record, onlyProperties.get(record.Parent_Account__c)?.Id);
            }
        }

        Set<Id> maintenancePropertyIds = new Set<Id>();

        for(Job__c record : (List<Job__c>) ctx.newList){
            if(isMissingParent(record, null, pkg))   { continue; }
            if(hasInvalidSchedule(record, null, pkg)){ continue; }
            if(hasInvalidActuals(record, null, pkg)) { continue; }
            if(hasInvalidTravel(record, null, pkg))  { continue; }

            // Related Objects (null when not linked)
            Project__c parentProject = parentProjects.get(record.Parent_Project__c);
            Account parentAccount    = parentAccounts.get(record.Parent_Account__c);

            fillPrimaryContact(record, parentProject, parentAccount);
            fillSector(record, parentProject, parentAccount);
            fillServiceType(record, parentProject);
            fillBranchTerritory(record, parentProject, parentAccount);
            fillPriority(record, parentProject);
            fillNotes(record, parentProject);
            markScheduled(record, null);
            flagCallBackAsFollowUp(record, null);

            if(isMaintenance(record)){
                maintenancePropertyIds.add(record.Customer_Property__c);
            }
        }

        if(!maintenancePropertyIds.isEmpty()){
            Set<Id> memberPropertyIds = KJ_Engine_HvacUnit.findPropertiesWithMembership(maintenancePropertyIds);
            for(Job__c record : (List<Job__c>) ctx.newList){
                flagKintyClub(record, memberPropertyIds);
            }
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Job__c record : (List<Job__c>) ctx.newList){
            Job__c oldRecord = (Job__c) ctx.oldMap.get(record.Id);

            if(isMissingParent(record, oldRecord, pkg)){ continue; }

            markScheduled(record, oldRecord);
            flagCallBackAsFollowUp(record, oldRecord);
            if(record.Job_Status__c != oldRecord.Job_Status__c){
                stampTravelStart(record);
                stampActualStart(record);
                stampActualEnd(record);
            }

            if(hasInvalidSchedule(record, oldRecord, pkg)){ continue; }
            if(hasInvalidActuals(record, oldRecord, pkg)) { continue; }
            if(hasInvalidTravel(record, oldRecord, pkg))  { continue; }
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){}

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        markLastServiceDates((List<Job__c>) ctx.newList);
        evaluateProjectStatus((List<Job__c>) ctx.newList);
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Sort the Jobs by what changed, so an ordinary edit runs no queries
        List<Job__c> changedJobs   = new List<Job__c>();    // status, actual end or Account
        List<Job__c> outdatedJobs  = new List<Job__c>();    // the old version of a Job that may have set the Last Service Date
        List<Job__c> completedJobs = new List<Job__c>();    // just became Completed
        List<Job__c> followUpJobs  = new List<Job__c>();    // just became Completed with a follow-up required
        for(Job__c record : (List<Job__c>) ctx.newList){
            Job__c oldRecord = (Job__c) ctx.oldMap.get(record.Id);

            if(
                record.Job_Status__c == oldRecord.Job_Status__c &&
                record.Actual_End__c == oldRecord.Actual_End__c &&
                record.Parent_Account__c == oldRecord.Parent_Account__c &&
                record.Follow_up_Visit_Required__c == oldRecord.Follow_up_Visit_Required__c
            ){
                continue;
            }

            changedJobs.add(record);
            if(isServiced(oldRecord)){
                outdatedJobs.add(oldRecord);
            }
            if(isCompleted(record) && !isCompleted(oldRecord)){
                completedJobs.add(record);
            }
            if(needsFollowUp(record) && !needsFollowUp(oldRecord)){
                followUpJobs.add(record);
            }
        }
        if(changedJobs.isEmpty()){
            return;
        }

        recalculateLastServiceDates(outdatedJobs);
        markLastServiceDates(changedJobs);
        promoteAccounts(completedJobs);
        evaluateProjectStatus(changedJobs);
        createFollowUpJobs(followUpJobs);
    }
    public static void onAfterDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        List<Job__c> outdatedJobs = new List<Job__c>();
        for(Job__c record : (List<Job__c>) ctx.oldList){
            if(isServiced(record)){
                outdatedJobs.add(record);
            }
        }

        recalculateLastServiceDates(outdatedJobs);
    }
    public static void onAfterUndelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        markLastServiceDates((List<Job__c>) ctx.newList);
    }

    // Called methods
    // 5.1 Fill a blank Parent Account from the Project
    private static void fillParentAccount(Job__c record, Project__c parentProject){
        if(record.Parent_Account__c == null){
            record.Parent_Account__c = parentProject?.Parent_Account__c;
        }
    }
    // 5.2 Fill a blank Customer Property from the Project, then from the Account when it has exactly one
    private static void fillCustomerProperty(Job__c record, Id propertyId){
        if(record.Customer_Property__c == null){
            record.Customer_Property__c = propertyId;
        }
    }
    // 5.3 Require an Account, Project and Customer Property. On update, only clearing one is blocked,
    // so older Jobs saved without them can still be edited.
    private static Boolean isMissingParent(Job__c record, Job__c oldRecord, KJ_Tool_Package pkg){
        if(record.Parent_Account__c == null && (oldRecord == null || oldRecord.Parent_Account__c != null)){
            addValidationError(record, NO_ACCOUNT_ERROR, pkg);
            return true;
        }
        if(record.Parent_Project__c == null && (oldRecord == null || oldRecord.Parent_Project__c != null)){
            addValidationError(record, NO_PROJECT_ERROR, pkg);
            return true;
        }
        if(record.Customer_Property__c == null && (oldRecord == null || oldRecord.Customer_Property__c != null)){
            addValidationError(record, NO_PROPERTY_ERROR, pkg);
            return true;
        }
        return false;
    }
    // 5.4 Require the scheduled end to be after the scheduled start
    private static Boolean hasInvalidSchedule(Job__c record, Job__c oldRecord, KJ_Tool_Package pkg){
        if(record.Scheduled_Start__c == oldRecord?.Scheduled_Start__c && record.Scheduled_End__c == oldRecord?.Scheduled_End__c){
            return false;
        }
        if(!(record.Scheduled_End__c <= record.Scheduled_Start__c)){
            return false;
        }

        addValidationError(record, INVALID_SCHEDULE_ERROR, pkg);
        return true;
    }
    // 5.5 Require the actual end to be after the actual start
    private static Boolean hasInvalidActuals(Job__c record, Job__c oldRecord, KJ_Tool_Package pkg){
        if(record.Actual_Start__c == oldRecord?.Actual_Start__c && record.Actual_End__c == oldRecord?.Actual_End__c){
            return false;
        }
        if(!(record.Actual_End__c <= record.Actual_Start__c)){
            return false;
        }

        addValidationError(record, INVALID_ACTUALS_ERROR, pkg);
        return true;
    }
    // 5.6 Require the travel end to be after the travel start
    private static Boolean hasInvalidTravel(Job__c record, Job__c oldRecord, KJ_Tool_Package pkg){
        if(record.Travel_Start__c == oldRecord?.Travel_Start__c && record.Travel_End__c == oldRecord?.Travel_End__c){
            return false;
        }
        if(!(record.Travel_End__c <= record.Travel_Start__c)){
            return false;
        }

        addValidationError(record, INVALID_TRAVEL_ERROR, pkg);
        return true;
    }
    // 5.7 Fill a blank primary contact from the Project, then the Account
    private static void fillPrimaryContact(Job__c record, Project__c parentProject, Account parentAccount){
        if(record.Primary_Contact__c == null){
            record.Primary_Contact__c = parentProject?.Primary_Contact__c ?? parentAccount?.Account_Primary_Contact__c;
        }
    }
    // 5.8 Fill a blank sector from the Project, then the Account
    private static void fillSector(Job__c record, Project__c parentProject, Account parentAccount){
        if(record.Job_Sector__c == null){
            record.Job_Sector__c = parentProject?.Sector__c ?? parentAccount?.Account_Sector__c;
        }
    }
    // 5.9 Fill a blank service type from the Project
    private static void fillServiceType(Job__c record, Project__c parentProject){
        if(record.Service_Type__c == null){
            record.Service_Type__c = parentProject?.Service_Type__c;
        }
    }
    // 5.10 Fill a blank territory from the Project, then the Account
    private static void fillBranchTerritory(Job__c record, Project__c parentProject, Account parentAccount){
        if(record.Branch_Territory__c == null){
            record.Branch_Territory__c = parentProject?.Branch_Territory__c ?? parentAccount?.Branch_Territory__c;
        }
    }
    // 5.11 Fill a blank priority from the Project
    private static void fillPriority(Job__c record, Project__c parentProject){
        if(record.Priority_Level__c == null){
            record.Priority_Level__c = parentProject?.Project_Priority_Level__c;
        }
    }
    // 5.12 Fill blank Office and Field Notes from the Project's Job Notes
    private static void fillNotes(Job__c record, Project__c parentProject){
        if(String.isBlank(record.Office_Notes__c)){
            record.Office_Notes__c = parentProject?.Job_Notes__c;
        }
        if(String.isBlank(record.Field_Notes__c)){
            record.Field_Notes__c = parentProject?.Job_Notes__c;
        }
    }
    // 5.13 Move a Job from Needs Scheduling to Scheduled once it has a scheduled start
    private static void markScheduled(Job__c record, Job__c oldRecord){
        if(
            KJ_Model_Picklist.mapToJobStatus(record.Job_Status__c) == KJ_Model_Picklist.JobStatus.NEEDS_SCHEDULING &&
            record.Scheduled_Start__c != null &&
            oldRecord?.Scheduled_Start__c == null
        ){
            record.Job_Status__c = SCHEDULED;
        }
    }
    // 5.14 A call back is a follow-up visit
    private static void flagCallBackAsFollowUp(Job__c record, Job__c oldRecord){
        if(record.Call_Back_Appointment__c == true && oldRecord?.Call_Back_Appointment__c != true){
            record.Follow_up_Visit__c = true;
        }
    }
    // 5.15 Flag a maintenance Job as a Kinty Club Appointment when a unit at the Property has a current Membership
    private static void flagKintyClub(Job__c record, Set<Id> memberPropertyIds){
        if(isMaintenance(record) && memberPropertyIds.contains(record.Customer_Property__c)){
            record.Kinty_Club_Appointment__c = true;
        }
    }
    // 5.16 Stamp the travel start when a Job goes On The Way
    private static void stampTravelStart(Job__c record){
        if(
            KJ_Model_Picklist.mapToJobStatus(record.Job_Status__c) == KJ_Model_Picklist.JobStatus.ON_THE_WAY &&
            record.Travel_Start__c == null &&
            record.Travel_End__c == null
        ){
            record.Travel_Start__c = System.now();
        }
    }
    // 5.17 Stamp the actual start, and the end of any travel, when a Job goes In Progress.
    // A stamp is skipped when it would put an end before its start.
    private static void stampActualStart(Job__c record){
        if(KJ_Model_Picklist.mapToJobStatus(record.Job_Status__c) != KJ_Model_Picklist.JobStatus.IN_PROGRESS){
            return;
        }

        if(record.Actual_Start__c == null && record.Actual_End__c == null){
            record.Actual_Start__c = System.now();
        }
        if(record.Travel_End__c == null && record.Travel_Start__c < System.now()){
            record.Travel_End__c = System.now();
        }
    }
    // 5.18 Stamp the actual end when a Job is Completed. Skipped when the actual start isn't in the past.
    private static void stampActualEnd(Job__c record){
        if(isCompleted(record) && record.Actual_End__c == null && !(record.Actual_Start__c >= System.now())){
            record.Actual_End__c = System.now();
        }
    }
    // 5.19 Mark the Last Service Date on the Account when a Job is Completed (only ever moves it later)
    private static void markLastServiceDates(List<Job__c> jobs){
        List<Job__c> servicedJobs = new List<Job__c>();
        for(Job__c record : jobs){
            if(isServiced(record)){
                servicedJobs.add(record);
            }
        }
        if(servicedJobs.isEmpty()){
            return;
        }

        // Related Objects
        Map<Id, Account> parentAccounts = findParentAccounts(servicedJobs);
        Map<Id, Account> updates = new Map<Id, Account>();

        for(Job__c record : servicedJobs){
            Account parentAccount = parentAccounts.get(record.Parent_Account__c);
            if(parentAccount == null){
                continue;
            }

            Date serviceDate = record.Actual_End__c.date();
            if(parentAccount.Last_Service_Date__c == null || serviceDate > parentAccount.Last_Service_Date__c){
                parentAccount.Last_Service_Date__c = serviceDate;
                updates.put(parentAccount.Id, parentAccount);
            }
        }

        if(!updates.isEmpty()){
            update updates.values();
        }
    }
    // 5.20 Look the Last Service Date up again when the Job that set it is deleted, reopened, moved or corrected.
    // A date that didn't come from one of these Jobs is left alone.
    private static void recalculateLastServiceDates(List<Job__c> outdatedJobs){
        if(outdatedJobs.isEmpty()){
            return;
        }

        // Related Objects
        Map<Id, Account> parentAccounts = findParentAccounts(outdatedJobs);
        Map<Id, Account> updates = new Map<Id, Account>();

        for(Job__c outdatedJob : outdatedJobs){
            Account parentAccount = parentAccounts.get(outdatedJob.Parent_Account__c);

            if(parentAccount != null && parentAccount.Last_Service_Date__c == outdatedJob.Actual_End__c.date()){
                updates.put(parentAccount.Id, new Account(Id = parentAccount.Id, Last_Service_Date__c = null));
            }
        }
        if(updates.isEmpty()){
            return;
        }

        for(AggregateResult result : [
            SELECT Parent_Account__c accountId, MAX(Actual_End__c) lastEnd
            FROM Job__c
            WHERE Parent_Account__c IN :updates.keySet() AND Job_Status__c = :COMPLETED AND Actual_End__c != null
            GROUP BY Parent_Account__c
        ]){
            updates.get((Id) result.get('accountId')).Last_Service_Date__c = ((Datetime) result.get('lastEnd')).date();
        }

        update updates.values();
    }
    // 5.21 Make a Lead or Lost Account a Current Customer when one of its Jobs is Completed
    private static void promoteAccounts(List<Job__c> completedJobs){
        if(completedJobs.isEmpty()){
            return;
        }

        List<Account> toUpdate = new List<Account>();

        for(Account parentAccount : findParentAccounts(completedJobs).values()){
            KJ_Model_Picklist.AccountStatus status = KJ_Model_Picklist.mapToAccountStatus(parentAccount.Account_Status__c);

            if(status == KJ_Model_Picklist.AccountStatus.LEAD || status == KJ_Model_Picklist.AccountStatus.LOST){
                toUpdate.add(new Account(Id = parentAccount.Id, Account_Status__c = CURRENT_CUSTOMER));
            }
        }

        if(!toUpdate.isEmpty()){
            update toUpdate;
        }
    }
    // 5.22 Evaluate the Project's status from its parts. Jobs are the only part so far: work that has
    // started puts a Project that hasn't In Progress. Closing a Project is left to a person.
    private static void evaluateProjectStatus(List<Job__c> jobs){
        Set<Id> startedProjectIds = new Set<Id>();
        for(Job__c record : jobs){
            if(isStarted(record)){
                startedProjectIds.add(record.Parent_Project__c);
            }
        }
        if(startedProjectIds.isEmpty()){
            return;
        }

        List<Project__c> toUpdate = new List<Project__c>();

        for(Project__c parentProject : [
            SELECT Project_Status__c
            FROM Project__c
            WHERE Id IN :startedProjectIds
        ]){
            switch on KJ_Model_Picklist.mapToProjectStatus(parentProject.Project_Status__c) {
                when NEW_PROJECT, PLANNING, PENDING, UNKNOWN {
                    toUpdate.add(new Project__c(Id = parentProject.Id, Project_Status__c = PROJECT_IN_PROGRESS));
                }
            }
        }

        if(!toUpdate.isEmpty()){
            update toUpdate;
        }
    }
    // 5.23 Create the next Job when one is Completed with a follow-up required. Skipped when the Project
    // already has an open follow-up. Times, money and flags start fresh.
    private static void createFollowUpJobs(List<Job__c> followUpJobs){
        if(followUpJobs.isEmpty()){
            return;
        }

        Set<Id> projectIdsWithFollowUp = findProjectsWithOpenFollowUp(followUpJobs);
        List<Job__c> toInsert = new List<Job__c>();

        for(Job__c record : followUpJobs){
            if(record.Parent_Account__c == null || record.Parent_Project__c == null || record.Customer_Property__c == null){
                continue;
            }
            if(!projectIdsWithFollowUp.add(record.Parent_Project__c)){
                continue;
            }

            toInsert.add(new Job__c(
                Job_Status__c        = NEEDS_SCHEDULING,
                Follow_up_Visit__c   = true,
                Parent_Account__c    = record.Parent_Account__c,
                Parent_Project__c    = record.Parent_Project__c,
                Customer_Property__c = record.Customer_Property__c,
                Primary_Contact__c   = record.Primary_Contact__c,
                Job_Sector__c        = record.Job_Sector__c,
                Service_Type__c      = record.Service_Type__c,
                Branch_Territory__c  = record.Branch_Territory__c,
                Priority_Level__c    = record.Priority_Level__c
            ));
        }

        if(!toInsert.isEmpty()){
            insert toInsert;
        }
    }

    // Lookups
    private static Map<Id, Account> findParentAccounts(List<Job__c> jobs){
        Set<Id> parentAccountIds = new Set<Id>();
        for(Job__c record : jobs){
            parentAccountIds.add(record.Parent_Account__c);
        }

        return new Map<Id, Account>([
            SELECT Last_Service_Date__c, Account_Status__c
            FROM Account
            WHERE Id IN :parentAccountIds
        ]);
    }

    private static Set<Id> findProjectsWithOpenFollowUp(List<Job__c> jobs){
        Set<Id> parentProjectIds = new Set<Id>();
        for(Job__c record : jobs){
            parentProjectIds.add(record.Parent_Project__c);
        }

        Set<Id> foundIds = new Set<Id>();
        for(Job__c openFollowUp : [
            SELECT Parent_Project__c
            FROM Job__c
            WHERE Parent_Project__c IN :parentProjectIds
                AND Follow_up_Visit__c = true
                AND Job_Status__c NOT IN (:COMPLETED, :CANCELED, :CANNOT_COMPLETE)
        ]){
            foundIds.add(openFollowUp.Parent_Project__c);
        }
        return foundIds;
    }

    // What a Job's status says about it
    private static Boolean isCompleted(Job__c record){
        return KJ_Model_Picklist.mapToJobStatus(record.Job_Status__c) == KJ_Model_Picklist.JobStatus.COMPLETED;
    }
    private static Boolean isStarted(Job__c record){
        return isCompleted(record) || KJ_Model_Picklist.mapToJobStatus(record.Job_Status__c) == KJ_Model_Picklist.JobStatus.IN_PROGRESS;
    }
    private static Boolean isServiced(Job__c record){
        return isCompleted(record) && record.Actual_End__c != null;
    }
    private static Boolean needsFollowUp(Job__c record){
        return isCompleted(record) && record.Follow_up_Visit_Required__c == true;
    }
    private static Boolean isMaintenance(Job__c record){
        return KJ_Model_Picklist.mapToServiceType(record.Service_Type__c) == KJ_Model_Picklist.ServiceType.MAINTENANCE;
    }

    private static void addValidationError(Job__c record, String message, KJ_Tool_Package pkg){
        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            message,
            record
        ));
    }
}
