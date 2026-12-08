/*
*   File: KJ_Engine_Account.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 9/22/2026
*   Description: This class is built to hold the operations needed for the account object
*
*   Index:
*       Constants                   private
*       Member Variables            private
*       Static Methods              public + private    (private: moveMergedRecords)
*           Triggered methods
*           Called methods          archive
*/
public with sharing class KJ_Engine_Account {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String RELATED_RECORDS_ERROR = 'This Account has related records. Archive it instead of deleting it.';

    // FieldPulse merges (String.format: {0} = the surviving FieldPulse Id, {1} = the losing Account Id)
    private static final String MERGE_INTO_SELF      = 'Merged_Customer_Id__c {0} is the FieldPulse Id of Account {1} itself. Its related records stay.';
    private static final String MERGE_NO_SURVIVOR    = 'FieldPulse customer {0} has no Salesforce Account yet. The related records of Account {1} move there once it is linked.';
    private static final String MERGE_MANY_SURVIVORS = 'FieldPulse customer {0} is linked to more than one Salesforce Account. The related records of Account {1} stay until there is one.';

    //*-- Member Variables ------------------------------------------------------------------------
    // Accounts found with related records in before delete. The block is applied in after delete, the
    // only event where MasterRecordId is set, so merge losers (whose children move to the master) can go.
    private static Set<Id> accountsWithRelatedRecords = new Set<Id>();

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Account record : (List<Account>) ctx.newList){
            // Customer Since: set the first time the Account becomes a Current Customer
            KJ_Model_Picklist.AccountStatus recordAccountStatus = KJ_Model_Picklist.mapToAccountStatus(record.Account_Status__c);
            if(
                recordAccountStatus == KJ_Model_Picklist.AccountStatus.CURRENT_CUSTOMER &&
                record.Customer_Since__c == null
                ){
                record.Customer_Since__c = System.today();
            }

            // Setting Default Record Origin
            if(record.Record_Origin__c == null || record.Record_Origin__c == ''){
                record.Record_Origin__c = 'KJHC Salesforce V2';
            }

            // Origin Created Date: the insert date when no origin system provided one
            if(record.Origin_Created_Date__c == null){
                record.Origin_Created_Date__c = System.today();
            }

            // Setting Billing Address from Service Address if blank
            // (compound address fields are read-only and null in before triggers, so use the component fields)
            if(String.isBlank(record.BillingStreet) && String.isNotBlank(record.Service_Address__Street__s)){
                record.BillingStreet     = record.Service_Address__Street__s;
                record.BillingCity       = record.Service_Address__City__s;
                record.BillingStateCode   = record.Service_Address__StateCode__s;
                record.BillingPostalCode  = record.Service_Address__PostalCode__s;
                record.BillingCountryCode = record.Service_Address__CountryCode__s;
            }

            // Setting Default Service Territory
            if(record.Branch_Territory__c == null){
                switch on record.Service_Address__StateCode__s {
                    when 'AR'{ record.Branch_Territory__c = 'NWA'; }
                    when 'OK'{ record.Branch_Territory__c = 'Tulsa'; }
                }
            }

            // FieldPulse merge: an Account that lost a merge in FieldPulse is archived
            if(String.isNotBlank(record.Merged_Customer_Id__c)){
                record.Archived__c = true;
            }
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Account record : (List<Account>) ctx.newList){
            Account oldRecord = (Account) ctx.oldMap.get(record.Id);
            // Customer Since: set the first time the Account becomes a Current Customer
            KJ_Model_Picklist.AccountStatus recordAccountStatus = KJ_Model_Picklist.mapToAccountStatus(record.Account_Status__c);
            if(
                recordAccountStatus == KJ_Model_Picklist.AccountStatus.CURRENT_CUSTOMER &&
                record.Account_Status__c != oldRecord.Account_Status__c &&
                record.Customer_Since__c == null
                ){
                record.Customer_Since__c = System.today();
            }

            // FieldPulse merge: archived when the Account loses a merge in FieldPulse
            if(String.isNotBlank(record.Merged_Customer_Id__c) && record.Merged_Customer_Id__c != oldRecord.Merged_Customer_Id__c){
                record.Archived__c = true;
            }
        }

    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Note Accounts that still have related records; onAfterDelete blocks them unless they lost a merge.
        // Customer Properties are already blocked by their Restrict lookup.
        for(Account found : [
            SELECT Id,
                (SELECT Id FROM Contacts LIMIT 1),
                (SELECT Id FROM Jobs__r LIMIT 1),
                (SELECT Id FROM Memberships__r LIMIT 1),
                (SELECT Id FROM Projects__r LIMIT 1)
            FROM Account
            WHERE Id IN :ctx.oldMap.keySet()
        ]){
            if(
                !found.Contacts.isEmpty() ||
                !found.Jobs__r.isEmpty() ||
                !found.Memberships__r.isEmpty() ||
                !found.Projects__r.isEmpty()
            ){
                accountsWithRelatedRecords.add(found.Id);
            }
        }
    }

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Origin Record Id: the Salesforce Id when no origin system provided one (the Id only exists after insert)
        Map<Id, SObject> updates = new Map<Id, SObject>();
        for(Account record : (List<Account>) ctx.newList){
            if(String.isBlank(record.Origin_Record_Id__c)){
                updates.put(record.Id, new Account(Id = record.Id, Origin_Record_Id__c = record.Id));
            }
        }
        if(!updates.isEmpty()){
            update updates.values();
        }

        moveMergedRecords(pkg);
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){
        moveMergedRecords(pkg);
    }
    public static void onAfterDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Block the delete of Accounts with related records, except merge losers (MasterRecordId set)
        for(Account record : (List<Account>) ctx.oldList){
            if(accountsWithRelatedRecords.remove(record.Id) && record.MasterRecordId == null){
                record.addError(RELATED_RECORDS_ERROR);
            }
        }
    }
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
    public static KJ_Tool_Package archive(KJ_Tool_Package pkg){
        List<KJ_Model_Account> accounts = new List<KJ_Model_Account>();

        for(KJ_Tool_DataEntry entry : pkg.dataBundle.entries){
            if (!(entry.value instanceof KJ_Model_Account)){

            }
            accounts.add((KJ_Model_Account) entry.value);
        }

        if (accounts.isEmpty()) {
            KJ_Tool_Exception newException = KJ_Tool_Exception.high(
                KJ_Tool_Exception.Code.MISSING_DATA,
                'archive received no Account entries.'
            );
            pkg.result.addException(newException);
            return pkg;
        }

        List<Account> toUpdate = new List<Account>();
        for(KJ_Model_Account account : accounts){
            account.setArchived(True);
            toUpdate.add(account.toRecord());
        }
        update toUpdate;

        return pkg;
    }

    // Internal methods
    // FieldPulse merges reach Salesforce as Merged_Customer_Id__c, set on the Account that lost the merge and holding
    // the surviving customer's FieldPulse Id. The losing Account's Contacts, Customer Properties, Jobs, Memberships
    // and Projects move to the Account linked to that Id, as FieldPulse moves them. Runs for Accounts whose
    // Merged_Customer_Id__c was just set, and for losing Accounts that were waiting on an Account just linked to
    // their survivor. The losing Account itself is archived in before insert/update.
    private static void moveMergedRecords(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        Set<Id> loserIds = new Set<Id>();
        Set<String> linkedFieldPulseIds = new Set<String>();
        for(Account record : (List<Account>) ctx.newList){
            String oldMergedCustomerId = null;
            String oldFieldPulseId     = null;
            if(ctx.isUpdate){
                Account oldRecord   = (Account) ctx.oldMap.get(record.Id);
                oldMergedCustomerId = oldRecord.Merged_Customer_Id__c;
                oldFieldPulseId     = oldRecord.FieldPulse_Account_Id__c;
            }

            if(String.isNotBlank(record.Merged_Customer_Id__c) && record.Merged_Customer_Id__c != oldMergedCustomerId){
                loserIds.add(record.Id);
            }
            if(String.isNotBlank(record.FieldPulse_Account_Id__c) && record.FieldPulse_Account_Id__c != oldFieldPulseId){
                linkedFieldPulseIds.add(record.FieldPulse_Account_Id__c);
            }
        }
        if(loserIds.isEmpty() && linkedFieldPulseIds.isEmpty()){ return; }

        // The losing Accounts and their related records
        List<Account> losers = [
            SELECT Id, FieldPulse_Account_Id__c, Merged_Customer_Id__c,
                (SELECT Id FROM Contacts),
                (SELECT Id FROM Customer_Properties__r),
                (SELECT Id FROM Jobs__r),
                (SELECT Id FROM Memberships__r),
                (SELECT Id FROM Projects__r)
            FROM Account
            WHERE Id IN :loserIds OR Merged_Customer_Id__c IN :linkedFieldPulseIds
        ];
        if(losers.isEmpty()){ return; }

        Set<String> survivorFieldPulseIds = new Set<String>();
        for(Account loser : losers){
            survivorFieldPulseIds.add(loser.Merged_Customer_Id__c);
        }

        // FieldPulse_Account_Id__c isn't unique, so more than one Account can claim a survivor
        Map<String, List<Id>> survivorIdsByFieldPulseId = new Map<String, List<Id>>();
        for(Account survivor : [
            SELECT Id, FieldPulse_Account_Id__c
            FROM Account
            WHERE FieldPulse_Account_Id__c IN :survivorFieldPulseIds
        ]){
            if(!survivorIdsByFieldPulseId.containsKey(survivor.FieldPulse_Account_Id__c)){
                survivorIdsByFieldPulseId.put(survivor.FieldPulse_Account_Id__c, new List<Id>());
            }
            survivorIdsByFieldPulseId.get(survivor.FieldPulse_Account_Id__c).add(survivor.Id);
        }

        Map<Id, SObject> updates = new Map<Id, SObject>();
        for(Account loser : losers){
            String survivorFieldPulseId = loser.Merged_Customer_Id__c;
            List<Id> survivorIds = survivorIdsByFieldPulseId.get(survivorFieldPulseId);
            List<Object> messageArgs = new List<Object>{ survivorFieldPulseId, loser.Id };

            if(survivorFieldPulseId == loser.FieldPulse_Account_Id__c){
                pkg.result.addException(KJ_Tool_Exception.low(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR, String.format(MERGE_INTO_SELF, messageArgs), loser
                ));
                continue;
            }
            if(survivorIds == null){
                pkg.result.addException(KJ_Tool_Exception.low(
                    KJ_Tool_Exception.Code.MISSING_DATA, String.format(MERGE_NO_SURVIVOR, messageArgs), loser
                ));
                continue;
            }
            if(survivorIds.size() > 1){
                pkg.result.addException(KJ_Tool_Exception.low(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR, String.format(MERGE_MANY_SURVIVORS, messageArgs), loser
                ));
                continue;
            }

            Id survivorId = survivorIds[0];
            for(Contact related : loser.Contacts){
                updates.put(related.Id, new Contact(Id = related.Id, AccountId = survivorId));
            }
            for(Customer_Property__c related : loser.Customer_Properties__r){
                updates.put(related.Id, new Customer_Property__c(Id = related.Id, Property_Owner_Account__c = survivorId));
            }
            for(Job__c related : loser.Jobs__r){
                updates.put(related.Id, new Job__c(Id = related.Id, Parent_Account__c = survivorId));
            }
            for(Membership__c related : loser.Memberships__r){
                updates.put(related.Id, new Membership__c(Id = related.Id, Member_Account__c = survivorId));
            }
            for(Project__c related : loser.Projects__r){
                updates.put(related.Id, new Project__c(Id = related.Id, Parent_Account__c = survivorId));
            }
        }
        if(updates.isEmpty()){ return; }

        // One update for every object. Ids of one object share a prefix, so sorting keeps each object's records together.
        List<Id> updateIds = new List<Id>(updates.keySet());
        updateIds.sort();
        List<SObject> ordered = new List<SObject>();
        for(Id updateId : updateIds){
            ordered.add(updates.get(updateId));
        }
        update ordered;
    }
}
