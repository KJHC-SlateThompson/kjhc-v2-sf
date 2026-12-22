# KJ_Engine_Job

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/job/KJ_Engine_Job.cls`  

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

**Objective.** Be the one place the Job object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_Job`. Outside systems never reach it directly.

**Outcomes**
- Every Job has an Account, a Project and a Customer Property.
- Its times are in order, and it's stamped as it moves through its day.
- The Account and Project keep up with the work: Last Service Date, customer status and Project status.
- A required follow-up visit turns into a Job.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to a Job inside Salesforce, plus what a Job changes on its Account and Project.

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

Job-specific points:
- **Observe.** Most Jobs in prod came from V1 and are missing a Customer Property. Many Completed ones have no actual end. A rule that checks every save would block edits to them, so update checks only look at what changed.
- **Orient.** The Job's Account is the customer who made the decision. The Property can belong to someone else. Don't block that mismatch.
- **Decide.** After update sorts the batch once, then each roll up gets only the Jobs it needs. An ordinary edit runs no queries. Keep it that way.
- **Act.** The roll ups update Account and Project, which runs their engines. Check their tests too.

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Job's logic inside Salesforce: defaults, validation, status stamps, and the roll ups to Account and Project | Talking to other systems |
| Controller (`KJ_Dispatch_Job`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | None yet. The sync covers Account and Contact only. | What Salesforce does with a record once it's saved |
| User doctrine | How people work with Jobs, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** Whether a Job needs another visit is the technician's call. Creating the follow-up Job once they've checked the box is the engine's.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits and imports | Any field. |
| `KJ_Engine_Project` | DML | Pushes notes and details to open Jobs. |
| Apex | DML | No called operations. |

### Outputs

| Output | Notes |
|---|---|
| Job changes | Set before save. No extra DML. |
| Account changes | `Last_Service_Date__c` and `Account_Status__c`. |
| Project changes | `Project_Status__c`, to In Progress only. |
| New Jobs | One follow-up per Project. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record. Every exception here is HIGH · `VALIDATION_ERROR`.

| Case | Operation |
|---|---|
| No Account, Project or Property on insert, and none to fill it from | 5.3 |
| An edit clears one of the three | 5.3 |
| Scheduled end on or before the start | 5.4 |
| Actual end on or before the start | 5.5 |
| Travel end on or before the start | 5.6 |

---

## 5. Operations

The numbers match the method comments in the class.

### When each operation runs

| Operation | Before insert | Before update | After insert | After update | After delete | After undelete |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| 5.1 Fill the Account from the Project | ● | | | | | |
| 5.2 Fill the Property | ● | | | | | |
| 5.3 Require an Account, Project and Property | ● | ● | | | | |
| 5.4 Check the scheduled times | ● | ● | | | | |
| 5.5 Check the actual times | ● | ● | | | | |
| 5.6 Check the travel times | ● | ● | | | | |
| 5.7 Fill the primary contact | ● | | | | | |
| 5.8 Fill the sector | ● | | | | | |
| 5.9 Fill the service type | ● | | | | | |
| 5.10 Fill the territory | ● | | | | | |
| 5.11 Fill the priority | ● | | | | | |
| 5.12 Fill the notes | ● | | | | | |
| 5.13 Move to Scheduled | ● | ● | | | | |
| 5.14 Flag a call back as a follow-up | ● | ● | | | | |
| 5.15 Flag Kinty Club appointments | ● | | | | | |
| 5.16 Stamp the travel start | | ● | | | | |
| 5.17 Stamp the actual start | | ● | | | | |
| 5.18 Stamp the actual end | | ● | | | | |
| 5.19 Mark the Last Service Date | | | ● | ● | | ● |
| 5.20 Look the Last Service Date up again | | | | ● | ● | |
| 5.21 Make the Account a Current Customer | | | | ● | | |
| 5.22 Evaluate the Project's status | | | ● | ● | | |
| 5.23 Create the follow-up Job | | | | ● | | |

After update does nothing unless the status, actual end, Account or follow-up box changed. Before delete runs nothing yet.

### 5.1 Fill the Account from the Project
Method: `fillParentAccount`

A blank `Parent_Account__c` takes the Project's Account.

### 5.2 Fill the Property
Method: `fillCustomerProperty`

A blank `Customer_Property__c` takes the Project's Property, then the Account's when it has exactly one.

### 5.3 Require an Account, Project and Property
Method: `isMissingParent`

Runs after 5.1 and 5.2. On update, only clearing one is blocked. A blocked record skips the rest.

### 5.4 Check the scheduled times
Method: `hasInvalidSchedule`

The end must be after the start. A blank time passes. On update it only runs when one of the times changed.

### 5.5 Check the actual times
Method: `hasInvalidActuals`

Same as 5.4, for the actual times.

### 5.6 Check the travel times
Method: `hasInvalidTravel`

Same as 5.4, for the travel times.

### 5.7 Fill the primary contact
Method: `fillPrimaryContact`

A blank `Primary_Contact__c` takes the Project's, then the Account's.

### 5.8 Fill the sector
Method: `fillSector`

A blank `Job_Sector__c` takes the Project's, then the Account's.

### 5.9 Fill the service type
Method: `fillServiceType`

A blank `Service_Type__c` takes the Project's.

### 5.10 Fill the territory
Method: `fillBranchTerritory`

A blank `Branch_Territory__c` takes the Project's, then the Account's.

### 5.11 Fill the priority
Method: `fillPriority`

A blank `Priority_Level__c` takes the Project's `Project_Priority_Level__c`.

### 5.12 Fill the notes
Method: `fillNotes`

Blank Office Notes and Field Notes each take the Project's `Job_Notes__c`.

### 5.13 Move to Scheduled
Method: `markScheduled`

A Job in Needs Scheduling moves to Scheduled when it has a scheduled start. On update, only when the start goes from blank to set, so a Job moved back to Needs Scheduling stays there.

### 5.14 Flag a call back as a follow-up
Method: `flagCallBackAsFollowUp`

Checking `Call_Back_Appointment__c` also checks `Follow_up_Visit__c`.

### 5.15 Flag Kinty Club appointments
Method: `flagKintyClub`

A Maintenance Job at a Property with a unit on a current Membership gets `Kinty_Club_Appointment__c` checked. A tier of No Membership doesn't count.

### 5.16 Stamp the travel start
Method: `stampTravelStart`

On The Way sets a blank `Travel_Start__c` to now. 5.16–5.18 only run when the status changed, only fill blanks, and skip a stamp that would put an end before its start.

### 5.17 Stamp the actual start
Method: `stampActualStart`

In Progress sets a blank `Actual_Start__c` to now, and ends any travel that has started.

### 5.18 Stamp the actual end
Method: `stampActualEnd`

Completed sets a blank `Actual_End__c` to now.

### 5.19 Mark the Last Service Date
Method: `markLastServiceDates`

A Completed Job with an actual end sets the Account's `Last_Service_Date__c`. It only ever moves the date later.

### 5.20 Look the Last Service Date up again
Method: `recalculateLastServiceDates`

When the Job that set the date is deleted, reopened, moved to another Account or given an earlier end, the Account takes the latest end of its remaining Completed Jobs, or blank. A date that doesn't match the Job is left alone.

### 5.21 Make the Account a Current Customer
Method: `promoteAccounts`

When a Job becomes Completed, a Lead or Lost Account becomes a Current Customer. The Account engine then stamps Customer Since. Inserting a Job that's already Completed doesn't do this, so an import can't change Accounts.

### 5.22 Evaluate the Project's status
Method: `evaluateProjectStatus`

A Job In Progress or Completed moves a New, Planning, Pending or blank Project to In Progress. It never completes, cancels or reopens a Project. Invoices and estimates will join this evaluation later.

### 5.23 Create the follow-up Job
Method: `createFollowUpJobs`

When a Job is Completed with `Follow_up_Visit_Required__c` checked, in either order, creates a Job in Needs Scheduling with `Follow_up_Visit__c` checked. It copies the Account, Project, Property, contact, sector, service type, territory and priority. Skipped when the Project already has an open follow-up, or the Job is missing its Account, Project or Property.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_Job_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1, 5.2, 5.11–5.15 | `insert_FillsFromProjectOnly_HappyPath` |
| 5.3–5.6 | `insert_Validation_MixedPath`, `update_Validation_MixedPath` |
| 5.7–5.10 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath` |
| 5.13, 5.16–5.18 | `update_StatusStamps_HappyPath` |
| 5.19, 5.20 | `markLastServiceDate_InsertAndUpdate_HappyPath`, `recalculateLastServiceDate_HappyPath` |
| 5.21 | `promoteAccounts_LeadAndLost_HappyPath` |
| 5.22 | `evaluateProjectStatus_FromJobs_HappyPath` |
| 5.23 | `createFollowUpJobs_OnePerProject_HappyPath` |
| All, at volume | `jobTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- Existing Accounts weren't backfilled. Last Service Date and Current Customer only change as Jobs are saved from here on.
- 5.15 runs on insert only. Changing a Job to Maintenance later doesn't flag it.
- 5.22 doesn't run on delete or undelete.
- No model class.
