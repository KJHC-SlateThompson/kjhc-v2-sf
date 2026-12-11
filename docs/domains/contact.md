# Contact
Owner: Slate Thompson
Status: stable
Last verified: 2026-12-10
Verified against: kjhc-v2-sf@feature/merge-safe-delete-guard

Business-level page: `kjhc-docs:platforms/salesforce/data-model/contact.md`. Framework: [architecture.md](../architecture.md). Engine detail: [KJ_Engine_Contact.md](../../KJ_Engine/main/default/classes/contact/KJ_Engine_Contact.md).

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
- **Trigger:** every DML on Contact goes through `KJ_Dispatch_ContactTrigger`.
- **Called operation:** `KJ_Dispatch_Contact.archive(pkg)`. The data bundle entries hold `KJ_Model_Contact` values. The engine sets `Archived__c = true` on each and updates only that field. A non-Contact entry gets a HIGH `MISSING_DATA` and is skipped. With no Contact entries, it adds a HIGH `MISSING_DATA` exception.

## Automations
All in `KJ_Engine_Contact`.

| Event | What happens |
|---|---|
| Before insert | **Validation:** at least one of `Phone`, `Email` or `MailingStreet` is required. Otherwise a HIGH `VALIDATION_ERROR` is added on the record. |
| Before insert | `Contact_Method_Preference__c` is set when blank and exactly one of Phone/Email is present: `Phone` or `Email`, from `KJ_Model_Picklist.mapToString(ContactMethod)` |
| Before insert | `Contact_Sector__c` is copied from `Account.Account_Sector__c` when blank and `AccountId` is set |
| Before insert | `Record_Origin__c` = `'KJHC Salesforce V2'` when blank |
| Before insert | `Origin_Created_Date__c` = today when blank |
| Before insert | `Archived__c` = true when `Merged_Customer_Id__c` is set (FieldPulse merge, below) |
| Before update | **Validation:** when `Phone`, `Email` or `MailingStreet` changed and none is left, a HIGH `VALIDATION_ERROR` is added on the record. Edits that leave all three alone aren't checked. |
| Before update | `Archived__c` = true when `Merged_Customer_Id__c` changed to a value (FieldPulse merge, below) |
| After insert | `Account.Account_Primary_Contact__c` is set to this Contact when blank on the parent Account. The first Contact in the batch wins. |
| After insert | `Origin_Record_Id__c` = the record's Salesforce Id when blank (the Id only exists after insert, so this is one extra update per batch) |
| Before delete | Notes Contacts that are the primary contact on a Project (`Projects__r`). Jobs already block the delete through the Restrict lookup `Job__c.Primary_Contact__c`. |
| After delete | Adds a HIGH `VALIDATION_ERROR` to the Contacts noted in before delete, unless `MasterRecordId` is set. A merge loser's children move to the master, so merges go through. |
| After update, after undelete | None |

