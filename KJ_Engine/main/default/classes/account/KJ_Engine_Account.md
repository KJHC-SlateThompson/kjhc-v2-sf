# KJ_Engine_Account

Author/Owner: Slate Thompson  
Last verified: 2026-12-08  
Location: `KJ_Engine/main/default/classes/account/KJ_Engine_Account.cls`  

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

**Objective.** Be the one place the Account object's primary logic lives within the KJHC application network including CRUD operations. The engine is isolated. All input is in the form of a KJ_Tool_Package handed to it from KJ_Dispatch_Account. Outside systems never reach it directly.

**Outcomes**
- Account data maintains integrity within and across platforms
- Automations and other trigger proccesses and operations are housed within this engine to be called
- Customer history isn't destroyed. An Account that still carries work is archived, not deleted.
- Account operations are carried out within the confines of allocated resources
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to an Account and its related records inside Salesforce. It doesn't talk to other systems. It reacts to the fields on the record, not to who set them.

---

## 2. Making a change

Every change to this engine follows the same cycle. Nothing is done until step 5 is done.

**1. Observe.** 
For guiding your decisions, look at
When developing, fixing, adapting, or improving systems, begin with the observation or "discovery" phase. Good sources of information for this engine, its relevant object, and surrounding context are
- Live data
- Code
- User reports
- Systems & operations documentation (partially here)
- Doctrine

Look at the live data, code, and reports before reading written, potentially outdated, documentation. Query the org, call the FieldPulse API, and find real records that show the behavior. Docs can be stale. The org and FieldPulse are the truth.

