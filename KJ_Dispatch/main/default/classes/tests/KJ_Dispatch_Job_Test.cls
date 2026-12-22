/*
*   File: KJ_Dispatch_Job_Test.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/29/2026
*   Description: This class tests the Job object end to end: KJ_Dispatch_JobTrigger,
*                KJ_Dispatch_Job routing, and the KJ_Engine_Job automations behind it.
*                Each test runs one mixed batch through a single operation, like real data arrives.
*
*   Index:
*       Helpers
*       Routing                     receive() entry point
*       Insert                      blanks filled from Project then Account, provided values kept, validation
*       Update                      validation, status stamps
*       Last Service Date           Account stamped on insert and update, looked up again when a Job stops counting
*       Roll Up                     Account and Project status, follow-up Jobs
*       Bulk                        200-record trigger batch
*/
@isTest
public with sharing class KJ_Dispatch_Job_Test {

    //*-- Helpers ---------------------------------------------------------------------------------
    private static final Datetime START = KJ_Tool_TestDataFactory.DEFAULT_DATETIME;

    // Residential Account in Tulsa whose primary contact is set by the Contact trigger.
    private static Account insertAccountWithPrimaryContact(){
        Account record = KJ_Tool_TestDataFactory.createTestAccount(KJ_Model_Picklist.Sector.RESIDENTIAL, null, null, null);
        record.Branch_Territory__c = 'Tulsa';
        insert record;
        insert KJ_Tool_TestDataFactory.createTestContact(KJ_Model_Picklist.Sector.RESIDENTIAL, record.Id);
        return [SELECT Id, Account_Primary_Contact__c, Last_Service_Date__c FROM Account WHERE Id = :record.Id];
    }

    private static Customer_Property__c insertProperty(Id ownerAccountId){
        Customer_Property__c record = KJ_Tool_TestDataFactory.createTestCustomerProperty(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, ownerAccountId);
        insert record;
        return record;
    }

    private static Project__c insertProject(Id accountId, Id propertyId){
        Project__c record = KJ_Tool_TestDataFactory.createTestProject(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, accountId, null, null, propertyId);
        insert record;
        return record;
    }

    // Job with no contact, sector, service type or territory, so the engine's fill-in logic runs.
    private static Job__c blankJob(Id accountId, Id projectId, Id propertyId){
        Job__c record = KJ_Tool_TestDataFactory.createTestJob(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, projectId, accountId, null, propertyId);
        record.Job_Sector__c        = null;
        record.Service_Type__c      = null;
        record.Branch_Territory__c  = null;
        return record;
    }

    private static Job__c completedJob(Id accountId, Id projectId, Id propertyId, Datetime actualEnd){
        Job__c record = blankJob(accountId, projectId, propertyId);
        record.Job_Status__c   = 'Completed';
        record.Actual_Start__c = actualEnd.addHours(-2);
        record.Actual_End__c   = actualEnd;
        return record;
    }

    private static Map<Id, Job__c> requery(List<Job__c> records){
        return new Map<Id, Job__c>([
            SELECT Primary_Contact__c, Job_Sector__c, Service_Type__c, Branch_Territory__c
            FROM Job__c
            WHERE Id IN :records
        ]);
    }

    private static Job__c stamps(Id jobId){
        return [SELECT Job_Status__c, Travel_Start__c, Travel_End__c, Actual_Start__c, Actual_End__c FROM Job__c WHERE Id = :jobId];
    }

    private static String projectStatus(Id projectId){
        return [SELECT Project_Status__c FROM Project__c WHERE Id = :projectId].Project_Status__c;
    }

    private static Date lastServiceDate(Id accountId){
        return [SELECT Last_Service_Date__c FROM Account WHERE Id = :accountId].Last_Service_Date__c;
    }


    //*-- Routing ---------------------------------------------------------------------------------
    // receive() is trigger-only: a null package and a package with no trigger context are both rejected.
    @isTest
    static void receive_InvalidPackages_FailPath(){
        KJ_Tool_DataBundle bundle = KJ_Tool_DataBundle.build(
            KJ_Tool_DataEntry.build(KJ_Tool_TestDataFactory.createTestJob()).withLabel('Job')
        );

        KJ_Tool_Package nullPkg      = KJ_Dispatch_Job.receive(null);
        KJ_Tool_Package noContextPkg = KJ_Dispatch_Job.receive(KJ_Tool_Package.build(bundle));

        Assert.isNotNull(nullPkg, 'A null package should be replaced, not returned as null');
        Assert.isFalse(nullPkg.result.isSuccess, 'A null package should fail');
        Assert.areEqual(KJ_Tool_Exception.Code.INVALID_CONTEXT, nullPkg.result.exceptions[0].code, 'A null package should report INVALID_CONTEXT');

        Assert.isFalse(noContextPkg.result.isSuccess, 'A package with no trigger context should fail');
        Assert.areEqual(KJ_Tool_Exception.Code.INVALID_CONTEXT, noContextPkg.result.exceptions[0].code, 'A package with no trigger context should report INVALID_CONTEXT');
    }

    // build() returns null outside a trigger, so the no-arg constructor is the only fixture. Every
    // flag is false, so no engine method fires -- this asserts route() handles it cleanly.
    @isTest
    static void receive_EmptyTriggerContext_HappyPath(){
        KJ_Tool_Package pkg = KJ_Dispatch_Job.receive(
            KJ_Tool_Package.build().withTriggerContext(new KJ_Tool_TriggerContext())
        );

        Assert.isTrue(pkg.result.isSuccess, 'An empty trigger context should route without failing');
        Assert.isTrue(pkg.result.exceptions.isEmpty(), 'An empty trigger context should raise no exceptions');
    }


    //*-- Insert ----------------------------------------------------------------------------------
    // Contact, sector, service type and territory are blank. A fully filled Project wins; when the
    // Project is blank too, the Account fills in (service type has no Account fallback).
    @isTest
    static void insert_FillsBlanks_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);

        Contact projectContact = KJ_Tool_TestDataFactory.createTestContact(KJ_Model_Picklist.Sector.COMMERCIAL, parent.Id);
        insert projectContact;
        Project__c filledProject = KJ_Tool_TestDataFactory.createTestProject(KJ_Model_Picklist.Sector.COMMERCIAL, parent.Id, projectContact.Id, null, property.Id);
        filledProject.Service_Type__c     = 'Install';
        filledProject.Branch_Territory__c = 'NWA';
        insert filledProject;

        // Blanked after insert, since the Project trigger fills these on insert
        Project__c blankProject = insertProject(parent.Id, property.Id);
        update new Project__c(Id = blankProject.Id, Primary_Contact__c = null, Sector__c = null, Service_Type__c = null, Branch_Territory__c = null);

        Job__c fromProject = blankJob(parent.Id, filledProject.Id, property.Id);
        Job__c fromAccount = blankJob(parent.Id, blankProject.Id, property.Id);
        List<Job__c> records = new List<Job__c>{ fromProject, fromAccount };

        Test.startTest();
        insert records;
        Test.stopTest();

        Map<Id, Job__c> found = requery(records);
        Job__c foundFromProject = found.get(fromProject.Id);
        Assert.areEqual(projectContact.Id, foundFromProject.Primary_Contact__c, 'A blank contact should copy from the Project first');
        Assert.areEqual('Commercial', foundFromProject.Job_Sector__c,           'A blank sector should copy from the Project first');
        Assert.areEqual('Install',    foundFromProject.Service_Type__c,         'A blank service type should copy from the Project');
        Assert.areEqual('NWA',        foundFromProject.Branch_Territory__c,     'A blank territory should copy from the Project first');

        Job__c foundFromAccount = found.get(fromAccount.Id);
        Assert.areEqual(parent.Account_Primary_Contact__c, foundFromAccount.Primary_Contact__c, 'With no Project contact, the Account primary contact should fill in');
        Assert.areEqual('Residential', foundFromAccount.Job_Sector__c,       'With no Project sector, the Account sector should fill in');
        Assert.isNull(foundFromAccount.Service_Type__c,                       'Service type has no Account fallback, so it should stay blank');
        Assert.areEqual('Tulsa',       foundFromAccount.Branch_Territory__c, 'With no Project territory, the Account territory should fill in');
    }

    // Every field the engine fills is already set, so nothing is overwritten by the Project or Account.
    @isTest
    static void insert_KeepsProvidedValues_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);

        Contact jobContact = KJ_Tool_TestDataFactory.createTestContact(KJ_Model_Picklist.Sector.RESIDENTIAL, parent.Id);
        insert jobContact;
        Job__c record = blankJob(parent.Id, project.Id, property.Id);
        record.Primary_Contact__c  = jobContact.Id;
        record.Job_Sector__c       = 'Other';
        record.Service_Type__c     = 'Diagnostic';
        record.Branch_Territory__c = 'NWA';

        Test.startTest();
        insert record;
        Test.stopTest();

        Job__c found = requery(new List<Job__c>{ record }).get(record.Id);
        Assert.areEqual(jobContact.Id, found.Primary_Contact__c,  'A provided contact should be kept');
        Assert.areEqual('Other',       found.Job_Sector__c,       'A provided sector should be kept');
        Assert.areEqual('Diagnostic',  found.Service_Type__c,     'A provided service type should be kept');
        Assert.areEqual('NWA',         found.Branch_Territory__c, 'A provided territory should be kept');
    }

    // One partial-success insert: each required parent and each time window is broken on its own record,
    // and only the valid Job goes through.
    @isTest
    static void insert_Validation_MixedPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);

        // With two Properties on the Account and none on the Project, there's nothing to fill a blank one from
        Customer_Property__c secondProperty = KJ_Tool_TestDataFactory.createTestCustomerProperty(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, parent.Id);
        secondProperty.Property_Address__Street__s = '456 Second St';
        insert secondProperty;
        Project__c noPropertyProject = insertProject(parent.Id, null);

        Job__c noAccount  = blankJob(null,      null,       property.Id);
        Job__c noProject  = blankJob(parent.Id, null,       property.Id);
        Job__c noProperty = blankJob(parent.Id, noPropertyProject.Id, null);
        Job__c badSchedule = blankJob(parent.Id, project.Id, property.Id);
        badSchedule.Scheduled_End__c = badSchedule.Scheduled_Start__c;
        Job__c badActual = blankJob(parent.Id, project.Id, property.Id);
        badActual.Actual_End__c = badActual.Actual_Start__c.addMinutes(-30);
        Job__c badTravel = blankJob(parent.Id, project.Id, property.Id);
        badTravel.Travel_End__c = badTravel.Travel_Start__c;
        Job__c valid = blankJob(parent.Id, project.Id, property.Id);

        Test.startTest();
        List<Database.SaveResult> results = Database.insert(
            new List<Job__c>{ noAccount, noProject, noProperty, badSchedule, badActual, badTravel, valid },
            false
        );
        Test.stopTest();

        List<String> expectedErrors = new List<String>{
            'No Parent Account. Parent Account required.',
            'No Parent Project. Parent Project required.',
            'No Customer Property. Customer Property required.',
            'Scheduled end is before (or the same as) scheduled start.',
            'Actual end is before (or the same as) actual start.',
            'Travel end is before (or the same as) Travel start.'
        };
        for(Integer i = 0; i < expectedErrors.size(); i++){
            Assert.isFalse(results[i].isSuccess(), 'Record ' + i + ' should be blocked: ' + expectedErrors[i]);
            Assert.areEqual(expectedErrors[i], results[i].getErrors()[0].getMessage(), 'Record ' + i + ' should report its own validation error');
        }
        Assert.isTrue(results[6].isSuccess(), 'A Job with every parent and valid time windows should insert');
    }


    // A Job with only a Project gets everything else from it. A call back is a follow-up, and a maintenance Job at
    // a Property with a unit on a current Membership is a Kinty Club Appointment.
    @isTest
    static void insert_FillsFromProjectOnly_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        Membership__c membership = KJ_Tool_TestDataFactory.createTestMembership(parent.Id);
        membership.Membership_Start_Date__c      = System.today();
        membership.Membership_Expiration_Date__c = System.today().addYears(1);
        insert membership;
        insert KJ_Tool_TestDataFactory.createTest_HVAC_Unit(membership.Id, property.Id);

        Job__c repair      = new Job__c(Parent_Project__c = project.Id, Job_Status__c = 'Needs Scheduling', Call_Back_Appointment__c = true);
        Job__c maintenance = new Job__c(Parent_Project__c = project.Id, Job_Status__c = 'Needs Scheduling', Service_Type__c = 'Maintenance', Scheduled_Start__c = System.now().addDays(1));

        Test.startTest();
        insert new List<Job__c>{ repair, maintenance };
        Test.stopTest();

        Map<Id, Job__c> found = new Map<Id, Job__c>([
            SELECT Parent_Account__c, Customer_Property__c, Priority_Level__c, Office_Notes__c, Field_Notes__c,
                Job_Status__c, Follow_up_Visit__c, Kinty_Club_Appointment__c
            FROM Job__c
        ]);
        Job__c foundRepair      = found.get(repair.Id);
        Job__c foundMaintenance = found.get(maintenance.Id);
        Assert.areEqual(parent.Id,   foundRepair.Parent_Account__c,    'A blank Account should fill from the Project');
        Assert.areEqual(property.Id, foundRepair.Customer_Property__c, 'A blank Property should fill from the Project');
        Assert.areEqual('Medium',    foundRepair.Priority_Level__c,    'A blank priority should fill from the Project');
        Assert.areEqual(project.Job_Notes__c, foundRepair.Office_Notes__c, 'Blank Office Notes should fill from the Project Job Notes');
        Assert.areEqual(project.Job_Notes__c, foundRepair.Field_Notes__c,  'Blank Field Notes should fill from the Project Job Notes');
        Assert.areEqual('Needs Scheduling', foundRepair.Job_Status__c, 'A Job with no scheduled start should stay in Needs Scheduling');
        Assert.isTrue(foundRepair.Follow_up_Visit__c, 'A call back should be flagged as a follow-up visit');
        Assert.isFalse(foundRepair.Kinty_Club_Appointment__c, 'Only maintenance Jobs should be flagged as Kinty Club');
        Assert.areEqual('Scheduled', foundMaintenance.Job_Status__c, 'A Job with a scheduled start should be Scheduled');
        Assert.isTrue(foundMaintenance.Kinty_Club_Appointment__c, 'Maintenance at a Property with a current Membership should be flagged as Kinty Club');
    }


    //*-- Update ----------------------------------------------------------------------------------
    // One partial-success update: clearing a parent and backward times are blocked, an ordinary edit goes through.
    @isTest
    static void update_Validation_MixedPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        Job__c cleared   = blankJob(parent.Id, project.Id, property.Id);
        Job__c backward  = blankJob(parent.Id, project.Id, property.Id);
        Job__c notesOnly = blankJob(parent.Id, project.Id, property.Id);
        insert new List<Job__c>{ cleared, backward, notesOnly };

        Test.startTest();
        List<Database.SaveResult> results = Database.update(new List<Job__c>{
            new Job__c(Id = cleared.Id, Customer_Property__c = null),
            new Job__c(Id = backward.Id, Scheduled_End__c = START.addHours(-1)),
            new Job__c(Id = notesOnly.Id, Field_Notes__c = 'Edited.')
        }, false);
        Test.stopTest();

        Assert.areEqual('No Customer Property. Customer Property required.', results[0].getErrors()[0].getMessage(), 'Clearing the Property should be blocked');
        Assert.areEqual('Scheduled end is before (or the same as) scheduled start.', results[1].getErrors()[0].getMessage(), 'A backward schedule should be blocked');
        Assert.isTrue(results[2].isSuccess(), 'An ordinary edit should save');
    }

    // A Job is stamped as it moves through its day: scheduled, on the way, in progress, completed.
    @isTest
    static void update_StatusStamps_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        Job__c record = new Job__c(Parent_Project__c = project.Id, Job_Status__c = 'Needs Scheduling');
        insert record;

        Test.startTest();
        update new Job__c(Id = record.Id, Scheduled_Start__c = System.now().addHours(1));
        String afterScheduling = stamps(record.Id).Job_Status__c;
        update new Job__c(Id = record.Id, Job_Status__c = 'On The Way');
        Datetime travelStart = stamps(record.Id).Travel_Start__c;
        update new Job__c(Id = record.Id, Travel_Start__c = System.now().addMinutes(-30));
        update new Job__c(Id = record.Id, Job_Status__c = 'In Progress');
        Job__c inProgress = stamps(record.Id);
        update new Job__c(Id = record.Id, Actual_Start__c = System.now().addMinutes(-20));
        update new Job__c(Id = record.Id, Job_Status__c = 'Completed');
        Job__c completed = stamps(record.Id);
        Test.stopTest();

        Assert.areEqual('Scheduled', afterScheduling, 'Setting a scheduled start should move the Job to Scheduled');
        Assert.isNotNull(travelStart, 'On The Way should stamp the travel start');
        Assert.isNotNull(inProgress.Travel_End__c, 'In Progress should end the travel');
        Assert.isNotNull(inProgress.Actual_Start__c, 'In Progress should stamp the actual start');
        Assert.isNull(inProgress.Actual_End__c, 'In Progress should not stamp the actual end');
        Assert.isNotNull(completed.Actual_End__c, 'Completed should stamp the actual end');
        Assert.areEqual(completed.Actual_End__c.date(), lastServiceDate(parent.Id), 'The stamped end should set the Account last service date');
    }


    //*-- Last Service Date -----------------------------------------------------------------------
    // Completed Jobs stamp the Account with their actual end date, only ever moving it later: on insert
    // (latest in the batch wins, whatever the order) and on update to Completed.
    @isTest
    static void markLastServiceDate_InsertAndUpdate_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);

        Job__c march    = completedJob(parent.Id, project.Id, property.Id, Datetime.newInstance(2026, 3, 1, 12, 0, 0));
        Job__c february = completedJob(parent.Id, project.Id, property.Id, Datetime.newInstance(2026, 2, 1, 12, 0, 0));
        Job__c open     = blankJob(parent.Id, project.Id, property.Id);

        Test.startTest();
        insert new List<Job__c>{ march, february, open };
        Date afterInsert = lastServiceDate(parent.Id);

        update new Job__c(
            Id              = open.Id,
            Job_Status__c   = 'Completed',
            Actual_Start__c = Datetime.newInstance(2026, 4, 1, 10, 0, 0),
            Actual_End__c   = Datetime.newInstance(2026, 4, 1, 12, 0, 0)
        );
        Date afterUpdate = lastServiceDate(parent.Id);

        update new Job__c(Id = february.Id, Field_Notes__c = 'Edited after completion.');
        Date afterOlderEdit = lastServiceDate(parent.Id);
        Test.stopTest();

        Assert.isNull(parent.Last_Service_Date__c, 'The Account should start with no last service date');
        Assert.areEqual(Date.newInstance(2026, 3, 1), afterInsert, 'The latest completed Job in the insert batch should set the date');
        Assert.areEqual(Date.newInstance(2026, 4, 1), afterUpdate, 'A Job updated to Completed with a later end should move the date');
        Assert.areEqual(Date.newInstance(2026, 4, 1), afterOlderEdit, 'Editing an older completed Job should not move the date back');
    }


    // The date is looked up again when the Job that set it is corrected, reopened or deleted, and comes back on
    // undelete. A date no Job set is left alone.
    @isTest
    static void recalculateLastServiceDate_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        Job__c march    = completedJob(parent.Id, project.Id, property.Id, Datetime.newInstance(2026, 3, 1, 12, 0, 0));
        Job__c february = completedJob(parent.Id, project.Id, property.Id, Datetime.newInstance(2026, 2, 10, 12, 0, 0));
        insert new List<Job__c>{ march, february };

        Test.startTest();
        update new Job__c(Id = march.Id, Actual_Start__c = Datetime.newInstance(2026, 2, 20, 8, 0, 0), Actual_End__c = Datetime.newInstance(2026, 2, 20, 12, 0, 0));
        Date afterCorrection = lastServiceDate(parent.Id);
        update new Job__c(Id = march.Id, Job_Status__c = 'Pending');
        Date afterReopen = lastServiceDate(parent.Id);
        delete february;
        Date afterDelete = lastServiceDate(parent.Id);
        undelete february;
        Date afterUndelete = lastServiceDate(parent.Id);
        update new Account(Id = parent.Id, Last_Service_Date__c = Date.newInstance(2026, 6, 1));
        delete february;
        Date afterOutsideDate = lastServiceDate(parent.Id);
        Test.stopTest();

        Assert.areEqual(Date.newInstance(2026, 2, 20), afterCorrection,  'An earlier actual end should move the date back');
        Assert.areEqual(Date.newInstance(2026, 2, 10), afterReopen,      'Reopening the latest Job should fall back to the next one');
        Assert.isNull(afterDelete,                                       'With no Completed Job left, the date should clear');
        Assert.areEqual(Date.newInstance(2026, 2, 10), afterUndelete,    'Undeleting a Completed Job should bring its date back');
        Assert.areEqual(Date.newInstance(2026, 6, 1),  afterOutsideDate, 'A date no Job set should be left alone');
    }


    //*-- Roll Up ---------------------------------------------------------------------------------
    // Completing a Job makes a Lead and a Lost Account Current Customers. Editing one that was already
    // Completed changes nothing.
    @isTest
    static void promoteAccounts_LeadAndLost_HappyPath(){
        Account lead     = KJ_Tool_TestDataFactory.createTestAccount();
        Account lost     = KJ_Tool_TestDataFactory.createTestAccount();
        lost.Account_Status__c = 'Lost';
        Account imported = KJ_Tool_TestDataFactory.createTestAccount();
        List<Account> accounts = new List<Account>{ lead, lost, imported };
        insert accounts;
        List<Customer_Property__c> properties = new List<Customer_Property__c>();
        for(Account parent : accounts){
            properties.add(KJ_Tool_TestDataFactory.createTestCustomerProperty(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, parent.Id));
        }
        insert properties;
        List<Project__c> projects = new List<Project__c>();
        for(Integer i = 0; i < accounts.size(); i++){
            projects.add(KJ_Tool_TestDataFactory.createTestProject(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, accounts[i].Id, null, null, properties[i].Id));
        }
        insert projects;
        Job__c leadJob     = new Job__c(Parent_Project__c = projects[0].Id, Job_Status__c = 'In Progress');
        Job__c lostJob     = new Job__c(Parent_Project__c = projects[1].Id, Job_Status__c = 'In Progress');
        Job__c importedJob = completedJob(imported.Id, projects[2].Id, properties[2].Id, START);
        insert new List<Job__c>{ leadJob, lostJob, importedJob };

        Test.startTest();
        update new List<Job__c>{
            new Job__c(Id = leadJob.Id, Job_Status__c = 'Completed'),
            new Job__c(Id = lostJob.Id, Job_Status__c = 'Completed'),
            new Job__c(Id = importedJob.Id, Actual_End__c = START.addHours(1))
        };
        Test.stopTest();

        Map<Id, Account> found = new Map<Id, Account>([SELECT Account_Status__c, Customer_Since__c FROM Account WHERE Id IN :accounts]);
        Assert.areEqual('Current Customer', found.get(lead.Id).Account_Status__c, 'A Lead with a Completed Job should become a Current Customer');
        Assert.areEqual('Current Customer', found.get(lost.Id).Account_Status__c, 'A Lost Account with a Completed Job should become a Current Customer');
        Assert.isNotNull(found.get(lead.Id).Customer_Since__c, 'Becoming a Current Customer should stamp Customer Since');
        Assert.areEqual('Lead', found.get(imported.Id).Account_Status__c, 'Editing an already Completed Job should not change the Account');
    }

    // Work starting puts a waiting Project In Progress. Finishing every Job doesn't complete it, and a
    // Project that's already closed isn't reopened.
    @isTest
    static void evaluateProjectStatus_FromJobs_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c waiting = insertProject(parent.Id, property.Id);
        Project__c closed  = insertProject(parent.Id, property.Id);
        update new Project__c(Id = closed.Id, Project_Status__c = 'Completed');
        Job__c first     = new Job__c(Parent_Project__c = waiting.Id, Job_Status__c = 'Needs Scheduling');
        Job__c closedJob = new Job__c(Parent_Project__c = closed.Id, Job_Status__c = 'In Progress');

        Test.startTest();
        insert new List<Job__c>{ first, closedJob };
        String beforeWork = projectStatus(waiting.Id);
        update new Job__c(Id = first.Id, Job_Status__c = 'In Progress');
        String afterStart = projectStatus(waiting.Id);
        update new Job__c(Id = first.Id, Job_Status__c = 'Completed');
        String afterFinish = projectStatus(waiting.Id);
        Test.stopTest();

        Assert.areEqual('New',         beforeWork,  'An unscheduled Job should not start the Project');
        Assert.areEqual('In Progress', afterStart,  'A Job In Progress should start the Project');
        Assert.areEqual('In Progress', afterFinish, 'Finishing the Jobs should not complete the Project');
        Assert.areEqual('Completed',   projectStatus(closed.Id), 'A closed Project should not reopen');
    }

    // Completing two Jobs with a follow-up required creates one follow-up on the Project, and completing
    // a third adds no second one while it's open.
    @isTest
    static void createFollowUpJobs_OnePerProject_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        List<Job__c> records = new List<Job__c>();
        for(Integer i = 0; i < 3; i++){
            records.add(new Job__c(Parent_Project__c = project.Id, Job_Status__c = 'In Progress', Follow_up_Visit_Required__c = true, Service_Type__c = 'Repair'));
        }
        insert records;

        Test.startTest();
        update new List<Job__c>{
            new Job__c(Id = records[0].Id, Job_Status__c = 'Completed'),
            new Job__c(Id = records[1].Id, Job_Status__c = 'Completed')
        };
        update new Job__c(Id = records[2].Id, Job_Status__c = 'Completed');
        Test.stopTest();

        List<Job__c> followUps = [
            SELECT Parent_Account__c, Parent_Project__c, Customer_Property__c, Service_Type__c, Job_Status__c, Follow_up_Visit_Required__c
            FROM Job__c
            WHERE Follow_up_Visit__c = true
        ];
        Assert.areEqual(1, followUps.size(), 'The Project should get one open follow-up Job');
        Assert.areEqual('Needs Scheduling', followUps[0].Job_Status__c, 'The follow-up should be ready to schedule');
        Assert.areEqual(project.Id,  followUps[0].Parent_Project__c,    'The follow-up should stay on the Project');
        Assert.areEqual(parent.Id,   followUps[0].Parent_Account__c,    'The follow-up should keep the Account');
        Assert.areEqual(property.Id, followUps[0].Customer_Property__c, 'The follow-up should keep the Property');
        Assert.isFalse(followUps[0].Follow_up_Visit_Required__c,        'The follow-up should not ask for another one');
    }


    //*-- Bulk ------------------------------------------------------------------------------------
    // A full 200-record trigger batch through insert, update, delete and undelete stays inside governor limits.
    @isTest
    static void jobTrigger_BulkBatch_HappyPath(){
        Account parent = insertAccountWithPrimaryContact();
        Customer_Property__c property = insertProperty(parent.Id);
        Project__c project = insertProject(parent.Id, property.Id);
        List<Job__c> records = new List<Job__c>();
        for(Integer i = 0; i < 200; i++){
            records.add(blankJob(parent.Id, project.Id, property.Id));
        }

        Test.startTest();
        insert records;
        List<Job__c> changes = new List<Job__c>();
        for(Job__c record : records){
            changes.add(new Job__c(Id = record.Id, Job_Status__c = 'Completed'));
        }
        update changes;
        delete records;
        Integer countAfterDelete = [SELECT COUNT() FROM Job__c WHERE Id IN :records];
        undelete records;
        Test.stopTest();

        Assert.areEqual(0, countAfterDelete, 'All 200 Jobs should have deleted');
        Assert.areEqual(200, [SELECT COUNT() FROM Job__c WHERE Id IN :records], 'All 200 Jobs should have undeleted');
        Assert.areEqual(START.addHours(2).date(), lastServiceDate(parent.Id), 'Completing the batch should stamp the Account last service date');
    }
}