### FieldPulse merge
FieldPulse has no contact record of its own. The person lives on the FieldPulse customer (`first_name`, `last_name`, `email`, `phone`, plus `secondary_*` for a second person), checked live 2026-12-10. A customer merge is the contact merge: the losing customer gets `merged_customer_id` (the surviving customer's FieldPulse Id) and is soft-deleted.

The sync is to write that Id to the losing customer's Contact as `Merged_Customer_Id__c`. `UNVERIFIED`: the Contact mapping isn't built in `kjhc-fp-sf-sync` yet.

Before insert/update, the losing Contact is archived (`Archived__c = true`). It isn't deleted, and it keeps `Merged_Customer_Id__c` and its related records.

## Model
`KJ_Model_Contact` field groups: `VITAL_DATA` (`Id`, `FirstName`, `LastName`, `AccountId`, `Role__c`, `Contact_Sector__c`), `NOTES_DATA`, `COMMERCIAL_DATA` (`Department`), `CONTACT_DATA`, `LOCATION_DATA` (Mailing fields), `METADATA_DATA` (`Archived__c`, `OwnerId`, `CreatedById`, `LastModifiedById`, `Record_Origin__c`, `Origin_Record_Id__c`, `Origin_Created_Date__c`, `Origin_Account_Id__c`, `FieldPulse_Contact_Id__c`, `Merged_Customer_Id__c`).

- `FieldPulse_Contact_Id__c` is an external ID (indexed, not unique), like `FieldPulse_Account_Id__c`. `TODO(slate): Does it hold the FieldPulse customer id, and what do secondary contacts carry?`
- `Merged_Customer_Id__c` mirrors FieldPulse's `merged_customer_id`, same as on Account. External ID, not unique.
- `Archived__c` is a checkbox, default false, same as on Account.
- `accountName` comes from `Account.Name`. Callers add `PARENT_FIELD_PATHS` (`'Account.Name'`) to their SOQL alongside `getFields()`.
- `toRecord()` leaves out `accountName`.

## Tests

| Test class | Methods |
|---|---|
| `KJ_Dispatch_Contact_Test` | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath`, `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath`, `insert_ContactMethodValidation_MixedPath`, `update_ContactMethodValidation_MixedPath`, `delete_RelatedRecordGuard_MixedPath`, `merge_LoserWithRelatedRecords_HappyPath`, `merge_FieldPulseMergeArchivesLoser_HappyPath`, `archive_HappyAndFailPaths`, `contactTrigger_BulkBatch_HappyPath` |
| `KJ_Model_Contact_Test` | `build_FromRecordAndDefaults_HappyPath`, `buildAll_AndById_HappyPath`, `toRecord_SkipsUnsetValues_HappyPath`, `setters_RoundTripThroughDatabase_HappyPath` |

## Status
Stable. Trigger pipeline, automations, model and `archive` are built and tested.

## Gaps
- Deployed to dev on 2026-12-10: `Archived__c`, `Merged_Customer_Id__c`, the external ID flag on `FieldPulse_Contact_Id__c`, `KJ_Model_Contact`, `KJ_Engine_Contact`, `KJ_Dispatch_Contact` and both test classes (93/93 local tests).
- Deployed to prod on 2026-12-11: the three fields first (0AfWj000002hWrVKAU), then the classes (0AfWj000002hWxxKAE), 93/93 local tests. The classes have to wait for the field access: deployed together, `archive_HappyAndFailPaths` fails with "fields being inaccessible on Sobject Contact", because the deploying admin has no access to a field created in the same deploy.
- Access in dev, granted 2026-12-10 in the org (not in source):
  - `FieldPulse_Sync` has Contact Read, Create, Edit and View All, with no Delete and no Modify All, the same as its Account access. It has Read/Edit on all 28 permissionable Contact fields (`MailingAddress` covers the mailing components). `Contact_Sector__c` is required, so it needs no field access.
  - System Administrator has Read/Edit on `Archived__c` and `Merged_Customer_Id__c`.
- Access in prod, granted 2026-12-11 in the org (not in source): `FieldPulse_Sync` already had the same Contact object access and the other Contact fields (38 editable), so only Read/Edit on `Archived__c` and `Merged_Customer_Id__c` was added, for it and for System Administrator.
- `toRecord()` always writes `Archived__c` (default false), like `DoNotCall` and `HasOptedOutOfEmail`. A partial model used for an update would un-archive the Contact and clear opt-outs. `archive` avoids this by writing only `Archived__c`.
- Deleting a Contact that is an Account's `Account_Primary_Contact__c` isn't blocked; the lookup is SetNull. `TODO(slate): Should being an Account's primary contact block the delete?`
- `Record_Origin__c` is a Text field. The engine writes `'KJHC Salesforce V2'`, which `KJ_Model_Picklist.mapToRecordOrigin` maps to `UNKNOWN`.
- After undelete does nothing.
