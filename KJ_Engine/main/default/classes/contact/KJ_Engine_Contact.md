# KJ_Engine_Contact

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/contact/KJ_Engine_Contact.cls`  

---

**Contents**
1. [Purpose](#1-purpose)
2. [Making a change](#2-making-a-change)
3. [Boundaries](#3-boundaries)
4. [Inputs and outputs](#4-inputs-and-outputs)
5. [Operations](#5-operations)
6. [Verification](#6-verification)
7. [Status and gaps](#7-status-and-gaps)

---

## 1. Purpose

**Objective.** Be the one place the Contact object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_Contact`. Outside systems never reach it directly.

**Outcomes**
- Every Contact can be reached: it keeps at least one of phone, email or mailing address.
- Contact data stays consistent within Salesforce and with FieldPulse.
- Customer history isn't destroyed. A Contact that still carries work is archived, not deleted.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to a Contact inside Salesforce, plus the one write it makes to the parent Account (its primary contact). It doesn't talk to other systems. It reacts to the fields on the record, not to who set them.

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

Contact-specific points:
- **Observe.** FieldPulse has no contact record. Look at the FieldPulse customer (`first_name`, `last_name`, `email`, `phone`, `secondary_*`) to see what a Contact receives.
- **Orient.** For sync work, FieldPulse → Salesforce comes first, then Salesforce operations, then Salesforce → FieldPulse.
- **Decide.** New Contact logic goes in this engine as a method. Fill-if-blank. Query once per parent object. Read parents with `?.`. Report problems on `pkg.result`, never with `addError` or a throw.
- **Act.** Before deploying, check what the `FieldPulse-Sync` user can see. Every query this engine runs on insert and update also runs when the sync saves a Contact. A query on an object that user can't see fails every sync save. That's how the FieldPulse merge move broke Account inserts on 2026-12-08.

