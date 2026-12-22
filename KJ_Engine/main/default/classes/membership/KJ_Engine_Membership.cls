/*
*   File: KJ_Engine_Membership.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 10/2/2026
*   Description: This class is built to hold the operations needed for the Membership object.
*                One Membership covers one HVAC Unit, so an Account can hold several at once.
*
*   Index:
*       Constants                   private
*       Static Methods              public + private
*           Triggered methods
*           Called methods          numbered to match section 5 of KJ_Engine_Membership.md
*/
public with sharing class KJ_Engine_Membership {

    //*-- Constants -------------------------------------------------------------------------------
    private static final String NO_ACCOUNT_ERROR   = 'No Member Account. Member Account required.';
    private static final String INVALID_TERM_ERROR = 'Membership expiration is before (or the same as) membership start.';

    //*-- Static Methods --------------------------------------------------------------------------
    // Triggered methods
    public static void onBeforeInsert(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Membership__c record : (List<Membership__c>) ctx.newList){
            if(isMissingAccount(record, null, pkg)){ continue; }

            fillStartDate(record);
            fillExpirationDate(record);

            if(hasInvalidTerm(record, null, pkg)){ continue; }
        }
    }
    public static void onBeforeUpdate(KJ_Tool_Package pkg){
        KJ_Tool_TriggerContext ctx = pkg.triggerContext;

        for(Membership__c record : (List<Membership__c>) ctx.newList){
            Membership__c oldRecord = (Membership__c) ctx.oldMap.get(record.Id);

            if(isMissingAccount(record, oldRecord, pkg)){ continue; }

            moveExpiration(record, oldRecord);

            if(hasInvalidTerm(record, oldRecord, pkg)){ continue; }
        }
    }
    public static void onBeforeDelete(KJ_Tool_Package pkg){}

    public static void onAfterInsert(KJ_Tool_Package pkg){}
    public static void onAfterUpdate(KJ_Tool_Package pkg){}
    public static void onAfterDelete(KJ_Tool_Package pkg){}
    public static void onAfterUndelete(KJ_Tool_Package pkg){}

    // Called methods
    // 5.1 Require the member Account. On update, only clearing it is blocked.
    private static Boolean isMissingAccount(Membership__c record, Membership__c oldRecord, KJ_Tool_Package pkg){
        if(record.Member_Account__c != null || (oldRecord != null && oldRecord.Member_Account__c == null)){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            NO_ACCOUNT_ERROR,
            record
        ));
        return true;
    }
    // 5.2 Default the start date to today
    private static void fillStartDate(Membership__c record){
        if(record.Membership_Start_Date__c == null){
            record.Membership_Start_Date__c = System.today();
        }
    }
    // 5.3 Default the expiration to one year after the start
    private static void fillExpirationDate(Membership__c record){
        if(record.Membership_Expiration_Date__c == null){
            record.Membership_Expiration_Date__c = record.Membership_Start_Date__c.addYears(1);
        }
    }
    // 5.4 Move a one year expiration along with the start date. An expiration someone chose is left alone.
    private static void moveExpiration(Membership__c record, Membership__c oldRecord){
        if(
            record.Membership_Start_Date__c != null &&
            record.Membership_Start_Date__c != oldRecord.Membership_Start_Date__c &&
            record.Membership_Expiration_Date__c == oldRecord.Membership_Expiration_Date__c &&
            oldRecord.Membership_Expiration_Date__c == oldRecord.Membership_Start_Date__c?.addYears(1)
        ){
            record.Membership_Expiration_Date__c = record.Membership_Start_Date__c.addYears(1);
        }
    }
    // 5.5 Require the expiration to be after the start
    private static Boolean hasInvalidTerm(Membership__c record, Membership__c oldRecord, KJ_Tool_Package pkg){
        if(
            record.Membership_Start_Date__c == oldRecord?.Membership_Start_Date__c &&
            record.Membership_Expiration_Date__c == oldRecord?.Membership_Expiration_Date__c
        ){
            return false;
        }
        if(!(record.Membership_Expiration_Date__c <= record.Membership_Start_Date__c)){
            return false;
        }

        pkg.result.addException(KJ_Tool_Exception.high(
            KJ_Tool_Exception.Code.VALIDATION_ERROR,
            INVALID_TERM_ERROR,
            record
        ));
        return true;
    }
}
