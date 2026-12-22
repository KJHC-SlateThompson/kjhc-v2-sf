/*
*   File: KJ_Engine_CustomerProperty.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/2/2026
*   Description: This class is built to hold the operations needed for the CustomerProperty object
*
*   Index:
*       Constants                   private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_CustomerProperty.md
*           Lookups                 findOnlyProperties, findTakenAddresses
*/
public with sharing class KJ_Engine_CustomerProperty {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_ADDRESS_ERROR        = 'No street address. Customer Property requires one, and the owner Account has none to copy.';
    private static final String DUPLICATE_ADDRESS_ERROR = 'This Account already has a Customer Property at this address.';
    private static final String RELATED_RECORDS_ERROR   = 'This Customer Property has HVAC Units or Projects. Move them to another Customer Property before deleting it.';
    private static final Integer NAME_LENGTH            = 80;

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Gather parent Ids
        Set<Id> parentAccountIds = new Set<Id>();
        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            parentAccountIds.add(record.Property_Owner_Account__c);
        }

        // Related Objects
        Map<Id, Account> parentAccounts = new Map<Id, Account>([
            SELECT Account_Sector__c, Service_Address__Street__s, Service_Address__City__s,
                Service_Address__StateCode__s, Service_Address__PostalCode__s, Service_Address__CountryCode__s
            FROM Account
            WHERE Id IN :parentAccountIds
        ]);
        Map<String, Id> takenAddresses = findTakenAddresses(parentAccountIds);

        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            Account parentAccount = parentAccounts.get(record.Property_Owner_Account__c);

            fillSector(record, parentAccount);
            fillAddress(record, parentAccount);

            if(isMissingAddress(record, null, pkg))                 { continue; }
            if(isDuplicateAddress(record, null, takenAddresses, pkg)){ continue; }

            fillName(record);
            fillRecordOrigin(record);
            fillOriginCreatedDate(record);
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Gather the owners of the Properties whose address or owner changed
        Set<Id> parentAccountIds = new Set<Id>();
        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            if(addressKey(record) != addressKey((Customer_Property__c) ctx.oldMap.get(record.Id))){
                parentAccountIds.add(record.Property_Owner_Account__c);
            }
        }

        // Related Objects
        Map<String, Id> takenAddresses = findTakenAddresses(parentAccountIds);

        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            Customer_Property__c oldRecord = (Customer_Property__c) ctx.oldMap.get(record.Id);

            if(isMissingAddress(record, oldRecord, pkg))                  { continue; }
            if(isDuplicateAddress(record, oldRecord, takenAddresses, pkg)){ continue; }

            refreshName(record, oldRecord);
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        blockDelete(ctx.oldMap, pkg);
    }

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        Map<Id, SObject> updates = new Map<Id, SObject>();

        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            fillOriginRecordId(record, updates);
        }

        if(!updates.isEmpty()){
            update updates.values();
        }
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Properties that changed hands
        Set<Id> transferredIds = new Set<Id>();
        for(Customer_Property__c record : (List<Customer_Property__c>) ctx.newList){
            Customer_Property__c oldRecord = (Customer_Property__c) ctx.oldMap.get(record.Id);

            if(record.Property_Owner_Account__c != oldRecord.Property_Owner_Account__c){
                transferredIds.add(record.Id);
            }
        }

        if(!transferredIds.isEmpty()){
            clearUnitMemberships(transferredIds);
        }
    }
    public static void onAfterDelete(KJ_Tool_Package pkg){}
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
    // 5.1 Copy the sector from the owner Account
    private static void fillSector(Customer_Property__c record, Account parentAccount){
        if(record.Property_Sector__c == null){
            record.Property_Sector__c = parentAccount?.Account_Sector__c;
        }
    }
    // 5.2 Fill an empty address from the owner's Service Address
    // (compound address fields are read-only and null in before triggers, so use the component fields)
    private static void fillAddress(Customer_Property__c record, Account parentAccount){
        if(String.isBlank(record.Property_Address__Street__s) && String.isNotBlank(parentAccount?.Service_Address__Street__s)){
            record.Property_Address__Street__s      = parentAccount.Service_Address__Street__s;
            record.Property_Address__City__s        = parentAccount.Service_Address__City__s;
            record.Property_Address__StateCode__s   = parentAccount.Service_Address__StateCode__s;
            record.Property_Address__PostalCode__s  = parentAccount.Service_Address__PostalCode__s;
            record.Property_Address__CountryCode__s = parentAccount.Service_Address__CountryCode__s;
        }
    }
    // 5.3 Require a street. On update, only clearing it is blocked.
    private static Boolean isMissingAddress(Customer_Property__c record, Customer_Property__c oldRecord, KJ_Tool_Package pkg){
        if(String.isNotBlank(record.Property_Address__Street__s)){
            return false;
        }
        if(oldRecord != null && String.isBlank(oldRecord.Property_Address__Street__s)){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            NO_ADDRESS_ERROR,
            record
        ));
        return true;
    }
    // 5.4 Block a second Property with the same owner, street and zip. The first one in a batch wins.
    private static Boolean isDuplicateAddress(Customer_Property__c record, Customer_Property__c oldRecord, Map<String, Id> takenAddresses, KJ_Tool_Package pkg){
        String key = addressKey(record);

        if(oldRecord != null && key == addressKey(oldRecord)){
            return false;
        }
        if(!takenAddresses.containsKey(key)){
            takenAddresses.put(key, record.Id);
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            DUPLICATE_ADDRESS_ERROR,
            record
        ));
        return true;
    }
    // 5.5 Default the name to the street
    private static void fillName(Customer_Property__c record){
        if(String.isBlank(record.Name)){
            record.Name = record.Property_Address__Street__s.left(NAME_LENGTH);
        }
    }
    // 5.6 Keep a street name current when the street changes. A name someone typed is left alone.
    private static void refreshName(Customer_Property__c record, Customer_Property__c oldRecord){
        if(
            record.Property_Address__Street__s != oldRecord.Property_Address__Street__s &&
            String.isNotBlank(record.Property_Address__Street__s) &&
            record.Name == oldRecord.Name &&
            oldRecord.Name == oldRecord.Property_Address__Street__s?.left(NAME_LENGTH)
        ){
            record.Name = record.Property_Address__Street__s.left(NAME_LENGTH);
        }
    }
    // 5.7 Default the Record Origin to KJHC Salesforce V2
    private static void fillRecordOrigin(Customer_Property__c record){
        if(String.isBlank(record.Record_Origin__c)){
            record.Record_Origin__c = 'KJHC Salesforce V2';
        }
    }
    // 5.8 Default the Origin Created Date to the insert date
    private static void fillOriginCreatedDate(Customer_Property__c record){
        if(record.Origin_Created_Date__c == null){
            record.Origin_Created_Date__c = System.today();
        }
    }
    // 5.9 Default the Origin Record Id to the Salesforce Id (the Id only exists after insert)
    private static void fillOriginRecordId(Customer_Property__c record, Map<Id, SObject> updates){
        if(String.isBlank(record.Origin_Record_Id__c)){
            updates.put(record.Id, new Customer_Property__c(Id = record.Id, Origin_Record_Id__c = record.Id));
        }
    }
    // 5.10 Take the old owner's Memberships off the units when a Property changes hands
    private static void clearUnitMemberships(Set<Id> propertyIds){
        List<HVAC_Unit__c> toUpdate = new List<HVAC_Unit__c>();

        for(HVAC_Unit__c unit : [
            SELECT Customer_Property__r.Property_Owner_Account__c, Membership__r.Member_Account__c
            FROM HVAC_Unit__c
            WHERE Customer_Property__c IN :propertyIds AND Membership__c != null
        ]){
            if(unit.Membership__r.Member_Account__c != unit.Customer_Property__r.Property_Owner_Account__c){
                toUpdate.add(new HVAC_Unit__c(Id = unit.Id, Membership__c = null));
            }
        }

        if(!toUpdate.isEmpty()){
            update toUpdate;
        }
    }
    // 5.11 Block deletes of Properties that still have HVAC Units or Projects. Those lookups would be
    // cleared without a word. Jobs are already blocked by their Restrict lookup.
    private static void blockDelete(Map<Id, SObject> records, KJ_Tool_Package pkg){
        for(Customer_Property__c found : [
            SELECT Id,
                (SELECT Id FROM HVAC_Units__r LIMIT 1),
                (SELECT Id FROM Projects__r LIMIT 1)
            FROM Customer_Property__c
            WHERE Id IN :records.keySet()
        ]){
            if(!found.HVAC_Units__r.isEmpty() || !found.Projects__r.isEmpty()){
                pkg.result.addException(KJ_Tool_Exception.high(
                    KJ_Tool_Exception.Code.VALIDATION_ERROR,
                    RELATED_RECORDS_ERROR,
                    records.get(found.Id)
                ));
            }
        }
    }

    // Lookups
    // The Property of each Account that has exactly one. Used to fill a blank Property on Projects and Jobs.
    public static Map<Id, Customer_Property__c> findOnlyProperties(Set<Id> accountIds){
        Map<Id, Customer_Property__c> onlyProperties = new Map<Id, Customer_Property__c>();
        Set<Id> accountsWithSeveral = new Set<Id>();

        for(Customer_Property__c found : [
            SELECT Property_Owner_Account__c, Property_Sector__c, Property_Address__Street__s
            FROM Customer_Property__c
            WHERE Property_Owner_Account__c IN :accountIds
        ]){
            if(onlyProperties.put(found.Property_Owner_Account__c, found) != null){
                accountsWithSeveral.add(found.Property_Owner_Account__c);
            }
        }
        for(Id accountId : accountsWithSeveral){
            onlyProperties.remove(accountId);
        }

        return onlyProperties;
    }

    // Every address the given Accounts already have a Property at
    private static Map<String, Id> findTakenAddresses(Set<Id> accountIds){
        Map<String, Id> takenAddresses = new Map<String, Id>();

        if(accountIds.isEmpty()){
            return takenAddresses;
        }
        for(Customer_Property__c found : [
            SELECT Property_Owner_Account__c, Property_Address__Street__s, Property_Address__PostalCode__s
            FROM Customer_Property__c
            WHERE Property_Owner_Account__c IN :accountIds
        ]){
            takenAddresses.put(addressKey(found), found.Id);
        }
        return takenAddresses;
    }

    // Owner, street and 5 digit zip, ignoring case and extra spaces
    private static String addressKey(Customer_Property__c record){
        String street = String.isBlank(record.Property_Address__Street__s) ? '' : record.Property_Address__Street__s.normalizeSpace().toLowerCase();
        String zip    = String.isBlank(record.Property_Address__PostalCode__s) ? '' : record.Property_Address__PostalCode__s.trim().left(5);

        return record.Property_Owner_Account__c + '|' + street + '|' + zip;
    }
}
