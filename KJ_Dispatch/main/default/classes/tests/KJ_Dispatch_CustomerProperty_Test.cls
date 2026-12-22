/*
*   File: KJ_Dispatch_CustomerProperty_Test.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/29/2026
*   Description: This class tests the Customer Property object end to end: KJ_Dispatch_CustomerPropertyTrigger,
*                KJ_Dispatch_CustomerProperty routing, and the KJ_Engine_CustomerProperty automations behind it.
*                Each test runs one mixed batch through a single operation, like real data arrives.
*
*   Index:
*       Helpers
*       Routing                     receive() entry point
*       Insert                      blanks filled, provided values kept, address validation
*       Update                      address validation, name follows the street, units on a change of owner
*       Delete                      related record guard
*       Bulk                        200-record trigger batch
*/
@isTest
public with sharing class KJ_Dispatch_CustomerProperty_Test {

    //*-- Helpers ---------------------------------------------------------------------------------
    // Residential owner Account with a full AR service address for properties to copy from.
    private static Account insertOwnerAccount(){
        Account record = KJ_Tool_TestDataFactory.createTestAccount(KJ_Model_Picklist.Sector.RESIDENTIAL, null, null, null);
        record.Service_Address__Street__s       = '42 Owner Ln';
        record.Service_Address__City__s         = KJ_Tool_TestDataFactory.DEFAULT_CITY;
        record.Service_Address__StateCode__s    = KJ_Tool_TestDataFactory.DEFAULT_STATE;
        record.Service_Address__PostalCode__s   = KJ_Tool_TestDataFactory.DEFAULT_POSTAL_CODE;
        record.Service_Address__CountryCode__s  = KJ_Tool_TestDataFactory.DEFAULT_COUNTRY;
        insert record;
        return record;
    }

    // Property with no name, sector or address, so the engine's fill-in logic runs.
    private static Customer_Property__c blankProperty(Id ownerAccountId){
        Customer_Property__c record = KJ_Tool_TestDataFactory.createTestCustomerProperty(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, ownerAccountId);
        record.Name                             = null;
        record.Property_Sector__c               = null;
        record.Property_Address__Street__s      = null;
        record.Property_Address__City__s        = null;
        record.Property_Address__StateCode__s   = null;
        record.Property_Address__PostalCode__s  = null;
        record.Property_Address__CountryCode__s = null;
        return record;
    }

    private static Customer_Property__c propertyAt(Id ownerAccountId, String street){
        Customer_Property__c record = blankProperty(ownerAccountId);
        record.Property_Address__Street__s     = street;
        record.Property_Address__PostalCode__s = KJ_Tool_TestDataFactory.DEFAULT_POSTAL_CODE;
        return record;
    }

    private static Customer_Property__c requery(Id recordId){
        return [
            SELECT Name, Property_Sector__c, Property_Address__Street__s, Property_Address__City__s,
                Property_Address__StateCode__s, Property_Address__PostalCode__s, Property_Address__CountryCode__s,
                Record_Origin__c, Origin_Created_Date__c, Origin_Record_Id__c
            FROM Customer_Property__c
            WHERE Id = :recordId
        ];
    }


    //*-- Routing ---------------------------------------------------------------------------------
    // receive() is trigger-only: a null package and a package with no trigger context are both rejected.
    @isTest
    static void receive_InvalidPackages_FailPath(){
        KJ_Tool_DataBundle bundle = KJ_Tool_DataBundle.build(
            KJ_Tool_DataEntry.build(KJ_Tool_TestDataFactory.createTestCustomerProperty()).withLabel('CustomerProperty')
        );

        KJ_Tool_Package nullPkg      = KJ_Dispatch_CustomerProperty.receive(null);
        KJ_Tool_Package noContextPkg = KJ_Dispatch_CustomerProperty.receive(KJ_Tool_Package.build(bundle));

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
        KJ_Tool_Package pkg = KJ_Dispatch_CustomerProperty.receive(
            KJ_Tool_Package.build().withTriggerContext(new KJ_Tool_TriggerContext())
        );

        Assert.isTrue(pkg.result.isSuccess, 'An empty trigger context should route without failing');
        Assert.isTrue(pkg.result.exceptions.isEmpty(), 'An empty trigger context should raise no exceptions');
    }


    //*-- Insert ----------------------------------------------------------------------------------
    // Sector, address and name are all blank and get filled from the owner Account.
    @isTest
    static void insert_FillsBlanks_HappyPath(){
        Account owner = insertOwnerAccount();
        Customer_Property__c record = blankProperty(owner.Id);

        Test.startTest();
        insert record;
        Test.stopTest();

        Customer_Property__c found = requery(record.Id);
        Assert.areEqual('Residential', found.Property_Sector__c, 'A blank sector should copy from the owner Account');
        Assert.areEqual('42 Owner Ln', found.Property_Address__Street__s, 'Street should copy from the owner service address');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_CITY,        found.Property_Address__City__s,        'City should copy from the owner service address');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_STATE,       found.Property_Address__StateCode__s,   'State should copy from the owner service address');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_POSTAL_CODE, found.Property_Address__PostalCode__s,  'Postal code should copy from the owner service address');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_COUNTRY,     found.Property_Address__CountryCode__s, 'Country should copy from the owner service address');
        Assert.areEqual('42 Owner Ln', found.Name, 'A blank name should default to the street address');
        Assert.areEqual('KJHC Salesforce V2', found.Record_Origin__c, 'A blank Record Origin should default to KJHC Salesforce V2');
        Assert.areEqual(System.today(), found.Origin_Created_Date__c, 'A blank Origin Created Date should default to today');
        Assert.areEqual(String.valueOf(record.Id), found.Origin_Record_Id__c, 'A blank Origin Record Id should default to the Salesforce Id');
    }

    // Every field the engine fills is already set, so nothing is overwritten.
    @isTest
    static void insert_KeepsProvidedValues_HappyPath(){
        Account owner = insertOwnerAccount();
        Customer_Property__c record = blankProperty(owner.Id);
        record.Name                        = 'Lake House';
        record.Property_Sector__c          = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.Sector.COMMERCIAL);
        record.Property_Address__Street__s = '500 Own St';
        record.Record_Origin__c            = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.RecordOrigin.FIELDPULSE);
        record.Origin_Created_Date__c      = KJ_Tool_TestDataFactory.DEFAULT_DATE;
        record.Origin_Record_Id__c         = 'FP-CP-1001';

        Test.startTest();
        insert record;
        Test.stopTest();

        Customer_Property__c found = requery(record.Id);
        Assert.areEqual('FieldPulse', found.Record_Origin__c, 'A provided Record Origin should be kept');
        Assert.areEqual(KJ_Tool_TestDataFactory.DEFAULT_DATE, found.Origin_Created_Date__c, 'A provided Origin Created Date should be kept');
        Assert.areEqual('FP-CP-1001', found.Origin_Record_Id__c, 'A provided Origin Record Id should be kept');
        Assert.areEqual('Lake House', found.Name, 'A provided name should not be replaced by the street');
        Assert.areEqual('Commercial', found.Property_Sector__c, 'A provided sector should not be replaced by the Account sector');
        Assert.areEqual('500 Own St', found.Property_Address__Street__s, 'A provided street should not be replaced by the owner service address');
        Assert.isNull(found.Property_Address__City__s, 'A provided address should not be partially filled from the owner');
    }


    // One partial-success insert: no street anywhere is blocked, and so is a second Property at an address the
    // owner already has, whether it's saved or in the same batch.
    @isTest
    static void insert_AddressValidation_MixedPath(){
        Account owner     = KJ_Tool_TestDataFactory.createTestAccount();
        Account noAddress = KJ_Tool_TestDataFactory.createTestAccount();
        noAddress.Service_Address__Street__s = null;
        insert new List<Account>{ owner, noAddress };
        insert propertyAt(owner.Id, '1 Taken St');

        Customer_Property__c noStreet     = blankProperty(noAddress.Id);
        Customer_Property__c savedAlready = propertyAt(owner.Id, ' 1  TAKEN st');
        Customer_Property__c firstInBatch = propertyAt(owner.Id, '2 New St');
        Customer_Property__c sameInBatch  = propertyAt(owner.Id, '2 New St');
        Customer_Property__c otherOwner   = propertyAt(noAddress.Id, '1 Taken St');

        Test.startTest();
        List<Database.SaveResult> results = Database.insert(
            new List<Customer_Property__c>{ noStreet, savedAlready, firstInBatch, sameInBatch, otherOwner },
            false
        );
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'A Property with no street and none to copy should be blocked');
        Assert.areEqual('No street address. Customer Property requires one, and the owner Account has none to copy.', results[0].getErrors()[0].getMessage(), 'The error should name the missing street');
        Assert.isFalse(results[1].isSuccess(), 'An address the owner already has should be blocked, whatever the case or spacing');
        Assert.areEqual('This Account already has a Customer Property at this address.', results[1].getErrors()[0].getMessage(), 'The error should explain the duplicate');
        Assert.isTrue(results[2].isSuccess(), 'The first of two matching Properties in a batch should insert');
        Assert.isFalse(results[3].isSuccess(), 'The second of two matching Properties in a batch should be blocked');
        Assert.isTrue(results[4].isSuccess(), 'The same address under another owner should insert');
    }


    //*-- Update ----------------------------------------------------------------------------------
    // One partial-success update: clearing the street and moving onto a taken address are blocked. A name
    // that was the street follows it; a name someone typed doesn't.
    @isTest
    static void update_AddressChanges_MixedPath(){
        Account owner = insertOwnerAccount();
        Customer_Property__c cleared   = propertyAt(owner.Id, '1 First St');
        Customer_Property__c collides  = propertyAt(owner.Id, '2 Second St');
        Customer_Property__c renamed   = propertyAt(owner.Id, '3 Third St');
        Customer_Property__c ownName   = propertyAt(owner.Id, '4 Fourth St');
        ownName.Name = 'Lake House';
        Customer_Property__c notesOnly = propertyAt(owner.Id, '5 Fifth St');
        insert new List<Customer_Property__c>{ cleared, collides, renamed, ownName, notesOnly };

        Test.startTest();
        List<Database.SaveResult> results = Database.update(new List<Customer_Property__c>{
            new Customer_Property__c(Id = cleared.Id,   Property_Address__Street__s = null),
            new Customer_Property__c(Id = collides.Id,  Property_Address__Street__s = '1 First St'),
            new Customer_Property__c(Id = renamed.Id,   Property_Address__Street__s = '33 Third St'),
            new Customer_Property__c(Id = ownName.Id,   Property_Address__Street__s = '44 Fourth St'),
            new Customer_Property__c(Id = notesOnly.Id, Property_Notes__c = 'Address untouched.')
        }, false);
        Test.stopTest();

        Assert.isFalse(results[0].isSuccess(), 'Clearing the street should be blocked');
        Assert.isFalse(results[1].isSuccess(), 'Moving onto an address the owner already has should be blocked');
        Assert.isTrue(results[2].isSuccess(), 'A new street should save');
        Assert.isTrue(results[4].isSuccess(), 'An edit that leaves the address alone should save');
        Assert.areEqual('33 Third St', requery(renamed.Id).Name, 'A name that was the street should follow it');
        Assert.areEqual('Lake House',  requery(ownName.Id).Name, 'A name someone typed should be kept');
    }

    // When a Property changes hands, its units drop the old owner's Membership. Units elsewhere keep theirs.
    @isTest
    static void update_NewOwnerClearsUnitMemberships_HappyPath(){
        Account seller = KJ_Tool_TestDataFactory.createTestAccount();
        Account buyer  = KJ_Tool_TestDataFactory.createTestAccount();
        insert new List<Account>{ seller, buyer };
        Customer_Property__c sold = propertyAt(seller.Id, '1 Sold St');
        Customer_Property__c kept = propertyAt(seller.Id, '2 Kept St');
        insert new List<Customer_Property__c>{ sold, kept };
        Membership__c soldMembership = KJ_Tool_TestDataFactory.createTestMembership(seller.Id);
        Membership__c keptMembership = KJ_Tool_TestDataFactory.createTestMembership(seller.Id);
        insert new List<Membership__c>{ soldMembership, keptMembership };
        HVAC_Unit__c soldUnit = KJ_Tool_TestDataFactory.createTest_HVAC_Unit(soldMembership.Id, sold.Id);
        HVAC_Unit__c keptUnit = KJ_Tool_TestDataFactory.createTest_HVAC_Unit(keptMembership.Id, kept.Id);
        insert new List<HVAC_Unit__c>{ soldUnit, keptUnit };

        Test.startTest();
        update new Customer_Property__c(Id = sold.Id, Property_Owner_Account__c = buyer.Id);
        Test.stopTest();

        Assert.isNull([SELECT Membership__c FROM HVAC_Unit__c WHERE Id = :soldUnit.Id].Membership__c, 'A unit at the sold Property should drop the seller\'s Membership');
        Assert.areEqual(keptMembership.Id, [SELECT Membership__c FROM HVAC_Unit__c WHERE Id = :keptUnit.Id].Membership__c, 'A unit at another Property should keep its Membership');
    }


    //*-- Delete ----------------------------------------------------------------------------------
    // One partial-success delete: a Property with a unit or a Project is blocked, an empty one goes through.
    @isTest
    static void delete_RelatedRecordGuard_MixedPath(){
        Account owner = insertOwnerAccount();
        Customer_Property__c withUnit    = propertyAt(owner.Id, '1 Unit St');
        Customer_Property__c withProject = propertyAt(owner.Id, '2 Project St');
        Customer_Property__c empty       = propertyAt(owner.Id, '3 Empty St');
        List<Customer_Property__c> records = new List<Customer_Property__c>{ withUnit, withProject, empty };
        insert records;
        insert KJ_Tool_TestDataFactory.createTest_HVAC_Unit(null, withUnit.Id);
        insert KJ_Tool_TestDataFactory.createTestProject(KJ_Tool_TestDataFactory.DEFAULT_SECTOR, owner.Id, null, null, withProject.Id);

        Test.startTest();
        List<Database.DeleteResult> results = Database.delete(records, false);
        Test.stopTest();

        String expected = 'This Customer Property has HVAC Units or Projects. Move them to another Customer Property before deleting it.';
        Assert.isFalse(results[0].isSuccess(), 'A Property with an HVAC Unit should not be deletable');
        Assert.areEqual(expected, results[0].getErrors()[0].getMessage(), 'The blocked delete should say what to move');
        Assert.isFalse(results[1].isSuccess(), 'A Property with a Project should not be deletable');
        Assert.isTrue(results[2].isSuccess(), 'A Property with nothing on it should delete');
    }


    //*-- Bulk ------------------------------------------------------------------------------------
    // A full 200-record trigger batch through insert, update, delete and undelete stays inside governor limits.
    @isTest
    static void customerPropertyTrigger_BulkBatch_HappyPath(){
        Account owner = insertOwnerAccount();
        List<Customer_Property__c> records = new List<Customer_Property__c>();
        for(Integer i = 0; i < 200; i++){
            Customer_Property__c record = blankProperty(owner.Id);
            record.Property_Address__Street__s = i + ' Bulk St';
            records.add(record);
        }

        Test.startTest();
        insert records;
        List<Customer_Property__c> changes = new List<Customer_Property__c>();
        for(Customer_Property__c record : records){
            changes.add(new Customer_Property__c(Id = record.Id, Property_Notes__c = 'Bulk update.'));
        }
        update changes;
        delete records;
        Integer countAfterDelete = [SELECT COUNT() FROM Customer_Property__c WHERE Id IN :records];
        undelete records;
        Test.stopTest();

        Assert.areEqual(0, countAfterDelete, 'All 200 properties should have deleted');
        Assert.areEqual(200, [SELECT COUNT() FROM Customer_Property__c WHERE Id IN :records], 'All 200 properties should have undeleted');
    }
}