```
sf project deploy start --target-org kjhc-dev-org --test-level RunLocalTests --dry-run --metadata ApexClass:KJ_Engine_Contact ApexClass:KJ_Dispatch_Contact ApexClass:KJ_Dispatch_Contact_Test
```

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Contact's logic inside Salesforce: defaults, validation, archiving, protecting related records, and the Account's primary contact | Talking to other systems |
| Controller (`KJ_Dispatch_Contact`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | Getting FieldPulse's customer person onto a Contact: matching, translating fields, recording a merge in `Merged_Customer_Id__c`, not echoing a change back | What Salesforce does with those facts once they're saved |
| User doctrine | How people work with Contacts, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** When two customers are merged in FieldPulse, the sync records it on the losing customer's Contact (`Merged_Customer_Id__c`). Archiving that Contact is the engine's job, because it would be the same no matter what set the field.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits, imports, merges | Any field. A merge deletes the loser with `MasterRecordId` set. |
| FieldPulse | FieldPulse → Salesforce sync, as the `FieldPulse-Sync` user | `UNVERIFIED`: the Contact mapping isn't built yet. Origin fields should arrive filled. A merge should arrive as `Merged_Customer_Id__c` only. |
| Apex | `archive(pkg)`, or DML | The only source of called operations. |

### Outputs

| Output | Notes |
|---|---|
| Contact changes | Set before save where possible. `Origin_Record_Id__c` costs one update per batch after insert. |
| Account changes | `Account_Primary_Contact__c`: filled when it's blank, and handed off when the primary contact leaves. One update per batch. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record.

| Case | Level · code | Operation |
|---|---|---|
| No phone, email or mailing street on insert | HIGH · `VALIDATION_ERROR` | 5.1 |
| An edit removes the last contact method | HIGH · `VALIDATION_ERROR` | 5.1 |
| Delete of a Contact with related records | HIGH · `VALIDATION_ERROR` | 5.10 |
| `archive` received a non-Contact entry, or no Contacts | HIGH · `MISSING_DATA` | 5.12 |

---

## 5. Operations

### When each operation runs

| Operation | Before insert | Before update | After insert | After update | Before delete | After delete | Called |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| 5.1 Require a contact method | ● | ● | | | | | |
| 5.2 Default the contact method preference | ● | | | | | | |
| 5.3 Copy the sector from the Account | ● | | | | | | |
| 5.4 Default the Record Origin | ● | | | | | | |
| 5.5 Default the Origin Created Date | ● | | | | | | |
| 5.6 Archive a FieldPulse merge loser | ● | ● | | | | | |
| 5.7 Set the Account's primary contact | | | ● | | | | |
| 5.8 Stamp the Origin Record Id | | | ● | | | | |
| 5.9 Flag Contacts with related records | | | | | ● | | |
| 5.10 Block deletes with related records | | | | | | ● | |
| 5.11 Hand off the primary contact | | | | ● | ● | ● | |
| 5.12 Archive on request | | | | | | | ● |

After undelete runs nothing yet.

### 5.1 Require at least one contact method
On insert, a Contact with no `Phone`, `Email` or `MailingStreet` is blocked. On update, it's blocked only when one of those three changed and none is left. Edits that don't touch them go through, so an older Contact saved without one can still be edited or archived. Uses the street component, because compound address fields are null in before triggers. A blocked insert skips 5.2–5.6.

### 5.2 Default the contact method preference
On insert, when `Contact_Method_Preference__c` is blank and exactly one of `Phone` and `Email` is set, it's set to that one. With both or neither, it's left for the user.

### 5.3 Copy the sector from the Account
On insert, a blank `Contact_Sector__c` takes the parent Account's `Account_Sector__c`.

### 5.4 Default the Record Origin
On insert, a blank `Record_Origin__c` becomes `KJHC Salesforce V2`. Records from an origin system arrive with their own value.

### 5.5 Default the Origin Created Date
On insert, a blank `Origin_Created_Date__c` becomes today.

### 5.6 Archive a Contact whose customer lost a FieldPulse merge
Sets `Archived__c` to true when `Merged_Customer_Id__c` is set on insert, or changes to a value on update. The Contact is kept, with its related records.

### 5.7 Set the Account's primary contact
After insert, an Account with a blank `Account_Primary_Contact__c` gets the first Contact in the batch.

### 5.8 Stamp Origin Record Id with the Contact's own Salesforce Id
After insert, a blank `Origin_Record_Id__c` gets the record's Salesforce Id.

### 5.9 Flag Contacts that still have related records
Before delete, notes each Contact that is the primary contact on a Project. It blocks nothing. 5.10 uses the list.

Jobs don't need checking. Their lookup is Restrict, so Salesforce blocks the delete on its own.

### 5.10 Block deletes of Contacts that still have related records
After delete, reports the Contacts flagged by 5.9 on `pkg.result` (HIGH `VALIDATION_ERROR`, "Archive it instead of deleting it."), unless `MasterRecordId` is set. That's a Salesforce merge, and the Projects have already moved to the master. The block waits for after delete because Salesforce only sets `MasterRecordId` there.

### 5.11 Hand off the Account's primary contact when it leaves
Methods: `flagPrimaryContacts` (before delete), `handOffPrimaryContact` (after update and after delete)

When an Account's primary contact is archived, deleted or moved to another Account, the Account's oldest active Contact takes over. With nobody to take over, the Account isn't touched: an archived or moved Contact stays as the primary, and a deleted one leaves it blank. In a Salesforce merge the lookup has already moved to the master, so nothing changes.

### 5.12 Archive Contacts on request
`archive(pkg)`, called through `KJ_Dispatch_Contact.archive(pkg)`. Sets `Archived__c` to true on every Contact entry and updates them in one DML. Only `Archived__c` is written, because `toRecord()` also writes the model's default flags and could clear a real opt-out. A non-Contact entry gets a HIGH `MISSING_DATA` and is skipped. With no Contact entries, it adds a HIGH `MISSING_DATA` and does nothing. Anything thrown becomes a FATAL `OPERATION_ERROR` in the controller.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_Contact_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1 | `insert_ContactMethodValidation_MixedPath`, `update_ContactMethodValidation_MixedPath` |
| 5.2–5.5, 5.7, 5.8 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath` |
| 5.6 | `merge_FieldPulseMergeArchivesLoser_HappyPath` |
| 5.9, 5.10 | `delete_RelatedRecordGuard_MixedPath`, `merge_LoserWithRelatedRecords_HappyPath` |
| 5.11 | `primaryContact_HandedOffWhenItLeaves_HappyPath` |
| 5.12 | `archive_HappyAndFailPaths` |
| All, at volume | `contactTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- The FieldPulse → Salesforce Contact mapping isn't built, so 5.6 hasn't run on real sync data.
- 5.9 queries Project. The `FieldPulse-Sync` user has no Project access. The sync doesn't delete Contacts today; if it ever does, that user needs Project read access first.
- 5.4 writes `KJHC Salesforce V2`, which `KJ_Model_Picklist.mapToRecordOrigin` maps to `UNKNOWN`.
- 5.2–5.5 run on insert only.
- After undelete does nothing.
