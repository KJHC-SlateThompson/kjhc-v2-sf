# KJ_Engine_Project

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/project/KJ_Engine_Project.cls`  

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

**Objective.** Be the one place the Project object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_Project`. Outside systems never reach it directly.

**Outcomes**
- Every Project has an Account.
- A Project starts with what its Property and Account already know.
- Its dates are in order, and its actual dates follow its status.
- Open Jobs hear about changes to their Project.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to a Project inside Salesforce, plus the changes it pushes to open Jobs. A Project's status is an evaluation of its parts. The part that comes from Jobs is in [KJ_Engine_Job](../job/KJ_Engine_Job.md) (5.22), since it runs when a Job changes.

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

Project-specific points:
- **Orient.** The Project's Account and the Property's owner can be different people. Don't block that mismatch.
- **Decide.** Don't cancel or complete Jobs from a Project's status. An accidental status change couldn't be undone reliably.
- **Act.** 5.17 and 5.18 update Jobs, which runs the Job engine. Check `KJ_Dispatch_Job_Test` too.

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Project's logic inside Salesforce: defaults, date validation, status stamps, naming, and pushing changes to open Jobs | Talking to other systems |
| Controller (`KJ_Dispatch_Project`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | None yet. The sync covers Account and Contact only. | What Salesforce does with a record once it's saved |
| User doctrine | How people work with Projects, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** Closing a Project is a person's call for now. Stamping the date it closed is the engine's.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits and imports | Any field. |
| `KJ_Engine_Job` | DML | Sets `Project_Status__c` to In Progress when work starts. |
| Apex | DML | No called operations. |

### Outputs

| Output | Notes |
|---|---|
| Project changes | Set before save where possible. `Origin_Record_ID__c` costs one update per batch after insert. |
| Job changes | Notes and details on open Jobs. One query and one update per batch, only when one of those fields changed. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record. Every exception here is HIGH · `VALIDATION_ERROR`.

| Case | Operation |
|---|---|
| No Parent Account on insert, and no Property owner to take it from | 5.2 |
| An edit clears the Parent Account | 5.2 |
| Scheduled end before the scheduled start | 5.7 |
| Actual end before the actual start | 5.8 |

---

## 5. Operations

The numbers match the method comments in the class.

### When each operation runs

| Operation | Before insert | Before update | After insert | After update |
|---|:-:|:-:|:-:|:-:|
| 5.1 Fill the Account from the Property | ● | | | |
| 5.2 Require an Account | ● | ● | | |
| 5.3 Fill the Property from the Account | ● | | | |
| 5.4 Default the status | ● | | | |
| 5.5 Stamp the actual start | ● | ● | | |
| 5.6 Stamp the actual end | ● | ● | | |
| 5.7 Check the scheduled dates | ● | ● | | |
| 5.8 Check the actual dates | ● | ● | | |
| 5.9 Fill the primary contact | ● | | | |
| 5.10 Fill the sector | ● | | | |
| 5.11 Fill the territory | ● | | | |
| 5.12 Count the units to service | ● | | | |
| 5.13 Name the Project | ● | | | |
| 5.14 Default the Record Origin | ● | | | |
| 5.15 Default the Origin Created Date | ● | | | |
| 5.16 Stamp the Origin Record Id | | | ● | |
| 5.17 Push notes to open Jobs | | | | ● |
| 5.18 Push details to open Jobs | | | | ● |

Open means the Job isn't Completed, Canceled or Cannot Complete. Deleting a Project with Jobs is blocked by the Restrict lookup on Job, so there's no delete guard here. No other trigger event runs anything yet.

### 5.1 Fill the Account from the Property
Method: `fillParentAccount`

A blank `Parent_Account__c` takes the Property's owner.

### 5.2 Require an Account
Method: `isMissingAccount`

Runs after 5.1. On update, only clearing the Account is blocked. A blocked record skips the rest.

### 5.3 Fill the Property from the Account
Method: `fillCustomerProperty`

A blank `Customer_Property__c` takes the Account's Property when it has exactly one. With several, it's left for the user.

### 5.4 Default the status
Method: `fillStatus`

A blank `Project_Status__c` becomes New.

### 5.5 Stamp the actual start
Method: `stampActualStart`

Sets a blank `Actual_Start_Date__c` to today when the status is In Progress. On update, only when the status changed. On insert, only when `Origin_Record_ID__c` is blank, so an imported Project isn't given today's date. Skipped when the actual end is already in the past.

### 5.6 Stamp the actual end
Method: `stampActualEnd`

Sets a blank `Actual_End_Date__c` to today when the status is Completed. Same conditions as 5.5. Skipped when the actual start is still ahead.

### 5.7 Check the scheduled dates
Method: `hasInvalidSchedule`

Blocks a scheduled end before the scheduled start. The same day is fine. On update it only runs when one of the dates changed.

### 5.8 Check the actual dates
Method: `hasInvalidActuals`

Same as 5.7, for the actual dates. Runs after the stamps.

### 5.9 Fill the primary contact
Method: `fillPrimaryContact`

A blank `Primary_Contact__c` takes the Account's primary contact.

### 5.10 Fill the sector
Method: `fillSector`

A blank `Sector__c` takes the Property's sector, then the Account's.

### 5.11 Fill the territory
Method: `fillBranchTerritory`

A blank `Branch_Territory__c` takes the Account's.

### 5.12 Count the units to service
Method: `fillUnitsToService`

A blank `Units_To_Service__c` takes the number of HVAC Units at the Property. With none, it stays blank.

### 5.13 Name the Project
Method: `fillProjectName`

A blank `Project_Name__c` becomes `{street} - {scheduled start}`. Needs both. The street is cut to 100 characters.

### 5.14 Default the Record Origin
Method: `fillRecordOrigin`

A blank `Record_Origin__c` becomes `KJHC Salesforce V2`.

### 5.15 Default the Origin Created Date
Method: `fillOriginCreatedDate`

A blank `Origin_Created_Date__c` becomes today. Records from an origin system arrive with their own date.

### 5.16 Stamp the Origin Record Id
Method: `fillOriginRecordId`

A blank `Origin_Record_ID__c` gets the record's Salesforce Id. The Id only exists after insert, so this costs one update per batch.

### 5.17 Push notes to open Jobs
Method: `pushNotesToJob`

When `Job_Notes__c` changes, open Jobs whose Office or Field Notes still match the old notes get the new ones. Notes edited on the Job are left alone.

### 5.18 Push details to open Jobs
Method: `pushDetailsToJob`

Same rule for the primary contact, territory, priority and service type. A Job that still holds the old value gets the new one.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_Project_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1–5.4, 5.12 | `insert_FillsParents_MixedPath` |
| 5.5, 5.6 | `update_StampsAndValidation_MixedPath`, `insert_FillsParents_MixedPath` |
| 5.7, 5.8 | `insert_DateValidation_MixedPath`, `update_StampsAndValidation_MixedPath` |
| 5.9–5.11, 5.13–5.16 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath` |
| 5.17, 5.18 | `update_PushesToOpenJobs_HappyPath` |
| All, at volume | `projectTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- The status evaluation only knows about Jobs. Unpaid invoices and open estimates join it once they're in Salesforce. Until then, a person closes the Project.
- 5.13 doesn't rename a Project when its start date moves.
- The Record Origin default, `KJHC Salesforce V2`, maps to `UNKNOWN` in `KJ_Model_Picklist.mapToRecordOrigin`.
- No model class.