**2. Orient.** Place your object of focus
- Say its an issue, or a new feature you want to implement. Determine first whether this engine, another engine, integration pipeline for the object, user doctrine, or another place entirely is the appropriate subject of your focus. Is the error in the engine or integration? Does the new feature belong in the engine or user doctrine? See [section 3](#3-boundaries).
- For Salesforce<->FieldPulse sync related items, FieldPulse → Salesforce comes first, then Salesforce operations, then Salesforce → FieldPulse. This development pipeline helps to keep data, ops, and tangential development clean
- When is the trigger event relative to the saving of the record within the database? Before events change the record for free. After events have Ids and can touch other records. This also determines where logic falls within the engine
- Consider which CRUD operations an a validation or automation might apply to

**3. Decide.** Select the most effective and effecient solution to your problem which targets your desired outcome
New account object oriented logic goes in this engine as a method: a step in a standard before/after CRUD method, a private helper, or a dedicated method like `archive`.

Rules for Account engine:
- All logic should fall within the KJ_Engine_Account class
- Fill-if-blank. Don't overwrite user values.
- Query once per parent object. Collect related-record DML in a `Map<Id, SObject>` and run it once.

**4. Act.**
- Write the specifications to your problem and determined solution
- Write the code
- Write the code tests
- Dry-run against dev with local tests:
  `sf project deploy start --source-dir KJ_Tool KJ_Model KJ_Dispatch KJ_Engine --target-org kjhc-dev-org --test-level RunLocalTests --dry-run`
- Iterate until desired solution is achieved
- Deploy to dev, then prod, with `RunLocalTests`. Check what each org already has before deploying.
- After deploying a new field, grant field access (`FieldPulse_Sync` and System Administrator) and query it as the integration user would.
- Document changes to the engine here

---

## 3. Boundaries

Every change to an Account reaches the engine the same way, as a package from `KJ_Dispatch_Account`. A user editing a record, a script, and an integration writing to Salesforce all arrive through the object operation pipeline (any DML on Account) or the called operation pipeline (Apex calling an operation like `archive`). Once a change is in a package, where it came from doesn't matter. The engine reacts to what's on the record.

That gives each part of the network its own job:

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Account's logic inside Salesforce: defaults, validation, archiving, and the changes to related records that follow from an Account change | Talking to other systems |
| Controller (`KJ_Dispatch_Account`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | Getting another system's facts onto the Account: noticing changes there, matching its records to Accounts, translating its fields, and not echoing a change back to where it came from | What Salesforce does with those facts once they're saved |
| User doctrine | How people are expected to work with Accounts, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Where does it go?** If the logic should hold no matter where the change came from, it belongs in the engine. If it only makes sense for one outside system (how that system names things, how to find its records, how to keep from looping), it belongs in that system's integration pipeline. An integration's job ends when the record is saved. From there the engine takes over.

For example, when two customers are merged in FieldPulse, the FieldPulse integration notices the merge and records it on the losing Account (`Merged_Customer_Id__c`). Archiving that Account and moving its related records is the engine's, because it would be the same no matter what set the field.

---

## 4. Inputs and outputs

Every input reaches the engine as a `KJ_Tool_Package` from `KJ_Dispatch_Account`. The engine doesn't care where a change came from, but whoever works on it does. Each channel decides what arrives already filled and where the engine's changes end up.

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits, imports, merges | Any field. A merge deletes the loser with `MasterRecordId` set. |
| FieldPulse | FieldPulse → Salesforce sync, as the `FieldPulse-Sync` user | Origin fields and Customer Since arrive filled. A merge arrives as `Merged_Customer_Id__c` only. |
| Website lead form | FieldPulse, then the sync | Never writes to Salesforce directly. |
| Apex | `archive(pkg)`, or DML | The only source of called operations. |

### Outputs

| Output | Notes |
|---|---|
| Account changes | Set before save where possible. After-save changes cost one update per batch. They reach FieldPulse through the Salesforce → FieldPulse sync, except on archived Accounts. |
| Related record changes | Contacts, Customer Properties, Jobs, Memberships and Projects. One update per batch. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record.

| Case | Level · code | Operation |
|---|---|---|
| Delete of an Account with related records | `addError` | 5.9 |
| Merge points at the Account itself | LOW · `VALIDATION_ERROR` | 5.8 |
| Surviving customer isn't in Salesforce yet | LOW · `MISSING_DATA` | 5.8 |
| Two Accounts claim the surviving customer | LOW · `VALIDATION_ERROR` | 5.8 |
| `archive` received no Accounts | HIGH · `MISSING_DATA` | 5.10 |

---

## 5. Operations

An operation is one unit of Account logic. Most are steps inside the engine's trigger event methods (`onBeforeInsert`, `onAfterUpdate`, and so on). Some are their own method, called through the controller, like `archive`. Each one is titled by what it does, and its entry here says when it fires and what it leaves alone.

### When each operation runs

| Operation | Before insert | Before update | After insert | After update | Before delete | After delete | Called |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| 5.1 Stamp Customer Since | ● | ● | | | | | |
| 5.2 Default the Record Origin | ● | | | | | | |
| 5.3 Default the Origin Created Date | ● | | | | | | |
| 5.4 Fill the Billing Address | ● | | | | | | |
| 5.5 Default the Branch Territory | ● | | | | | | |
| 5.6 Stamp the Origin Record Id | | | ● | | | | |
| 5.7 Archive a merge loser | ● | ● | | | | | |
| 5.8 Move a merge loser's related records | | | ● | ● | | | |
| 5.9 Block deletes with related records | | | | | ● | ● | |
| 5.10 Archive on request | | | | | | | ● |

After undelete runs nothing yet.

### 5.1 Stamp Customer Since the first time an Account becomes a Current Customer
Sets `Customer_Since__c` to today when the status maps to Current Customer and `Customer_Since__c` is blank. On update it only fires when the status itself changed, so editing another field on a Current Customer doesn't stamp it. A date someone entered is kept.

### 5.2 Default the Record Origin to KJHC Salesforce V2
Sets `Record_Origin__c` to `KJHC Salesforce V2` on insert when it's blank. Records created by an origin system (FieldPulse) arrive with their own value.

### 5.3 Default the Origin Created Date to the insert date
Sets `Origin_Created_Date__c` to today on insert when it's blank. Records from an origin system arrive with the date they were created there.

### 5.4 Fill an empty Billing Address from the Service Address
On insert, when `BillingStreet` is blank and the service street isn't, copies street, city, state code, postal code and country code from the Service Address. Uses the component fields, because compound address fields are read-only in before triggers.

### 5.5 Default the Branch Territory from the service state
Sets `Branch_Territory__c` on insert when it's blank: `AR` → NWA, `OK` → Tulsa. Other states stay blank.

### 5.6 Stamp Origin Record Id with the Account's own Salesforce Id
After insert, sets `Origin_Record_Id__c` to the record's Salesforce Id when it's blank. The Id doesn't exist before insert, so this costs one extra update per batch. Records from an origin system arrive with that system's Id and skip it.

### 5.7 Archive an Account that lost a FieldPulse merge
Sets `Archived__c` to true when `Merged_Customer_Id__c` is set on insert, or changes to a value on update. The Account is kept, not deleted. It holds the record of the merge and anything that can't be moved yet (5.8).

### 5.8 Move a merged Account's related records to the surviving Account
Runs after insert and update, for two kinds of change:
- An Account's `Merged_Customer_Id__c` was just set. It lost a merge.
- An Account's `FieldPulse_Account_Id__c` was just set to an Id that a losing Account is waiting on. The survivor arrived after the merge.

For each losing Account, the survivor is the one Account whose `FieldPulse_Account_Id__c` equals the loser's `Merged_Customer_Id__c`. These lookups move to it, in one update for the whole batch:

| Related record | Lookup |
|---|---|
| Contact | `AccountId` |
| Customer Property | `Property_Owner_Account__c` |
| Job | `Parent_Account__c` |
| Membership | `Member_Account__c` |
| Project | `Parent_Account__c` |

Records stay on the loser, with a LOW exception, when:
- **The merge points at itself.** `Merged_Customer_Id__c` is the Account's own FieldPulse Id.
- **The survivor isn't in Salesforce yet.** The records move once an Account is linked to it.
- **Two Accounts claim the survivor.** The records stay. This case isn't retried on its own.

### 5.9 Block deletes of Accounts that still have related records
Deleting an Account with history would orphan it, so the delete is refused and the user is told to archive instead. Two steps, because Salesforce only sets `MasterRecordId` in after delete:
1. Before delete: note each Account that has a Contact, Job, Membership or Project.
2. After delete: block the noted Accounts, unless `MasterRecordId` is set. That's a Salesforce merge, and the children have already moved to the master.

Customer Properties don't need checking. Their lookup is Restrict, so Salesforce blocks the delete on its own.

### 5.10 Archive Accounts on request
`archive(pkg)`, called through `KJ_Dispatch_Account.archive(pkg)`. Sets `Archived__c` to true on every Account in the data bundle and updates them in one DML. An empty bundle gets a HIGH `MISSING_DATA`. Any exception becomes a FATAL `OPERATION_ERROR` in the controller.

---

## 6. Verification

The engine is tested through the controller, the same way a real save reaches it. `KJ_Dispatch_Account_Test` runs each scenario as one mixed batch, with records that should pass and records that should be stopped saved together, the way real data arrives. Every operation has at least one test, and a change to an operation isn't done until its tests cover the change.

```
sf apex run test --class-names KJ_Dispatch_Account_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1–5.6 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath`, `update_CustomerSince_HappyPath` |
| 5.7, 5.8 | `merge_FieldPulseMergeReplicated_HappyPath`, `merge_SurvivorLinkedLater_HappyPath`, `merge_CannotMove_MixedPath` |
| 5.9 | `delete_RelatedRecordGuard_MixedPath`, `merge_LoserWithRelatedRecords_HappyPath` |
| 5.10 | `archive_HappyAndFailPaths` |
| All, at volume | `accountTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev and prod on 2026-12-08, 90 of 90 local tests passing.

**Gaps.** Known differences between how the engine works and how it should. Each is a candidate for the next change cycle.
- 5.8 reports its stay cases as LOW `VALIDATION_ERROR`. Elsewhere `VALIDATION_ERROR` is always HIGH. `TODO(slate): keep LOW here, or use a separate code?`
- 5.9 calls `addError` directly instead of adding to `pkg.result`.
- 5.10's `instanceof` check has an empty body. An entry that isn't an Account throws on the cast and surfaces as FATAL `OPERATION_ERROR`.
- 5.2 writes `KJHC Salesforce V2`, which `KJ_Model_Picklist.mapToRecordOrigin` maps to `UNKNOWN`.
- 5.4 and 5.5 run on insert only.
- After undelete does nothing. Undelete handling is planned with the Salesforce operations phase.
