# Contact
Owner: Slate Thompson
Status: stable
Last verified: 2026-10-30
Verified against: kjhc-v2-sf@master ad92d8b

Business-level page: `kjhc-docs:platforms/salesforce/data-model/contact.md`. Framework: [architecture.md](../architecture.md).

## Classes

| Layer | Class | Path |
|---|---|---|
| Trigger | `KJ_Dispatch_ContactTrigger` | `KJ_Dispatch/main/default/triggers/` |
| Controller | `KJ_Dispatch_Contact` | `KJ_Dispatch/main/default/classes/controllers/` |
| Engine | `KJ_Engine_Contact` | `KJ_Engine/main/default/classes/contact/` |
| Model | `KJ_Model_Contact` | `KJ_Model/main/default/classes/` |
| Picklists | `KJ_Model_Picklist` (`Sector`, `ContactMethod`, `RecordOrigin`) | `KJ_Model/main/default/classes/` |
| Metadata | `Contact` (13 custom fields) | `KJ_Model/main/default/objects/Contact/` |

## Entry points
- **Trigger:** `KJ_Dispatch_ContactTrigger`.
- **Called operations:** none.

## Automations
All in `KJ_Engine_Contact`.

| Event | What happens |
|---|---|
| Before insert | **Validation:** at least one of `Phone`, `Email` or `MailingStreet` is required. Otherwise a HIGH `VALIDATION_ERROR` is added on the record. |
| Before insert | `Contact_Method_Preference__c` is set when blank and exactly one of Phone/Email is present: `'Phone'` or `'Email'` |
| Before insert | `Contact_Sector__c` is copied from `Account.Account_Sector__c` when blank and `AccountId` is set |
| Before insert | `Record_Origin__c` = `'KJHC Salesforce V2'` when blank |
| Before insert | `Origin_Created_Date__c` = today when blank |
| After insert | `Origin_Record_Id__c` = the record's Salesforce Id when blank (the Id only exists after insert, so this is one extra update per batch) |
| After insert | `Account.Account_Primary_Contact__c` is set to this Contact when blank on the parent Account. The first Contact in the batch wins. |
| Before update, delete; after update, delete, undelete | None |

## Model
`KJ_Model_Contact` field groups: `VITAL_DATA` (`Id`, `FirstName`, `LastName`, `AccountId`, `Role__c`, `Contact_Sector__c`), `NOTES_DATA`, `COMMERCIAL_DATA` (`Department`), `CONTACT_DATA`, `LOCATION_DATA` (Mailing fields), `METADATA_DATA` (`Archived__c`, `OwnerId`, `CreatedById`, `LastModifiedById`, `Record_Origin__c`, `Origin_Record_Id__c`, `Origin_Created_Date__c`, `Origin_Account_Id__c`, `FieldPulse_Contact_Id__c`, `Merged_Customer_Id__c`).

FieldPulse has no contact record of its own. The person lives on the FieldPulse customer (`first_name`, `last_name`, `email`, `phone`, plus `secondary_*` for a second person), checked live 2026-12-10. So a Contact's FieldPulse identity and merges come from the customer:
- `FieldPulse_Contact_Id__c` is an external ID (indexed, not unique), like `FieldPulse_Account_Id__c`. `TODO(slate): Does it hold the FieldPulse customer id, and what do secondary contacts carry?`
- `Merged_Customer_Id__c` mirrors FieldPulse's `merged_customer_id`, same as on Account. On the Contact of a customer that lost a FieldPulse merge it holds the surviving customer's FieldPulse Id. External ID, not unique.
- `Archived__c` is a checkbox, default false, same as on Account. Nothing sets it yet.

- `accountName` comes from `Account.Name`. Callers add `PARENT_FIELD_PATHS` (`'Account.Name'`) to their SOQL alongside `getFields()`.
- `toRecord()` leaves out `accountName`.

## Tests

| Test class | Methods |
|---|---|
| `KJ_Dispatch_Contact_Test` | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath`, `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath`, `insert_ContactMethodValidation_MixedPath`, `contactTrigger_BulkBatch_HappyPath` |
| `KJ_Model_Contact_Test` | `build_FromRecordAndDefaults_HappyPath`, `buildAll_AndById_HappyPath`, `toRecord_SkipsUnsetValues_HappyPath`, `setters_RoundTripThroughDatabase_HappyPath` |

## Status
Stable.

## Gaps
- Validation and defaults run on insert only.
- `'Phone'` and `'Email'` are hardcoded in the engine instead of using `KJ_Model_Picklist.mapToString(ContactMethod)`.
- `Archived__c`, `Merged_Customer_Id__c` and the external ID flag on `FieldPulse_Contact_Id__c` were deployed to dev on 2026-12-10 with `KJ_Model_Contact` and its test (88/88 local tests). Not in prod.
- Access in dev, granted 2026-12-10 in the org (not in source):
  - `FieldPulse_Sync` has Contact Read, Create, Edit and View All, with no Delete and no Modify All, the same as its Account access. It has Read/Edit on all 28 permissionable Contact fields (`MailingAddress` covers the mailing components). `Contact_Sector__c` is required, so it needs no field access.
  - System Administrator has Read/Edit on `Archived__c` and `Merged_Customer_Id__c`.
- Prod has neither the fields nor this access.
- `toRecord()` always writes `Archived__c` (default false), like `DoNotCall` and `HasOptedOutOfEmail`. A partial model used for an update would un-archive the Contact.
- No engine logic uses `Archived__c` or `Merged_Customer_Id__c` yet, and Contact has no `archive` operation.
