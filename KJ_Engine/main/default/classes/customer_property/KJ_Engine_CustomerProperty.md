# KJ_Engine_CustomerProperty

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/customer_property/KJ_Engine_CustomerProperty.cls`  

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

**Objective.** Be the one place the Customer Property object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_CustomerProperty`. Outside systems never reach it directly.

**Outcomes**
- Every Customer Property has a street address.
- An Account has each address once.
- Units don't keep a Membership that belongs to a past owner.
- A Property that still has units or Projects isn't deleted.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to a Customer Property inside Salesforce, plus the one write it makes to HVAC Units (clearing a Membership when the Property changes hands).

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

Customer Property-specific points:
- **Orient.** The owner Account isn't always the customer on a Job. A Job can be under customer A at a Property owned by customer B, so don't block that mismatch.
- **Decide.** Project and Job fill a blank Property through `findOnlyProperties`. Changing it changes both of them.
- **Act.** Use the address component fields (`Property_Address__Street__s`). Compound address fields are null in before triggers.

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Customer Property's logic inside Salesforce: defaults, address rules, naming, and protecting related records | Talking to other systems |
| Controller (`KJ_Dispatch_CustomerProperty`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | None yet. The sync covers Account and Contact only. | What Salesforce does with a record once it's saved |
| User doctrine | How people work with Customer Properties, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** When a Property is sold, a person changes the owner. Taking the old owner's Membership off the units is the engine's job.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits and imports | Any field. |
| Apex | DML | No called operations. |
| `KJ_Engine_Project`, `KJ_Engine_Job` | `findOnlyProperties(accountIds)` | Read only. Returns the Property of each Account that has exactly one. |

### Outputs

| Output | Notes |
|---|---|
| Customer Property changes | Set before save where possible. `Origin_Record_Id__c` costs one update per batch after insert. |
| HVAC Unit changes | `Membership__c` cleared on an owner change. One update per batch. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record. Every exception here is HIGH · `VALIDATION_ERROR`.

| Case | Operation |
|---|---|
| No street on insert, and none on the owner to copy | 5.3 |
| An edit clears the street | 5.3 |
| The owner already has a Property at the address | 5.4 |
| Delete of a Property with HVAC Units or Projects | 5.11 |

---

## 5. Operations

The numbers match the method comments in the class.

### When each operation runs

| Operation | Before insert | Before update | After insert | After update | Before delete |
|---|:-:|:-:|:-:|:-:|:-:|
| 5.1 Copy the sector from the owner | ● | | | | |
| 5.2 Fill the address from the owner | ● | | | | |
| 5.3 Require a street | ● | ● | | | |
| 5.4 Block a duplicate address | ● | ● | | | |
| 5.5 Default the name to the street | ● | | | | |
| 5.6 Keep a street name current | | ● | | | |
| 5.7 Default the Record Origin | ● | | | | |
| 5.8 Default the Origin Created Date | ● | | | | |
| 5.9 Stamp the Origin Record Id | | | ● | | |
| 5.10 Clear Memberships on a change of owner | | | | ● | |
| 5.11 Block deletes with related records | | | | | ● |

After delete and after undelete run nothing yet.

### 5.1 Copy the sector from the owner
Method: `fillSector`

A blank `Property_Sector__c` takes the owner Account's `Account_Sector__c`.

### 5.2 Fill the address from the owner
Method: `fillAddress`

When the street is blank and the owner has a Service Address street, copies street, city, state code, postal code and country code.

### 5.3 Require a street
Method: `isMissingAddress`

Runs after 5.2, so an insert is only blocked when there was nothing to copy. On update, only clearing the street is blocked. A blocked record skips the rest.

### 5.4 Block a duplicate address
Method: `isDuplicateAddress`

Same owner, street and 5 digit zip, ignoring case and extra spaces. Within a batch, the first one wins. On update it only runs when the owner, street or zip changed. The same address under another owner is allowed. Abbreviations aren't matched: `12 Oak St` and `12 Oak Street` are two addresses.

### 5.5 Default the name to the street
Method: `fillName`

A blank name takes the street, cut to 80 characters.

### 5.6 Keep a street name current
Method: `refreshName`

When the street changes and the name was the old street, the name follows. A name someone typed is left alone.

### 5.7 Default the Record Origin
Method: `fillRecordOrigin`

A blank `Record_Origin__c` becomes `KJHC Salesforce V2`.

### 5.8 Default the Origin Created Date
Method: `fillOriginCreatedDate`

A blank `Origin_Created_Date__c` becomes today. Records from an origin system arrive with their own date.

### 5.9 Stamp the Origin Record Id
Method: `fillOriginRecordId`

A blank `Origin_Record_Id__c` gets the record's Salesforce Id. The Id only exists after insert, so this costs one update per batch.

### 5.10 Clear Memberships on a change of owner
Method: `clearUnitMemberships`

Clears `Membership__c` on the Property's units when the Membership belongs to an Account other than the new owner. The Membership itself isn't changed.

### 5.11 Block deletes with related records
Method: `blockDelete`

Blocks a Property with an HVAC Unit or a Project. Those lookups would be cleared by the delete. Jobs don't need checking: their lookup is Restrict, so Salesforce blocks the delete on its own. One step is enough, because custom objects can't be merged.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_CustomerProperty_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1, 5.2, 5.5, 5.7–5.9 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath` |
| 5.3, 5.4 | `insert_AddressValidation_MixedPath`, `update_AddressChanges_MixedPath` |
| 5.6 | `update_AddressChanges_MixedPath` |
| 5.10 | `update_NewOwnerClearsUnitMemberships_HappyPath` |
| 5.11 | `delete_RelatedRecordGuard_MixedPath` |
| All, at volume | `customerPropertyTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- The Record Origin default, `KJHC Salesforce V2`, maps to `UNKNOWN` in `KJ_Model_Picklist.mapToRecordOrigin`.
- 5.4 doesn't check undeleted Properties.
- No model class.
