/*
*   File: KJ_Engine_Contact.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/1/2026
*   Description: This class is built to hold the operations needed for the Contact object
*
*   Index:
*       Constants                   private
*       Member Variables            private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_Contact.md
*/
public with sharing class KJ_Engine_Contact {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_CONTACT_METHOD_ERROR = 'Contact does not have any of the following contact methods: Phone, Email, Mailing Address';
    private static final String RELATED_RECORDS_ERROR   = 'This Contact has related records. Archive it instead of deleting it.';
    private static final String PHONE                   = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.ContactMethod.PHONE);
    private static final String EMAIL                   = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.ContactMethod.EMAIL);

    //*-- Member Variables ------------------------------------------------------------------------
    // Contacts found with related records in before delete. The block is applied in after delete, the
    // only event where MasterRecordId is set, so merge losers (whose children move to the master) can go.
    private static Set<Id> contactsWithRelatedRecords = new Set<Id>();

    // Accounts whose primary contact is being deleted, noted in before delete. The lookup is already
    // cleared by after delete, so there's no other way to know.
    private static Set<Id> accountsLosingPrimary = new Set<Id>();

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Gather parent Ids
        Set<Id> parentAccountIds = new Set<Id>();
        for(Contact record : (List<Contact>) ctx.newList){
            parentAccountIds.add(record.AccountId);
        }

        // Related Objects
        Map<Id, Account> parentAccounts = new Map<Id, Account>([
            SELECT Account_Sector__c
            FROM Account
            WHERE Id IN :parentAccountIds
        ]);

        for(Contact record : (List<Contact>) ctx.newList){
            if(isMissingContactMethod(record, null, pkg)){ continue; }

            fillContactMethodPreference(record);
            fillSector(record, parentAccounts.get(record.AccountId));
            fillRecordOrigin(record);
            fillOriginCreatedDate(record);
            archiveMergedContact(record, null);
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Contact record : (List<Contact>) ctx.newList){
            Contact oldRecord = (Contact) ctx.oldMap.get(record.Id);

            if(isMissingContactMethod(record, oldRecord, pkg)){ continue; }

            archiveMergedContact(record, oldRecord);
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        flagRelatedRecords(ctx.oldMap.keySet());
        flagPrimaryContacts(ctx.oldMap.keySet());
    }

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Gather parent Ids
        Set<Id> parentAccountIds = new Set<Id>();
        for(Contact record : (List<Contact>) ctx.newList){
            parentAccountIds.add(record.AccountId);
        }

        // Related Objects (only Accounts still missing a primary contact)
        Map<Id, Account> parentAccounts = new Map<Id, Account>([
            SELECT Account_Primary_Contact__c
            FROM Account
            WHERE Id IN :parentAccountIds AND Account_Primary_Contact__c = null
        ]);

        Map<Id, SObject> accountUpdates = new Map<Id, SObject>();
        Map<Id, SObject> contactUpdates = new Map<Id, SObject>();

        for(Contact record : (List<Contact>) ctx.newList){
            fillAccountPrimaryContact(record, parentAccounts, accountUpdates);
            fillOriginRecordId(record, contactUpdates);
        }

        if(!accountUpdates.isEmpty()){
            update accountUpdates.values();
        }
        if(!contactUpdates.isEmpty()){
            update contactUpdates.values();
        }
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Contacts that were just archived or moved to another Account, and the Accounts they left
        Set<Id> leavingContactIds = new Set<Id>();
        Set<Id> leftAccountIds    = new Set<Id>();
        for(Contact record : (List<Contact>) ctx.newList){
            Contact oldRecord = (Contact) ctx.oldMap.get(record.Id);

            if(oldRecord.AccountId != null && (record.AccountId != oldRecord.AccountId || (record.Archived__c && !oldRecord.Archived__c))){
                leavingContactIds.add(record.Id);
                leftAccountIds.add(oldRecord.AccountId);
            }
        }
        if(leavingContactIds.isEmpty()){
            return;
        }

        handOffPrimaryContact([
            SELECT Id,
                (SELECT Id FROM Contacts WHERE Archived__c = false ORDER BY CreatedDate, Id LIMIT 1)
            FROM Account
            WHERE Id IN :leftAccountIds AND Account_Primary_Contact__c IN :leavingContactIds
        ]);
    }
    public static void onAfterDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Contact record : (List<Contact>) ctx.oldList){
            blockDelete(record, pkg);
        }

        if(accountsLosingPrimary.isEmpty()){
            return;
        }

        // Still blank only: a merge has already moved the lookup to the master
        handOffPrimaryContact([
            SELECT Id,
                (SELECT Id FROM Contacts WHERE Archived__c = false ORDER BY CreatedDate, Id LIMIT 1)
            FROM Account
            WHERE Id IN :accountsLosingPrimary AND Account_Primary_Contact__c = null
        ]);
        accountsLosingPrimary.clear();
    }
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
    // 5.1 Require at least one contact method. On update, only an edit that removes the last one is blocked,
    // so older Contacts saved without one can still be edited or archived.
    // (compound address fields are read-only and null in before triggers, so the street component is used)
    private static Boolean isMissingContactMethod(Contact record, Contact oldRecord, KJ_Tool_Package pkg){
        if(record.Phone != null || record.Email != null || String.isNotBlank(record.MailingStreet)){
            return false;
        }
        if(
            oldRecord != null &&
            record.Phone == oldRecord.Phone &&
            record.Email == oldRecord.Email &&
            record.MailingStreet == oldRecord.MailingStreet
        ){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            NO_CONTACT_METHOD_ERROR,
            record
        ));
        return true;
    }
    // 5.2 Default the contact method preference when only one is available
    private static void fillContactMethodPreference(Contact record){
        if(record.Contact_Method_Preference__c == null && (record.Phone == null) != (record.Email == null)){
            record.Contact_Method_Preference__c = record.Phone != null ? PHONE : EMAIL;
        }
    }
    // 5.3 Copy the sector from the Account
    private static void fillSector(Contact record, Account parentAccount){
        if(record.Contact_Sector__c == null){
            record.Contact_Sector__c = parentAccount?.Account_Sector__c;
        }
    }
    // 5.4 Default the Record Origin to KJHC Salesforce V2
    private static void fillRecordOrigin(Contact record){
        if(String.isBlank(record.Record_Origin__c)){
            record.Record_Origin__c = 'KJHC Salesforce V2';
        }
    }
    // 5.5 Default the Origin Created Date to the insert date
    private static void fillOriginCreatedDate(Contact record){
        if(record.Origin_Created_Date__c == null){
            record.Origin_Created_Date__c = System.today();
        }
    }
    // 5.6 Archive a Contact whose customer lost a FieldPulse merge
    private static void archiveMergedContact(Contact record, Contact oldRecord){
        if(String.isNotBlank(record.Merged_Customer_Id__c) && record.Merged_Customer_Id__c != oldRecord?.Merged_Customer_Id__c){
            record.Archived__c = true;
        }
    }
    // 5.7 Fill a blank primary contact on the Account (first Contact in the batch wins)
    private static void fillAccountPrimaryContact(Contact record, Map<Id, Account> parentAccounts, Map<Id, SObject> updates){
        if(parentAccounts.containsKey(record.AccountId) && !updates.containsKey(record.AccountId)){
            updates.put(record.AccountId, new Account(Id = record.AccountId, Account_Primary_Contact__c = record.Id));
        }
    }
    // 5.8 Default the Origin Record Id to the Salesforce Id (the Id only exists after insert)
    private static void fillOriginRecordId(Contact record, Map<Id, SObject> updates){
        if(String.isBlank(record.Origin_Record_Id__c)){
            updates.put(record.Id, new Contact(Id = record.Id, Origin_Record_Id__c = record.Id));
        }
    }
    // 5.9 Flag each Contact being deleted that is the primary contact on a Project.
    // Jobs are already blocked by their Restrict lookup.
    private static void flagRelatedRecords(Set<Id> contactIds){
        for(Contact found : [
            SELECT Id,
                (SELECT Id FROM Projects__r LIMIT 1)
            FROM Contact
            WHERE Id IN :contactIds
        ]){
            if(!found.Projects__r.isEmpty()){
                contactsWithRelatedRecords.add(found.Id);
            }
        }
    }
    // 5.10 Block deletes of Contacts that still have related records, except merge losers (MasterRecordId set)
    private static void blockDelete(Contact record, KJ_Tool_Package pkg){
        if(contactsWithRelatedRecords.remove(record.Id) && record.MasterRecordId == null){
            pkg.result.addException(KJ_Tool_Exception.high(
                KJ_Tool_Exception.Code.VALIDATION_ERROR,
                RELATED_RECORDS_ERROR,
                record
            ));
        }
    }
    // 5.11 Hand the Account's primary contact to its oldest active Contact when the primary leaves.
    // With nobody to take over, the Account is left as it is.
    private static void flagPrimaryContacts(Set<Id> contactIds){
        accountsLosingPrimary.addAll(new Map<Id, Account>([
            SELECT Id
            FROM Account
            WHERE Account_Primary_Contact__c IN :contactIds
        ]).keySet());
    }
    private static void handOffPrimaryContact(List<Account> accounts){
        List<Account> toUpdate = new List<Account>();

        for(Account found : accounts){
            if(!found.Contacts.isEmpty()){
                toUpdate.add(new Account(Id = found.Id, Account_Primary_Contact__c = found.Contacts[0].Id));
            }
        }

        if(!toUpdate.isEmpty()){
            update toUpdate;
        }
    }
    // 5.12 Archive Contacts on request
    public static KJ_Tool_Package archive(KJ_Tool_Package pkg){
        List<Contact> toUpdate = new List<Contact>();

        for(KJ_Tool_DataEntry entry : pkg.dataBundle.entries){
            if(!(entry.value instanceof KJ_Model_Contact)){
                pkg.result.addException(KJ_Tool_Exception.high(
                    KJ_Tool_Exception.Code.MISSING_DATA,
                    'archive received an entry that is not a Contact.'
                ));
                continue;
            }
            // Only Archived__c is written: toRecord() would also write the model's default flags
            // (DoNotCall, HasOptedOutOfEmail) and could clear a real opt-out.
            KJ_Model_Contact contact = ((KJ_Model_Contact) entry.value).setArchived(true);
            toUpdate.add(new Contact(Id = contact.recordId, Archived__c = contact.archived));
        }

        if(toUpdate.isEmpty()){
            pkg.result.addException(KJ_Tool_Exception.high(
                KJ_Tool_Exception.Code.MISSING_DATA,
                'archive received no Contact entries.'
            ));
            return pkg;
        }

        update toUpdate;

        return pkg;
    }
}
