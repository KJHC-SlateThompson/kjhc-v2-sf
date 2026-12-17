/*
*   File: KJ_Engine_Contact.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/1/2026
*   Description: This class is built to hold the operations needed for the Contact object
*
*   Index:
*       Constants                   private
*       Member Variables            private
*       Static Methods              public + private    (private: hasNoContactMethod, contactMethodChanged)
*           Triggered methods
*           Called methods          archive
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
            // Validation: at least one of Phone, Email or Mailing Street
            if(hasNoContactMethod(record)){
                pkg.result.addException(KJ_Tool_Exception.high(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR,
                    NO_CONTACT_METHOD_ERROR,
                    record
                ));
                continue;
            }

            Account parentAccount = parentAccounts.get(record.AccountId);

            // Default contact method preference if only one is available
            if(record.Contact_Method_Preference__c == null && (record.Phone == null) != (record.Email == null)){
                record.Contact_Method_Preference__c = record.Phone != null ? PHONE : EMAIL;
            }

            // Copy sector from the Account if blank
            if(record.Contact_Sector__c == null && record.AccountId != null){
                record.Contact_Sector__c = parentAccount?.Account_Sector__c;
            }

            // Record Origin
            if(String.isBlank(record.Record_Origin__c)){
                record.Record_Origin__c = 'KJHC Salesforce V2';
            }

            // Origin Created Date: the insert date when no origin system provided one
            if(record.Origin_Created_Date__c == null){
                record.Origin_Created_Date__c = System.today();
            }

            // FieldPulse merge: the Contact of a customer that lost a merge in FieldPulse is archived
            if(String.isNotBlank(record.Merged_Customer_Id__c)){
                record.Archived__c = true;
            }
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Contact record : (List<Contact>) ctx.newList){
            Contact oldRecord = (Contact) ctx.oldMap.get(record.Id);

            // Validation: an edit to the contact methods can't remove all of them. Edits that leave them
            // alone go through, so older Contacts saved without one can still be archived or edited.
            if(contactMethodChanged(record, oldRecord) && hasNoContactMethod(record)){
                pkg.result.addException(KJ_Tool_Exception.high(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR,
                    NO_CONTACT_METHOD_ERROR,
                    record
                ));
                continue;
            }

            // FieldPulse merge: archived when the Contact's customer loses a merge in FieldPulse
            if(String.isNotBlank(record.Merged_Customer_Id__c) && record.Merged_Customer_Id__c != oldRecord.Merged_Customer_Id__c){
                record.Archived__c = true;
            }
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Note Contacts that are still the primary contact on a Project; onAfterDelete blocks them unless
        // they lost a merge. Jobs are already blocked by their Restrict lookup.
        for(Contact found : [
            SELECT Id,
                (SELECT Id FROM Projects__r LIMIT 1)
            FROM Contact
            WHERE Id IN :ctx.oldMap.keySet()
        ]){
            if(!found.Projects__r.isEmpty()){
                contactsWithRelatedRecords.add(found.Id);
            }
        }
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

        // Primary contact on the Account if blank (first Contact in the batch wins)
        Map<Id, SObject> accountUpdates = new Map<Id, SObject>();
        for(Contact record : (List<Contact>) ctx.newList){
            if(parentAccounts.containsKey(record.AccountId) && !accountUpdates.containsKey(record.AccountId)){
                accountUpdates.put(record.AccountId, new Account(Id = record.AccountId, Account_Primary_Contact__c = record.Id));
            }
        }

        // Origin Record Id: the Salesforce Id when no origin system provided one (the Id only exists after insert)
        Map<Id, SObject> contactUpdates = new Map<Id, SObject>();
        for(Contact record : (List<Contact>) ctx.newList){
            if(String.isBlank(record.Origin_Record_Id__c)){
                contactUpdates.put(record.Id, new Contact(Id = record.Id, Origin_Record_Id__c = record.Id));
            }
        }

        if(!accountUpdates.isEmpty()){
            update accountUpdates.values();
        }
        if(!contactUpdates.isEmpty()){
            update contactUpdates.values();
        }
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){}
    public static void onAfterDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Block the delete of Contacts with related records, except merge losers (MasterRecordId set)
        for(Contact record : (List<Contact>) ctx.oldList){
            if(contactsWithRelatedRecords.remove(record.Id) && record.MasterRecordId == null){
                pkg.result.addException(KJ_Tool_Exception.high(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR,
                    RELATED_RECORDS_ERROR,
                    record
                ));
            }
        }
    }
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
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

    // Internal/Private methods
    // Compound address fields are read-only and null in before triggers, so the street component is used.
    private static Boolean hasNoContactMethod(Contact record){
        return record.Phone == null && record.Email == null && String.isBlank(record.MailingStreet);
    }

    private static Boolean contactMethodChanged(Contact record, Contact oldRecord){
        return record.Phone != oldRecord.Phone
            || record.Email != oldRecord.Email
            || record.MailingStreet != oldRecord.MailingStreet;
    }
}
