/* 
*   File: KJ_Model_Picklist.cls
*   Authors: Slate Thompson (Slate@kintyjones.com)
*   Created: 9/2/2026
*   Description: This class provides a proxy for picklist values via enums, and methods for mapping and stringification.
*
*   Index:
*       Sector                      public
*       Territory                   public
*       Record Origin               public
*       Account Status              public
*       Contact Method              public
*       Project Status              public
*       Job Status                  public
*       Service Type                public
*       Membership Tier             public
*       Unit Type                   public
*/

public with sharing class KJ_Model_Picklist {
    //*-- Sector ----------------------------------------------------------------------------------
    public enum Sector {
        RESIDENTIAL,
        COMMERCIAL,
        OTHER,
        UNKNOWN
    }
    public static Sector mapToSector(String sectorValue){
        if(String.isBlank(sectorValue)) { return Sector.UNKNOWN; }
        switch on sectorValue.toUpperCase() {
            when 'RESIDENTIAL'  { return Sector.RESIDENTIAL; }
            when 'COMMERCIAL'   { return Sector.COMMERCIAL; }
            when 'OTHER'        { return Sector.OTHER; }
            when else           { return Sector.UNKNOWN; }
        }
    }
    public static String mapToString(Sector sectorValue){
        switch on sectorValue {
            when RESIDENTIAL    { return 'Residential'; }
            when COMMERCIAL     { return 'Commercial'; }
            when OTHER          { return 'Other'; }
            when else           { return null; }
        }
    }

    //*-- Territory -------------------------------------------------------------------------------
    public enum Territory {
        NWA,
        TULSA,
        UNKNOWN
    }
    // River Valley was folded into NWA, so legacy 'River Valley' values map there
    public static Territory mapToTerritory(String territoryValue){
        if(String.isBlank(territoryValue)) { return Territory.UNKNOWN; }
        switch on territoryValue.toUpperCase() {
            when 'NWA', 'RIVER VALLEY'  { return Territory.NWA; }
            when 'TULSA'                { return Territory.TULSA; }
            when else                   { return Territory.UNKNOWN; }
        }
    }
    public static String mapToString(Territory territoryValue){
        switch on territoryValue {
            when NWA            { return 'NWA'; }
            when TULSA          { return 'Tulsa'; }
            when else           { return null; }
        }
    }

    //*-- Record Origin ---------------------------------------------------------------------------
    public enum RecordOrigin {
        FIELDPULSE,
        QBO,
        GRAVITY_FORMS,
        LSA,
        MANUAL,
        UNKNOWN
    }
    public static RecordOrigin mapToRecordOrigin(String originValue){
        if(String.isBlank(originValue)) { return RecordOrigin.UNKNOWN; }
        switch on originValue.toUpperCase() {
            when 'FIELDPULSE'       { return RecordOrigin.FIELDPULSE; }
            when 'QBO'              { return RecordOrigin.QBO; }
            when 'GRAVITY FORMS'    { return RecordOrigin.GRAVITY_FORMS; }
            when 'LSA'              { return RecordOrigin.LSA; }
            when 'MANUAL'           { return RecordOrigin.MANUAL; }
            when else               { return RecordOrigin.UNKNOWN; }
        }
    }
    public static String mapToString(RecordOrigin originValue){
        switch on originValue {
            when FIELDPULSE     { return 'FieldPulse'; }
            when QBO            { return 'QBO'; }
            when GRAVITY_FORMS  { return 'Gravity Forms'; }
            when LSA            { return 'LSA'; }
            when MANUAL         { return 'Manual'; }
            when else           { return null; }
        }
    }
    
    //*-- Account Status --------------------------------------------------------------------------
    public enum AccountStatus { 
        UNKNOWN,
        LEAD,
        CURRENT_CUSTOMER, 
        LOST 
    }
    public static AccountStatus mapToAccountStatus(String statusValue){
        if(String.isBlank(statusValue)) { return AccountStatus.UNKNOWN; }
        switch on statusValue.toUpperCase() {
            when 'LEAD'              { return AccountStatus.LEAD; }
            when 'CURRENT CUSTOMER'  { return AccountStatus.CURRENT_CUSTOMER; }
            when 'LOST'              { return AccountStatus.LOST; }
            when else                { return AccountStatus.UNKNOWN; }
        }
    }
    public static String mapToString(AccountStatus statusValue){
        switch on statusValue {
            when LEAD               { return 'Lead'; }
            when CURRENT_CUSTOMER    { return 'Current Customer'; }
            when LOST               { return 'Lost'; }
            when else               { return null; }
        }
    }

    //*-- Contact Method --------------------------------------------------------------------------
    public enum ContactMethod {
        PHONE,
        EMAIL,
        UNKNOWN
    }
    public static ContactMethod mapToContactMethod(String contactMethodValue) {
        if(String.isBlank(contactMethodValue)) { return ContactMethod.UNKNOWN; }
        switch on contactMethodValue.toUpperCase() {
            when 'PHONE'    { return ContactMethod.PHONE; }
            when 'EMAIL'    { return ContactMethod.EMAIL; }
            when else    { return ContactMethod.UNKNOWN; }
        }
    }
    public static String mapToString(ContactMethod contactMethodValue) {
        switch on contactMethodValue {
            when PHONE    { return 'Phone'; }
            when EMAIL    { return 'Email'; }
            when else     { return null; }
        }
    }

    //*-- Project Status --------------------------------------------------------------------------
    // 'New' is NEW_PROJECT because new is a reserved word
    public enum ProjectStatus {
        NEW_PROJECT,
        PLANNING,
        PENDING,
        IN_PROGRESS,
        COMPLETED,
        CANCELED,
        UNKNOWN
    }
    public static ProjectStatus mapToProjectStatus(String statusValue){
        if(String.isBlank(statusValue)) { return ProjectStatus.UNKNOWN; }
        switch on statusValue.toUpperCase() {
            when 'NEW'          { return ProjectStatus.NEW_PROJECT; }
            when 'PLANNING'     { return ProjectStatus.PLANNING; }
            when 'PENDING'      { return ProjectStatus.PENDING; }
            when 'IN PROGRESS'  { return ProjectStatus.IN_PROGRESS; }
            when 'COMPLETED'    { return ProjectStatus.COMPLETED; }
            when 'CANCELED'     { return ProjectStatus.CANCELED; }
            when else           { return ProjectStatus.UNKNOWN; }
        }
    }
    public static String mapToString(ProjectStatus statusValue){
        switch on statusValue {
            when NEW_PROJECT  { return 'New'; }
            when PLANNING     { return 'Planning'; }
            when PENDING      { return 'Pending'; }
            when IN_PROGRESS  { return 'In Progress'; }
            when COMPLETED    { return 'Completed'; }
            when CANCELED     { return 'Canceled'; }
            when else         { return null; }
        }
    }

    //*-- Job Status ------------------------------------------------------------------------------
    public enum JobStatus {
        NEEDS_SCHEDULING,
        SCHEDULED,
        ON_THE_WAY,
        IN_PROGRESS,
        PENDING,
        COMPLETED,
        CANCELED,
        CANNOT_COMPLETE,
        UNKNOWN
    }
    public static JobStatus mapToJobStatus(String statusValue){
        if(String.isBlank(statusValue)) { return JobStatus.UNKNOWN; }
        switch on statusValue.toUpperCase() {
            when 'NEEDS SCHEDULING'  { return JobStatus.NEEDS_SCHEDULING; }
            when 'SCHEDULED'         { return JobStatus.SCHEDULED; }
            when 'ON THE WAY'        { return JobStatus.ON_THE_WAY; }
            when 'IN PROGRESS'       { return JobStatus.IN_PROGRESS; }
            when 'PENDING'           { return JobStatus.PENDING; }
            when 'COMPLETED'         { return JobStatus.COMPLETED; }
            when 'CANCELED'          { return JobStatus.CANCELED; }
            when 'CANNOT COMPLETE'   { return JobStatus.CANNOT_COMPLETE; }
            when else                { return JobStatus.UNKNOWN; }
        }
    }
    public static String mapToString(JobStatus statusValue){
        switch on statusValue {
            when NEEDS_SCHEDULING  { return 'Needs Scheduling'; }
            when SCHEDULED         { return 'Scheduled'; }
            when ON_THE_WAY        { return 'On The Way'; }
            when IN_PROGRESS       { return 'In Progress'; }
            when PENDING           { return 'Pending'; }
            when COMPLETED         { return 'Completed'; }
            when CANCELED          { return 'Canceled'; }
            when CANNOT_COMPLETE   { return 'Cannot Complete'; }
            when else              { return null; }
        }
    }

    //*-- Service Type ----------------------------------------------------------------------------
    public enum ServiceType {
        DIAGNOSTIC,
        QUOTE,
        MAINTENANCE,
        REPAIR,
        REPLACEMENT,
        INSTALL,
        OTHER,
        UNKNOWN
    }
    public static ServiceType mapToServiceType(String serviceTypeValue){
        if(String.isBlank(serviceTypeValue)) { return ServiceType.UNKNOWN; }
        switch on serviceTypeValue.toUpperCase() {
            when 'DIAGNOSTIC'   { return ServiceType.DIAGNOSTIC; }
            when 'QUOTE'        { return ServiceType.QUOTE; }
            when 'MAINTENANCE'  { return ServiceType.MAINTENANCE; }
            when 'REPAIR'       { return ServiceType.REPAIR; }
            when 'REPLACEMENT'  { return ServiceType.REPLACEMENT; }
            when 'INSTALL'      { return ServiceType.INSTALL; }
            when 'OTHER'        { return ServiceType.OTHER; }
            when else           { return ServiceType.UNKNOWN; }
        }
    }
    public static String mapToString(ServiceType serviceTypeValue){
        switch on serviceTypeValue {
            when DIAGNOSTIC   { return 'Diagnostic'; }
            when QUOTE        { return 'Quote'; }
            when MAINTENANCE  { return 'Maintenance'; }
            when REPAIR       { return 'Repair'; }
            when REPLACEMENT  { return 'Replacement'; }
            when INSTALL      { return 'Install'; }
            when OTHER        { return 'Other'; }
            when else         { return null; }
        }
    }

    //*-- Membership Tier -------------------------------------------------------------------------
    public enum MembershipTier {
        BASECAMP,
        ASCENT,
        SUMMIT,
        NO_MEMBERSHIP,
        UNKNOWN
    }
    public static MembershipTier mapToMembershipTier(String tierValue){
        if(String.isBlank(tierValue)) { return MembershipTier.UNKNOWN; }
        switch on tierValue.toUpperCase() {
            when 'BASECAMP'       { return MembershipTier.BASECAMP; }
            when 'ASCENT'         { return MembershipTier.ASCENT; }
            when 'SUMMIT'         { return MembershipTier.SUMMIT; }
            when 'NO MEMBERSHIP'  { return MembershipTier.NO_MEMBERSHIP; }
            when else             { return MembershipTier.UNKNOWN; }
        }
    }
    public static String mapToString(MembershipTier tierValue){
        switch on tierValue {
            when BASECAMP       { return 'Basecamp'; }
            when ASCENT         { return 'Ascent'; }
            when SUMMIT         { return 'Summit'; }
            when NO_MEMBERSHIP  { return 'No Membership'; }
            when else           { return null; }
        }
    }

    //*-- Unit Type -------------------------------------------------------------------------------
    public enum UnitType {
        SPLIT_SYSTEM,
        PACKAGE_UNIT,
        MINI_SPLIT,
        UNKNOWN
    }
    public static UnitType mapToUnitType(String unitTypeValue){
        if(String.isBlank(unitTypeValue)) { return UnitType.UNKNOWN; }
        switch on unitTypeValue.toUpperCase() {
            when 'SPLIT SYSTEM'  { return UnitType.SPLIT_SYSTEM; }
            when 'PACKAGE UNIT'  { return UnitType.PACKAGE_UNIT; }
            when 'MINI SPLIT'    { return UnitType.MINI_SPLIT; }
            when else            { return UnitType.UNKNOWN; }
        }
    }
    public static String mapToString(UnitType unitTypeValue){
        switch on unitTypeValue {
            when SPLIT_SYSTEM  { return 'Split System'; }
            when PACKAGE_UNIT  { return 'Package Unit'; }
            when MINI_SPLIT    { return 'Mini Split'; }
            when else          { return null; }
        }
    }
}
