/*
*   File: KJ_Dispatch_Contact_Test.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/29/2026
*   Description: This class tests the Contact object end to end: KJ_Dispatch_ContactTrigger,
*                KJ_Dispatch_Contact routing, and the KJ_Engine_Contact automations behind it.
*                Each test runs one mixed batch through a single operation, like real data arrives.
*
*   Index:
*       Helpers
*       Routing                     receive() entry point
*       Insert                      blanks filled, provided values kept, contact method validation
*       Update                      contact method validation
*       Delete                      related record guard, Salesforce merge losers
*       Primary Contact             handed off when the primary is archived, moved or deleted
*       FieldPulse Merge            Merged_Customer_Id__c: archive losers
*       Archive                     archive() entry point
*       Bulk                        200-record trigger batch
*/
@isTest
public with sharing class KJ_Dispatch_Contact_Test {

    //*-- Helpers ---------------------------------------------------------------------------------
    private static Account insertAccount(KJ_Model_Picklist.Sector sector){
        Account record = KJ_Tool_TestDataFactory.createTestAccount(sector, null, null, null);
        insert record;
        return record;
    }

    // Contact with only the given contact methods, no preference and no sector, so the engine's fill-in logic runs.
    private static Contact contactWith(Id accountId, String phone, String email, String mailingStreet){
        Contact record = KJ_Tool_TestDataFactory.createTestContact(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, accountId);
        record.Phone                        = phone;
        record.Email                        = email;
        record.MailingStreet                = mailingStreet;
        record.Contact_Method_Preference__c = null;
        record.Contact_Sector__c            = null;
        return record;
    }

    private static Map<Id, Contact> requery(List<Contact> records){
        return new Map<Id, Contact>([
            SELECT Contact_Method_Preference__c, Contact_Sector__c, Record_Origin__c, Origin_Created_Date__c, Origin_Record_Id__c,
                Archived__c, DoNotCall, LastName
            FROM Contact
            WHERE Id IN :records
        ]);
    }

    private static Id primaryContactId(Id accountId){
        return [SELECT Account_Primary_Contact__c FROM Account WHERE Id = :accountId].Account_Primary_Contact__c;
    }

    // Project with the given primary contact
    private static Project__c insertProject(Id accountId, Id contactId){
        Customer_Property__c property = KJ_Tool_TestDataFactory.createTestCustomerProperty(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, accountId);
        insert property;
        Project__c record = KJ_Tool_TestDataFactory.createTestProject(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, accountId, contactId, null, property.Id);
        insert record;
        return record;
    }


    //*-- Routing ---------------------------------------------------------------------------------
    // receive() is trigger-only: a null package and a package with no trigger context are both rejected.
    @isTest
    static void receive_InvalidPackages_FailPath(){
        KJ_Tool_DataBundle bundle = KJ_Tool_DataBundle.build(
            KJ_Tool_DataEntry.build(KJ_Model_Contact.build(KJ_Tool_TestDataFactory.createTestContact())).withLabel('Contact')
        );

        KJ_Tool_Package nullPkg      = KJ_Dispatch_Contact.receive(null);
        KJ_Tool_Package noContextPkg = KJ_Dispatch_Contact.receive(KJ_Tool_Package.build(bundle));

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
        KJ_Tool_Package pkg = KJ_Dispatch_Contact.receive(
            KJ_Tool_Package.build().withTriggerContext(new KJ_Tool_TriggerContext())
        );

        Assert.isTrue(pkg.result.isSuccess, 'An empty trigger context should route without failing');
        Assert.isTrue(pkg.result.exceptions.isEmpty(), 'An empty trigger context should raise no exceptions');
    }


    //*-- Insert ----------------------------------------------------------------------------------
    // Contact method preference, sector and the Account's primary contact are all blank and get filled.
    @isTest
    static void insert_FillsBlanks_HappyPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact phoneOnly = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact emailOnly = contactWith(parent.Id, null, KJ_Tool_TestDataFactory.DEFAULT_EMAIL, null);
        Contact both      = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, KJ_Tool_TestDataFactory.DEFAULT_EMAIL, null);
        List<Contact> records = new List<Contact>{ phoneOnly, emailOnly, both };

        Test.startTest();
        insert records;
        Test.stopTest();

        Map<Id, Contact> found = requery(records);
        Assert.areEqual('Phone', found.get(phoneOnly.Id).Contact_Method_Preference__c, 'A phone-only Contact should default to the Phone preference');
        Assert.areEqual('Email', found.get(emailOnly.Id).Contact_Method_Preference__c, 'An email-only Contact should default to the Email preference');
        Assert.isNull(found.get(both.Id).Contact_Method_Preference__c, 'A Contact with both phone and email should be left for the user to choose');

        for(Contact record : found.values()){
            Assert.areEqual('Residential', record.Contact_Sector__c, 'A blank sector should copy from the parent Account');
            Assert.areEqual('KJHC Salesforce V2', record.Record_Origin__c, 'A blank Record Origin should default to KJHC Salesforce V2');
            Assert.areEqual(System.today(), record.Origin_Created_Date__c, 'A blank Origin Created Date should default to today');
            Assert.areEqual(String.valueOf(record.Id), record.Origin_Record_Id__c, 'A blank Origin Record Id should default to the Salesforce Id');
        }

        Account foundParent = [SELECT Account_Primary_Contact__c FROM Account WHERE Id = :parent.Id];
        Assert.areEqual(phoneOnly.Id, foundParent.Account_Primary_Contact__c, 'The first Contact in the batch should become the Account primary contact');
    }

    // Every field the engine fills is already set, so nothing is overwritten.
    @isTest
    static void insert_KeepsProvidedValues_HappyPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact existingPrimary = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insert existingPrimary;

        Contact record = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        record.Contact_Method_Preference__c = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.ContactMethod.EMAIL);
        record.Contact_Sector__c            = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.Sector.COMMERCIAL);
        record.Record_Origin__c             = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.RecordOrigin.FIELDPULSE);
        record.Origin_Created_Date__c       = KJ_Tool_TestDataFactory.DEFAULT_DATE;
        record.Origin_Record_Id__c          = 'FP-C-1001';

        Test.startTest();
        insert record;
        Test.stopTest();

        Contact found = requery(new List<Contact>{ record }).get(record.Id);
        Assert.areEqual('FieldPulse', found.Record_Origin__c, 'A provided Record Origin should be kept');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_DATE, found.Origin_Created_Date__c, 'A provided Origin Created Date should be kept');
        Assert.areEqual('FP-C-1001', found.Origin_Record_Id__c, 'A provided Origin Record Id should be kept');
        Assert.areEqual('Email', found.Contact_Method_Preference__c, 'A provided preference should be kept even when only a phone is on file');
        Assert.areEqual('Commercial', found.Contact_Sector__c, 'A provided sector should not be replaced by the Account sector');

        Account foundParent = [SELECT Account_Primary_Contact__c FROM Account WHERE Id = :parent.Id];
        Assert.areEqual(existingPrimary.Id, foundParent.Account_Primary_Contact__c, 'An existing Account primary contact should not be replaced');
    }

    // One partial-success insert: the Contact with no phone, email or mailing street is blocked, the other goes through.
    @isTest
    static void insert_ContactMethodValidation_MixedPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact noMethods  = contactWith(parent.Id, null, null, null);
        Contact mailOnly   = contactWith(parent.Id, null, null, KJ_Tool_TestDataFactory.DEFAULT_STREET);

        Test.startTest();
        List<Database.SaveResult> results = Database.insert(new List<Contact>{ noMethods, mailOnly }, false);
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'A Contact with no phone, email or mailing street should be blocked');
        Assert.areEqual(
            'Contact does not have any of the following contact methods: Phone, Email, Mailing Address',
            results[0].getErrors()[0].getMessage(),
            'The blocked insert should list the missing contact methods'
        );
        Assert.isTrue(results[1].isSuccess(), 'A mailing street alone should satisfy the contact method rule');
        Assert.isNull(requery(new List<Contact>{ mailOnly }).get(mailOnly.Id).Contact_Method_Preference__c, 'A mail-only Contact should get no phone/email preference');
    }


    //*-- Update ----------------------------------------------------------------------------------
    // One partial-success update: clearing every contact method is blocked; clearing one of two, or an
    // edit that leaves the contact methods alone, goes through.
    @isTest
    static void update_ContactMethodValidation_MixedPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact clearsAll = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact clearsOne = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, KJ_Tool_TestDataFactory.DEFAULT_EMAIL, null);
        Contact notesOnly = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insert new List<Contact>{ clearsAll, clearsOne, notesOnly };

        Test.startTest();
        List<Database.SaveResult> results = Database.update(new List<Contact>{
            new Contact(Id = clearsAll.Id, Phone = null),
            new Contact(Id = clearsOne.Id, Phone = null),
            new Contact(Id = notesOnly.Id, Contact_Notes__c = 'Methods untouched.')
        }, false);
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'Clearing the only contact method should be blocked');
        Assert.areEqual(
            'Contact does not have any of the following contact methods: Phone, Email, Mailing Address',
            results[0].getErrors()[0].getMessage(),
            'The blocked update should list the missing contact methods'
        );
        Assert.isTrue(results[1].isSuccess(), 'Clearing one of two contact methods should go through');
        Assert.isTrue(results[2].isSuccess(), 'An edit that leaves the contact methods alone should go through');
    }


    //*-- Delete ----------------------------------------------------------------------------------
    // One partial-success delete: the Contact on a Project is blocked, the other goes through.
    @isTest
    static void delete_RelatedRecordGuard_MixedPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact withProject = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact standalone  = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insert new List<Contact>{ withProject, standalone };
        Project__c project = insertProject(parent.Id, withProject.Id);

        Test.startTest();
        List<Database.DeleteResult> results = Database.delete(new List<Contact>{ withProject, standalone }, false);
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'A Contact on a Project should not be deletable');
        Assert.areEqual(
            'This Contact has related records. Archive it instead of deleting it.',
            results[0].getErrors()[0].getMessage(),
            'The blocked delete should tell the user to archive instead'
        );
        Assert.isTrue(results[1].isSuccess(), 'A Contact with no related records should delete');
        Assert.areEqual(withProject.Id, [SELECT Primary_Contact__c FROM Project__c WHERE Id = :project.Id].Primary_Contact__c, 'The blocked delete should keep the Project\'s contact');
    }

    // A merge deletes the losing Contact after moving its children to the master, so the guard lets it through.
    @isTest
    static void merge_LoserWithRelatedRecords_HappyPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact master = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact loser  = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insert new List<Contact>{ master, loser };
        Project__c project = insertProject(parent.Id, loser.Id);

        Test.startTest();
        // The master is passed with only its Id: merge saves its fields, and the in-memory copy lacks what the engine filled
        Database.MergeResult result = Database.merge(new Contact(Id = master.Id), loser.Id, false);
        Test.stopTest();

        Assert.isTrue(result.isSuccess(), 'A merge loser with related records should be deletable: ' + result.getErrors());
        Assert.areEqual(master.Id, [SELECT Primary_Contact__c FROM Project__c WHERE Id = :project.Id].Primary_Contact__c, 'The loser\'s Project should move to the master');
        Assert.areEqual(0, [SELECT COUNT() FROM Contact WHERE Id = :loser.Id], 'The loser should be deleted');
    }


    //*-- Primary Contact -------------------------------------------------------------------------
    // The Account's primary contact goes to the oldest active Contact left when the primary is archived,
    // moved to another Account, or deleted. The last one standing stays primary even when archived.
    @isTest
    static void primaryContact_HandedOffWhenItLeaves_HappyPath(){
        Account parent = KJ_Tool_TestDataFactory.createTestAccount();
        Account other  = KJ_Tool_TestDataFactory.createTestAccount();
        insert new List<Account>{ parent, other };
        Contact first  = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact second = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact third  = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact fourth = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insert new List<Contact>{ first, second, third, fourth };

        Test.startTest();
        update new Contact(Id = third.Id, Archived__c = true);
        Id afterOtherArchived = primaryContactId(parent.Id);
        update new Contact(Id = first.Id, Archived__c = true);
        Id afterArchive = primaryContactId(parent.Id);
        update new Contact(Id = second.Id, AccountId = other.Id);
        Id afterMove = primaryContactId(parent.Id);
        update new Contact(Id = fourth.Id, Archived__c = true);
        Id afterLastArchived = primaryContactId(parent.Id);
        update new Contact(Id = third.Id, Archived__c = false);
        delete new Contact(Id = fourth.Id);
        Id afterDelete = primaryContactId(parent.Id);
        Test.stopTest();

        Assert.areEqual(first.Id,  afterOtherArchived, 'Archiving a Contact that isn\'t primary should change nothing');
        Assert.areEqual(second.Id, afterArchive,       'Archiving the primary should hand off to the oldest active Contact');
        Assert.areEqual(fourth.Id, afterMove,          'Moving the primary should hand off, skipping archived Contacts');
        Assert.areEqual(fourth.Id, afterLastArchived,  'With no active Contact left, the archived one should stay primary');
        Assert.areEqual(third.Id,  afterDelete,        'Deleting the primary should hand off to the active Contact left');
    }


    //*-- FieldPulse Merge ------------------------------------------------------------------------
    // FieldPulse merged a customer into FP-KEEP, and the sync sets Merged_Customer_Id__c on its Contact,
    // either on insert or on a later update. Both losers are archived; the survivor is left as it was.
    @isTest
    static void merge_FieldPulseMergeArchivesLoser_HappyPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        Contact survivor      = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact updatedLoser  = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        Contact insertedLoser = contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null);
        insertedLoser.Merged_Customer_Id__c = 'FP-KEEP';
        insert new List<Contact>{ survivor, updatedLoser };

        Test.startTest();
        insert insertedLoser;
        update new Contact(Id = updatedLoser.Id, Merged_Customer_Id__c = 'FP-KEEP');
        Test.stopTest();

        Map<Id, Contact> found = requery(new List<Contact>{ survivor, updatedLoser, insertedLoser });
        Assert.isTrue(found.get(insertedLoser.Id).Archived__c, 'A Contact inserted as a FieldPulse merge loser should be archived');
        Assert.isTrue(found.get(updatedLoser.Id).Archived__c, 'A Contact whose customer lost a FieldPulse merge should be archived');
        Assert.isFalse(found.get(survivor.Id).Archived__c, 'The survivor should not be archived');
    }


    //*-- Archive ---------------------------------------------------------------------------------
    // Null package, empty bundle and a non-Contact entry are rejected; a real Contact entry is archived
    // with the rest of the record untouched, opt-outs included.
    @isTest
    static void archive_HappyAndFailPaths(){
        Contact record = KJ_Tool_TestDataFactory.createTestContact();
        record.DoNotCall = true;
        insert record;
        KJ_Tool_DataBundle bundle = KJ_Tool_DataBundle.build(
            KJ_Tool_DataEntry.build(KJ_Model_Contact.build(new Contact(Id = record.Id))).withLabel('Contact')
        );
        KJ_Tool_DataBundle wrongTypeBundle = KJ_Tool_DataBundle.build(
            KJ_Tool_DataEntry.build('Not a Contact model').withLabel('Contact')
        );

        Test.startTest();
        KJ_Tool_Package nullPkg      = KJ_Dispatch_Contact.archive(null);
        KJ_Tool_Package emptyPkg     = KJ_Dispatch_Contact.archive(KJ_Tool_Package.build());
        KJ_Tool_Package wrongTypePkg = KJ_Dispatch_Contact.archive(KJ_Tool_Package.build(wrongTypeBundle));
        KJ_Tool_Package pkg          = KJ_Dispatch_Contact.archive(KJ_Tool_Package.build(bundle));
        Test.stopTest();

        Assert.areEqual(KJ_Tool_Exception.Code.INVALID_CONTEXT, nullPkg.result.exceptions[0].code, 'A null package should report INVALID_CONTEXT');
        Assert.areEqual(KJ_Tool_Exception.Code.MISSING_DATA, emptyPkg.result.exceptions[0].code, 'An empty bundle should report MISSING_DATA');
        Assert.isFalse(wrongTypePkg.result.isSuccess, 'A non-Contact entry should fail');
        Assert.areEqual(KJ_Tool_Exception.Code.MISSING_DATA, wrongTypePkg.result.exceptions[0].code, 'A non-Contact entry should report MISSING_DATA');

        Assert.isTrue(pkg.result.isSuccess, 'Archiving a real Contact should succeed');
        Contact found = requery(new List<Contact>{ record }).get(record.Id);
        Assert.isTrue(found.Archived__c, 'The Contact should be marked Archived');
        Assert.isTrue(found.DoNotCall, 'Archiving should not clear Do Not Call');
        Assert.areEqual(record.LastName, found.LastName, 'Archiving should not change other fields');
    }


    //*-- Bulk ------------------------------------------------------------------------------------
    // A full 200-record trigger batch through insert, update, delete and undelete stays inside governor limits.
    @isTest
    static void contactTrigger_BulkBatch_HappyPath(){
        Account parent = insertAccount(KJ_Model_Picklist.Sector.RESIDENTIAL);
        List<Contact> records = new List<Contact>();
        for(Integer i = 0; i < 200; i++){
            records.add(contactWith(parent.Id, KJ_Tool_TestDataFactory.DEFAULT_PHONE, null, null));
        }

        Test.startTest();
        insert records;
        List<Contact> changes = new List<Contact>();
        for(Contact record : records){
            changes.add(new Contact(Id = record.Id, Contact_Notes__c = 'Bulk update.'));
        }
        update changes;
        delete records;
        Integer countAfterDelete = [SELECT COUNT() FROM Contact WHERE Id IN :records];
        undelete records;
        Test.stopTest();

        Assert.areEqual(0, countAfterDelete, 'All 200 Contacts should have deleted');
        Assert.areEqual(200, [SELECT COUNT() FROM Contact WHERE Id IN :records], 'All 200 Contacts should have undeleted');
        Assert.areEqual(records[0].Id, [SELECT Account_Primary_Contact__c FROM Account WHERE Id = :parent.Id].Account_Primary_Contact__c, 'Only the first of the 200 should become the primary contact');
    }
}
