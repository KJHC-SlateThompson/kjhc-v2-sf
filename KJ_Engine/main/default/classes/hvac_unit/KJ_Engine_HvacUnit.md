# KJ_Engine_HvacUnit

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/hvac_unit/KJ_Engine_HvacUnit.cls`  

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

**Objective.** Be the one place the HVAC Unit object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_HvacUnit`. Outside systems never reach it directly.

**Outcomes**
- Every unit is at a Customer Property.
- One Membership covers one unit, and it belongs to the owner of the Property the unit is at.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to an HVAC Unit inside Salesforce. It writes to no other object.

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

HVAC Unit-specific points:
- **Orient.** Insert and update share `validateAndFill`. On insert there's no old record, so every check runs.
- **Decide.** `KJ_Engine_Job` flags Kinty Club Jobs through `findPropertiesWithMembership`. Changing it changes that flag.

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The HVAC Unit's logic inside Salesforce: the required Property, Membership rules, and the unit type | Talking to other systems |
| Controller (`KJ_Dispatch_HvacUnit`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | None yet. The sync covers Account and Contact only. | What Salesforce does with a record once it's saved |
| User doctrine | How people work with HVAC Units, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** Which Membership goes on which unit is a person's choice. That two units can't share one is the engine's.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits and imports | Any field. |
| Apex | DML | No called operations. `KJ_Engine_CustomerProperty` clears `Membership__c` this way on an owner change. |
| `KJ_Engine_Job` | `findPropertiesWithMembership(propertyIds)` | Read only. Returns the Properties with a unit on a current Membership. |

### Outputs

| Output | Notes |
|---|---|
| HVAC Unit changes | Set before save where possible. `Origin_Record_ID__c` costs one update per batch after insert. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record. Every exception here is HIGH · `VALIDATION_ERROR`.

| Case | Operation |
|---|---|
| No Customer Property on insert | 5.1 |
| An edit clears the Customer Property | 5.1 |
| Birthdate in the future | 5.2 |
| The Membership's Account isn't the Property's owner | 5.3 |
| The Membership is already on another unit | 5.4 |

---

## 5. Operations

The numbers match the method comments in the class.

### When each operation runs

| Operation | Before insert | Before update | After insert |
|---|:-:|:-:|:-:|
| 5.1 Require a Customer Property | ● | ● | |
| 5.2 Block a future birthdate | ● | ● | |
| 5.3 Match the Membership to the owner | ● | ● | |
| 5.4 One Membership per unit | ● | ● | |
| 5.5 Read the unit type from the components | ● | ● | |
| 5.6 Default the Record Origin | ● | | |
| 5.7 Default the Origin Created Date | ● | | |
| 5.8 Stamp the Origin Record Id | | | ● |

No other trigger event runs anything yet.

### 5.1 Require a Customer Property
Method: `isMissingProperty`

On update, only clearing `Customer_Property__c` is blocked. A blocked unit skips the checks after it.

### 5.2 Block a future birthdate
Method: `hasFutureBirthdate`

Blocks a `Unit_Birthdate__c` after today. On update it only runs when the birthdate changed.

### 5.3 Match the Membership to the owner
Method: `hasMismatchedMembership`

When a unit has a Membership, its `Member_Account__c` must be the Property's `Property_Owner_Account__c`. On update it only runs when the Membership or the Property changed.

### 5.4 One Membership per unit
Method: `hasSharedMembership`

Blocks a Membership that's already on another unit. Within a batch, the first unit wins. On update it only runs when the Membership changed.

### 5.5 Read the unit type from the components
Method: `fillUnitType`

Fills a blank `Unit_Type__c`. A package unit model or serial number means Package Unit. A condenser with a furnace or an evaporator coil means Split System. A condenser alone could be a mini split, so it stays blank.

### 5.6 Default the Record Origin
Method: `fillRecordOrigin`

A blank `Record_Origin__c` becomes `KJHC Salesforce V2`.

### 5.7 Default the Origin Created Date
Method: `fillOriginCreatedDate`

A blank `Origin_Created_Date__c` becomes today. Records from an origin system arrive with their own date.

### 5.8 Stamp the Origin Record Id
Method: `fillOriginRecordId`

A blank `Origin_Record_ID__c` gets the record's Salesforce Id. The Id only exists after insert, so this costs one update per batch.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_HvacUnit_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1, 5.2, 5.4 | `insert_Validation_MixedPath`, `update_Validation_MixedPath` |
| 5.3 | `insert_MembershipAccountValidation_MixedPath`, `update_Validation_MixedPath` |
| 5.5 | `insert_UnitType_HappyPath` |
| 5.6–5.8 | `insert_OriginFields_HappyPath` |
| All, at volume | `hvacUnitTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- The Record Origin default, `KJHC Salesforce V2`, maps to `UNKNOWN` in `KJ_Model_Picklist.mapToRecordOrigin`.
- 5.4 doesn't check undeleted units.
- No model class.
