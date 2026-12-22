/*
*   File: KJ_Engine_HvacUnit.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/2/2026
*   Description: This class is built to hold the operations needed for the HVAC Unit object
*
*   Index:
*       Constants                   private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_HvacUnit.md
*           Lookups                 findCoveredUnits, findPropertiesWithMembership
*/
public with sharing class KJ_Engine_HvacUnit {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_PROPERTY_ERROR           = 'No Customer Property. Customer Property required.';
    private static final String FUTURE_BIRTHDATE_ERROR      = 'Unit birthdate is in the future.';
    private static final String MISMATCHED_MEMBERSHIP_ERROR = 'Membership account does not match the unit\'s property owner account.';
    private static final String SHARED_MEMBERSHIP_ERROR     = 'This Membership already covers another HVAC Unit. Each unit needs its own.';
    private static final String PACKAGE_UNIT                = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.UnitType.PACKAGE_UNIT);
    private static final String SPLIT_SYSTEM                = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.UnitType.SPLIT_SYSTEM);
    private static final String NO_MEMBERSHIP               = KJ_Model_Picklist.mapToString(KJ_Model_Picklist.MembershipTier.NO_MEMBERSHIP);

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        validateAndFill(pkg);

        for(HVAC_Unit__c record : (List<HVAC_Unit__c>) pkg.triggerContext.newList){
            fillRecordOrigin(record);
            fillOriginCreatedDate(record);
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        validateAndFill(pkg);
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){}

    public static void onAfterInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        Map<Id, SObject> updates = new Map<Id, SObject>();

        for(HVAC_Unit__c record : (List<HVAC_Unit__c>) ctx.newList){
            fillOriginRecordId(record, updates);
        }

        if(!updates.isEmpty()){
            update updates.values();
        }
    }
    public static void onAfterUpdate(KJ_Tool_Package pkg){}
    public static void onAfterDelete(KJ_Tool_Package pkg){}
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // The steps insert and update share. On insert there's no old record, so every check runs.
    private static void validateAndFill(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        // Gather parent Ids of the units whose Membership or Property changed
        Set<Id> unitPropertyIds   = new Set<Id>();
        Set<Id> unitMembershipIds = new Set<Id>();
        for(HVAC_Unit__c record : (List<HVAC_Unit__c>) ctx.newList){
            HVAC_Unit__c oldRecord = (HVAC_Unit__c) ctx.oldMap?.get(record.Id);

            if(record.Membership__c != null && membershipOrPropertyChanged(record, oldRecord)){
                unitPropertyIds.add(record.Customer_Property__c);
                unitMembershipIds.add(record.Membership__c);
            }
        }

        // Related Objects
        Map<Id, Customer_Property__c> unitProperties = new Map<Id, Customer_Property__c>();
        Map<Id, Membership__c> unitMemberships       = new Map<Id, Membership__c>();
        Map<Id, Id> coveredUnits                     = new Map<Id, Id>();
        if(!unitMembershipIds.isEmpty()){
            unitProperties = new Map<Id, Customer_Property__c>([
                SELECT Property_Owner_Account__c
                FROM Customer_Property__c
                WHERE Id IN :unitPropertyIds
            ]);
            unitMemberships = new Map<Id, Membership__c>([
                SELECT Member_Account__c
                FROM Membership__c
                WHERE Id IN :unitMembershipIds
            ]);
            coveredUnits = findCoveredUnits(unitMembershipIds);
        }

        for(HVAC_Unit__c record : (List<HVAC_Unit__c>) ctx.newList){
            HVAC_Unit__c oldRecord = (HVAC_Unit__c) ctx.oldMap?.get(record.Id);

            // Related Objects (null when not linked)
            Customer_Property__c unitProperty = unitProperties.get(record.Customer_Property__c);
            Membership__c unitMembership      = unitMemberships.get(record.Membership__c);

            if(isMissingProperty(record, oldRecord, pkg))                                    { continue; }
            if(hasFutureBirthdate(record, oldRecord, pkg))                                   { continue; }
            if(hasMismatchedMembership(record, oldRecord, unitProperty, unitMembership, pkg)){ continue; }
            if(hasSharedMembership(record, oldRecord, coveredUnits, pkg))                    { continue; }

            fillUnitType(record);
        }
    }

    // Called methods
    // 5.1 Require a Customer Property. On update, only clearing it is blocked.
    private static Boolean isMissingProperty(HVAC_Unit__c record, HVAC_Unit__c oldRecord, KJ_Tool_Package pkg){
        if(record.Customer_Property__c != null || (oldRecord != null && oldRecord.Customer_Property__c == null)){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            NO_PROPERTY_ERROR,
            record
        ));
        return true;
    }
    // 5.2 Block a birthdate in the future
    private static Boolean hasFutureBirthdate(HVAC_Unit__c record, HVAC_Unit__c oldRecord, KJ_Tool_Package pkg){
        if(record.Unit_Birthdate__c == oldRecord?.Unit_Birthdate__c || !(record.Unit_Birthdate__c > System.today())){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            FUTURE_BIRTHDATE_ERROR,
            record
        ));
        return true;
    }
    // 5.3 Require the Membership to belong to the Property's owner
    private static Boolean hasMismatchedMembership(HVAC_Unit__c record, HVAC_Unit__c oldRecord, Customer_Property__c unitProperty, Membership__c unitMembership, KJ_Tool_Package pkg){
        if(
            record.Membership__c == null ||
            !membershipOrPropertyChanged(record, oldRecord) ||
            unitMembership?.Member_Account__c == unitProperty?.Property_Owner_Account__c
        ){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            MISMATCHED_MEMBERSHIP_ERROR,
            record
        ));
        return true;
    }
    // 5.4 One Membership per unit. The first unit in a batch wins.
    private static Boolean hasSharedMembership(HVAC_Unit__c record, HVAC_Unit__c oldRecord, Map<Id, Id> coveredUnits, KJ_Tool_Package pkg){
        if(record.Membership__c == null || record.Membership__c == oldRecord?.Membership__c){
            return false;
        }
        if(!coveredUnits.containsKey(record.Membership__c)){
            coveredUnits.put(record.Membership__c, record.Id);
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            SHARED_MEMBERSHIP_ERROR,
            record
        ));
        return true;
    }
    // 5.5 Read the unit type from the components that are filled in. A condenser with a furnace or an
    // evaporator coil is a split system. A condenser alone could be a mini split, so it's left blank.
    private static void fillUnitType(HVAC_Unit__c record){
        if(record.Unit_Type__c != null){
            return;
        }

        if(hasNumber(record.Package_Unit_Model_Number__c, record.Package_Unit_Serial_Number__c)){
            record.Unit_Type__c = PACKAGE_UNIT;
        }
        else if(
            hasNumber(record.Condenser_Model_Number__c, record.Condenser_Serial_Number__c) && (
                hasNumber(record.Furnace_Model_Number__c, record.Furnace_Serial_Number__c) ||
                hasNumber(record.Evaporator_Coil_Model_Number__c, record.Evaporator_Coil_Serial_Number__c)
            )
        ){
            record.Unit_Type__c = SPLIT_SYSTEM;
        }
    }
    // 5.6 Default the Record Origin to KJHC Salesforce V2
    private static void fillRecordOrigin(HVAC_Unit__c record){
        if(String.isBlank(record.Record_Origin__c)){
            record.Record_Origin__c = 'KJHC Salesforce V2';
        }
    }
    // 5.7 Default the Origin Created Date to the insert date
    private static void fillOriginCreatedDate(HVAC_Unit__c record){
        if(record.Origin_Created_Date__c == null){
            record.Origin_Created_Date__c = System.today();
        }
    }
    // 5.8 Default the Origin Record Id to the Salesforce Id (the Id only exists after insert)
    private static void fillOriginRecordId(HVAC_Unit__c record, Map<Id, SObject> updates){
        if(String.isBlank(record.Origin_Record_ID__c)){
            updates.put(record.Id, new HVAC_Unit__c(Id = record.Id, Origin_Record_ID__c = record.Id));
        }
    }

    // Lookups
    // Customer Properties with at least one unit on a current Membership. Used to flag Kinty Club Jobs.
    public static Set<Id> findPropertiesWithMembership(Set<Id> propertyIds){
        Set<Id> foundIds = new Set<Id>();

        for(HVAC_Unit__c unit : [
            SELECT Customer_Property__c
            FROM HVAC_Unit__c
            WHERE Customer_Property__c IN :propertyIds
                AND Membership__r.Membership_Start_Date__c <= TODAY
                AND Membership__r.Membership_Expiration_Date__c >= TODAY
                AND Membership__r.Membership_Tier__c != :NO_MEMBERSHIP
        ]){
            foundIds.add(unit.Customer_Property__c);
        }
        return foundIds;
    }

    // The unit each Membership is already on
    private static Map<Id, Id> findCoveredUnits(Set<Id> membershipIds){
        Map<Id, Id> coveredUnits = new Map<Id, Id>();

        for(HVAC_Unit__c unit : [
            SELECT Membership__c
            FROM HVAC_Unit__c
            WHERE Membership__c IN :membershipIds
        ]){
            coveredUnits.put(unit.Membership__c, unit.Id);
        }
        return coveredUnits;
    }

    private static Boolean membershipOrPropertyChanged(HVAC_Unit__c record, HVAC_Unit__c oldRecord){
        return record.Membership__c != oldRecord?.Membership__c
            || record.Customer_Property__c != oldRecord?.Customer_Property__c;
    }

    private static Boolean hasNumber(String modelNumber, String serialNumber){
        return String.isNotBlank(modelNumber) || String.isNotBlank(serialNumber);
    }
}
