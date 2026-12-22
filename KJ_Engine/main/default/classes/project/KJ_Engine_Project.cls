/*
*   File: KJ_Engine_Project.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/2/2026
*   Description: This class is built to hold the operations needed for the Project object
*
*   Index:
*       Constants                   private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_Project.md
*           Lookups                 countUnits
*/
public with sharing class KJ_Engine_Project {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_ACCOUNT_ERROR       = 'No Parent Account. Parent Account required.';
    private static final String INVALID_SCHEDULE_ERROR = 'Scheduled end date is before scheduled start date.';
    private static final String INVALID_ACTUALS_ERROR  = 'Actual end date is before actual start date.';
    private static final String NEW_PROJECT            = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.ProjectStatus.NEW_PROJECT);

    // Jobs in these statuses are done, so Project changes no longer reach them
    private static final Set<String> CLOSED_JOB_STATUSES = new Set<String>{
        KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.COMPLETED),
        KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.CANCELED),
        KJ_Model_Picklist.mapToString(KJ_Model_Picklist.JobStatus.CANNOT_COMPLETE)
    };

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // The Property first, since its owner fills a blank Account
        Set<Id> projectPropertyIds = new Set<Id>();
        for(Project__c record : (List<Project__c>) ctx.newList){
            projectPropertyIds.add(record.Customer_Property__c);
        }
        Map<Id, Customer_Property__c> projectProperties = new Map<Id, Customer_Property__c>([
            SELECT Property_Owner_Account__c, Property_Sector__c, Property_Address__Street__s
            FROM Customer_Property__c
            WHERE Id IN :projectPropertyIds
        ]);

        Set<Id> parentAccountIds = new Set<Id>();
        Set<Id> accountIdsWithoutProperty = new Set<Id>();
        for(Project__c record : (List<Project__c>) ctx.newList){
            fillParentAccount(record, projectProperties.get(record.Customer_Property__c));

            parentAccountIds.add(record.Parent_Account__c);
            if(record.Customer_Property__c == null && record.Parent_Account__c != null){
                accountIdsWithoutProperty.add(record.Parent_Account__c);
            }
        }

        // Related Objects
        Map<Id, Account> parentAccounts = new Map<Id, Account>([
            SELECT Account_Sector__c, Account_Primary_Contact__c, Branch_Territory__c
            FROM Account
            WHERE Id IN :parentAccountIds
        ]);
        Map<Id, Customer_Property__c> onlyProperties = new Map<Id, Customer_Property__c>();
        if(!accountIdsWithoutProperty.isEmpty()){
            onlyProperties = KJ_Engine_CustomerProperty.findOnlyProperties(accountIdsWithoutProperty);
            for(Customer_Property__c found : onlyProperties.values()){
                projectProperties.put(found.Id, found);
            }
        }
        Map<Id, Integer> unitCounts = countUnits(projectProperties.keySet());

        for(Project__c record : (List<Project__c>) ctx.newList){
            if(isMissingAccount(record, null, pkg)){ continue; }

            fillCustomerProperty(record, onlyProperties.get(record.Parent_Account__c));

            // Related Objects (null when not linked)
            Account parentAccount                = parentAccounts.get(record.Parent_Account__c);
            Customer_Property__c projectProperty = projectProperties.get(record.Customer_Property__c);

            fillStatus(record);
            if(String.isBlank(record.Origin_Record_ID__c)){
                stampActualStart(record);
                stampActualEnd(record);
            }

            if(hasInvalidSchedule(record, null, pkg)){ continue; }
            if(hasInvalidActuals(record, null, pkg)) { continue; }

            fillPrimaryContact(record, parentAccount);
            fillSector(record, projectProperty, parentAccount);
            fillBranchTerritory(record, parentAccount);
            fillUnitsToService(record, unitCounts);
            fillProjectName(record, projectProperty);
            fillRecordOrigin(record);
            fillOriginCreatedDate(record);
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Project__c record : (List<Project__c>) ctx.newList){
            Project__c oldRecord = (Project__c) ctx.oldMap.get(record.Id);

            if(isMissingAccount(record, oldRecord, pkg)){ continue; }

            if(record.Project_Status__c != oldRecord.Project_Status__c){
                stampActualStart(record);
                stampActualEnd(record);
            }

            if(hasInvalidSchedule(record, oldRecord, pkg)){ continue; }
            if(hasInvalidActuals(record, oldRecord, pkg)) { continue; }
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){}

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        Map<Id, SObject> updates = new Map<Id, SObject>();

        for(Project__c record : (List<Project__c>) ctx.newList){
            fillOriginRecordId(record, updates);
        }

        if(!updates.isEmpty()){
            update updates.values();
        }
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Projects with a change their open Jobs should hear about
        Set<Id> changedProjectIds = new Set<Id>();
        for(Project__c record : (List<Project__c>) ctx.newList){
            Project__c oldRecord = (Project__c) ctx.oldMap.get(record.Id);

            if(
                record.Job_Notes__c              != oldRecord.Job_Notes__c ||
                record.Primary_Contact__c        != oldRecord.Primary_Contact__c ||
                record.Branch_Territory__c       != oldRecord.Branch_Territory__c ||
                record.Project_Priority_Level__c != oldRecord.Project_Priority_Level__c ||
                record.Service_Type__c           != oldRecord.Service_Type__c
            ){
                changedProjectIds.add(record.Id);
            }
        }
        if(changedProjectIds.isEmpty()){
            return;
        }

        Map<Id, SObject> updates = new Map<Id, SObject>();

        for(Job__c openJob : [
            SELECT Parent_Project__c, Office_Notes__c, Field_Notes__c, Primary_Contact__c,
                Branch_Territory__c, Priority_Level__c, Service_Type__c
            FROM Job__c
            WHERE Parent_Project__c IN :changedProjectIds AND Job_Status__c NOT IN :CLOSED_JOB_STATUSES
        ]){
            Project__c record    = (Project__c) ctx.newMap.get(openJob.Parent_Project__c);
            Project__c oldRecord = (Project__c) ctx.oldMap.get(openJob.Parent_Project__c);

            pushNotesToJob(record, oldRecord, openJob, updates);
            pushDetailsToJob(record, oldRecord, openJob, updates);
        }

        if(!updates.isEmpty()){
            update updates.values();
        }
    }
    public static void onAfterDelete(KJ_Tool_Package pkg){}
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
    // 5.1 Fill a blank Parent Account with the Property's owner
    private static void fillParentAccount(Project__c record, Customer_Property__c projectProperty){
        if(record.Parent_Account__c == null){
            record.Parent_Account__c = projectProperty?.Property_Owner_Account__c;
        }
    }
    // 5.2 Require a Parent Account. On update, only clearing it is blocked.
    private static Boolean isMissingAccount(Project__c record, Project__c oldRecord, KJ_Tool_Package pkg){
        if(record.Parent_Account__c != null || (oldRecord != null && oldRecord.Parent_Account__c == null)){
            return false;
        }

        addValidationError(record, NO_ACCOUNT_ERROR, pkg);
        return true;
    }
    // 5.3 Fill a blank Customer Property when the Account has exactly one
    private static void fillCustomerProperty(Project__c record, Customer_Property__c onlyProperty){
        if(record.Customer_Property__c == null){
            record.Customer_Property__c = onlyProperty?.Id;
        }
    }
    // 5.4 Default the status to New
    private static void fillStatus(Project__c record){
        if(String.isBlank(record.Project_Status__c)){
            record.Project_Status__c = NEW_PROJECT;
        }
    }
    // 5.5 Stamp the actual start when a Project goes In Progress.
    // Skipped when an actual end is already earlier, so the stamp can't break the dates.
    private static void stampActualStart(Project__c record){
        if(
            KJ_Model_Picklist.mapToProjectStatus(record.Project_Status__c) == KJ_Model_Picklist.ProjectStatus.IN_PROGRESS &&
            record.Actual_Start_Date__c == null &&
            !(record.Actual_End_Date__c < System.today())
        ){
            record.Actual_Start_Date__c = System.today();
        }
    }
    // 5.6 Stamp the actual end when a Project is Completed.
    // Skipped when the actual start is still ahead, so the stamp can't break the dates.
    private static void stampActualEnd(Project__c record){
        if(
            KJ_Model_Picklist.mapToProjectStatus(record.Project_Status__c) == KJ_Model_Picklist.ProjectStatus.COMPLETED &&
            record.Actual_End_Date__c == null &&
            !(record.Actual_Start_Date__c > System.today())
        ){
            record.Actual_End_Date__c = System.today();
        }
    }
    // 5.7 Block a scheduled end before the scheduled start
    private static Boolean hasInvalidSchedule(Project__c record, Project__c oldRecord, KJ_Tool_Package pkg){
        if(
            record.Scheduled_Start_Date__c == oldRecord?.Scheduled_Start_Date__c &&
            record.Scheduled_End_Date__c == oldRecord?.Scheduled_End_Date__c
        ){
            return false;
        }
        if(!(record.Scheduled_End_Date__c < record.Scheduled_Start_Date__c)){
            return false;
        }

        addValidationError(record, INVALID_SCHEDULE_ERROR, pkg);
        return true;
    }
    // 5.8 Block an actual end before the actual start
    private static Boolean hasInvalidActuals(Project__c record, Project__c oldRecord, KJ_Tool_Package pkg){
        if(
            record.Actual_Start_Date__c == oldRecord?.Actual_Start_Date__c &&
            record.Actual_End_Date__c == oldRecord?.Actual_End_Date__c
        ){
            return false;
        }
        if(!(record.Actual_End_Date__c < record.Actual_Start_Date__c)){
            return false;
        }

        addValidationError(record, INVALID_ACTUALS_ERROR, pkg);
        return true;
    }
    // 5.9 Fill a blank primary contact from the Account
    private static void fillPrimaryContact(Project__c record, Account parentAccount){
        if(record.Primary_Contact__c == null){
            record.Primary_Contact__c = parentAccount?.Account_Primary_Contact__c;
        }
    }
    // 5.10 Fill a blank sector from the Property, then the Account
    private static void fillSector(Project__c record, Customer_Property__c projectProperty, Account parentAccount){
        if(record.Sector__c == null){
            record.Sector__c = projectProperty?.Property_Sector__c ?? parentAccount?.Account_Sector__c;
        }
    }
    // 5.11 Fill a blank territory from the Account
    private static void fillBranchTerritory(Project__c record, Account parentAccount){
        if(record.Branch_Territory__c == null){
            record.Branch_Territory__c = parentAccount?.Branch_Territory__c;
        }
    }
    // 5.12 Fill blank Units To Service with the number of units at the Property
    private static void fillUnitsToService(Project__c record, Map<Id, Integer> unitCounts){
        if(record.Units_To_Service__c == null){
            record.Units_To_Service__c = unitCounts.get(record.Customer_Property__c);
        }
    }
    // 5.13 Name a Project {street address} - {start date}
    private static void fillProjectName(Project__c record, Customer_Property__c projectProperty){
        if(
            String.isBlank(record.Project_Name__c) &&
            String.isNotBlank(projectProperty?.Property_Address__Street__s) &&
            record.Scheduled_Start_Date__c != null
        ){
            record.Project_Name__c = projectProperty.Property_Address__Street__s.left(100) + ' - ' + record.Scheduled_Start_Date__c.format();
        }
    }
    // 5.14 Default the Record Origin to KJHC Salesforce V2
    private static void fillRecordOrigin(Project__c record){
        if(String.isBlank(record.Record_Origin__c)){
            record.Record_Origin__c = 'KJHC Salesforce V2';
        }
    }
    // 5.15 Default the Origin Created Date to the insert date
    private static void fillOriginCreatedDate(Project__c record){
        if(record.Origin_Created_Date__c == null){
            record.Origin_Created_Date__c = System.today();
        }
    }
    // 5.16 Default the Origin Record Id to the Salesforce Id (the Id only exists after insert)
    private static void fillOriginRecordId(Project__c record, Map<Id, SObject> updates){
        if(String.isBlank(record.Origin_Record_ID__c)){
            updates.put(record.Id, new Project__c(Id = record.Id, Origin_Record_ID__c = record.Id));
        }
    }
    // 5.17 Push changed Job Notes to open Jobs. Notes someone edited on the Job are left alone.
    private static void pushNotesToJob(Project__c record, Project__c oldRecord, Job__c openJob, Map<Id, SObject> updates){
        if(record.Job_Notes__c == oldRecord.Job_Notes__c){
            return;
        }

        if(openJob.Office_Notes__c == oldRecord.Job_Notes__c){
            jobUpdate(openJob.Id, updates).Office_Notes__c = record.Job_Notes__c;
        }
        if(openJob.Field_Notes__c == oldRecord.Job_Notes__c){
            jobUpdate(openJob.Id, updates).Field_Notes__c = record.Job_Notes__c;
        }
    }
    // 5.18 Push a changed contact, territory, priority or service type to open Jobs still holding the old value
    private static void pushDetailsToJob(Project__c record, Project__c oldRecord, Job__c openJob, Map<Id, SObject> updates){
        if(record.Primary_Contact__c != oldRecord.Primary_Contact__c && openJob.Primary_Contact__c == oldRecord.Primary_Contact__c){
            jobUpdate(openJob.Id, updates).Primary_Contact__c = record.Primary_Contact__c;
        }
        if(record.Branch_Territory__c != oldRecord.Branch_Territory__c && openJob.Branch_Territory__c == oldRecord.Branch_Territory__c){
            jobUpdate(openJob.Id, updates).Branch_Territory__c = record.Branch_Territory__c;
        }
        if(record.Project_Priority_Level__c != oldRecord.Project_Priority_Level__c && openJob.Priority_Level__c == oldRecord.Project_Priority_Level__c){
            jobUpdate(openJob.Id, updates).Priority_Level__c = record.Project_Priority_Level__c;
        }
        if(record.Service_Type__c != oldRecord.Service_Type__c && openJob.Service_Type__c == oldRecord.Service_Type__c){
            jobUpdate(openJob.Id, updates).Service_Type__c = record.Service_Type__c;
        }
    }

    // Lookups
    // Number of HVAC Units at each Property. Properties with none are left out.
    private static Map<Id, Integer> countUnits(Set<Id> propertyIds){
        Map<Id, Integer> unitCounts = new Map<Id, Integer>();

        for(AggregateResult result : [
            SELECT Customer_Property__c propertyId, COUNT(Id) unitCount
            FROM HVAC_Unit__c
            WHERE Customer_Property__c IN :propertyIds
            GROUP BY Customer_Property__c
        ]){
            unitCounts.put((Id) result.get('propertyId'), (Integer) result.get('unitCount'));
        }
        return unitCounts;
    }

    // The pending update for a Job, so both pushes land in one DML
    private static Job__c jobUpdate(Id jobId, Map<Id, SObject> updates){
        if(!updates.containsKey(jobId)){
            updates.put(jobId, new Job__c(Id = jobId));
        }
        return (Job__c) updates.get(jobId);
    }

    private static void addValidationError(Project__c record, String message, KJ_Tool_Package pkg){
        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            message,
            record
        ));
    }
}
