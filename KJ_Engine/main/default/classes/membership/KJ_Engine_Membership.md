# KJ_Engine_Membership

Author: Slate Thompson  
Last verified: 2026-12-22  
Location: `KJ_Engine/main/default/classes/membership/KJ_Engine_Membership.cls`  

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

**Objective.** Be the one place the Membership object's logic lives within the KJHC application network. All input is a `KJ_Tool_Package` handed to it by `KJ_Dispatch_Membership`. Outside systems never reach it directly.

**Outcomes**
- Every Membership has an Account, a start and an expiration.
- The expiration is always after the start.
- Problems are reported on the package, not thrown, so one bad record doesn't fail the rest of the batch.

**Scope.** The engine owns what happens to a Membership inside Salesforce. It writes to no other object. One Membership covers one HVAC Unit, so an Account can hold several at once. The unit side of that rule is in [KJ_Engine_HvacUnit](../hvac_unit/KJ_Engine_HvacUnit.md).

---

## 2. Making a change

Same cycle as [KJ_Engine_Account](../account/KJ_Engine_Account.md#2-making-a-change): observe, orient, decide, act. Nothing is done until the change is tested, deployed and documented here.

Membership-specific points:
- **Orient.** Rules about which unit a Membership covers belong in the HVAC Unit engine, since the lookup is on the unit.
- **Decide.** Don't block a second active Membership on an Account. One per unit is the rule, not one per Account.

---

## 3. Boundaries

| Part | Owns | Doesn't own |
|---|---|---|
| Engine | The Membership's logic inside Salesforce: the required Account, the default term and date validation | Talking to other systems |
| Controller (`KJ_Dispatch_Membership`) | Routing a package to the right engine method, and turning anything thrown into an exception on the package | Logic |
| Integration pipelines | None yet. The sync covers Account and Contact only. | What Salesforce does with a record once it's saved |
| User doctrine | How people work with Memberships, and the judgement calls the system can't make | Anything the system can enforce on its own |

**Example.** Whether a customer should renew is a judgement call for a person. That a renewal can't expire before it starts is the engine's.

---

## 4. Inputs and outputs

### Inputs

| Source | Path | Notes |
|---|---|---|
| People | Record edits and imports | Any field. |
| Apex | DML | No called operations. |

### Outputs

| Output | Notes |
|---|---|
| Membership changes | Set before save. No extra DML. |
| Exceptions | Added to `pkg.result`. The trigger applies them to the records. |

### Exceptions
**LOW** is recorded and the save goes through. **HIGH** and **FATAL** block the record. Every exception here is HIGH · `VALIDATION_ERROR`.

| Case | Operation |
|---|---|
| No Member Account on insert | 5.1 |
| An edit clears the Member Account | 5.1 |
| Expiration on or before the start | 5.5 |

---

## 5. Operations

The numbers match the method comments in the class.

### When each operation runs

| Operation | Before insert | Before update |
|---|:-:|:-:|
| 5.1 Require the member Account | ● | ● |
| 5.2 Default the start date | ● | |
| 5.3 Default the expiration | ● | |
| 5.4 Move the expiration with the start | | ● |
| 5.5 Require the expiration after the start | ● | ● |

No other trigger event runs anything yet.

### 5.1 Require the member Account
Method: `isMissingAccount`

On update, only clearing `Member_Account__c` is blocked. A blocked record skips the rest.

### 5.2 Default the start date
Method: `fillStartDate`

A blank `Membership_Start_Date__c` becomes today.

### 5.3 Default the expiration
Method: `fillExpirationDate`

A blank `Membership_Expiration_Date__c` becomes one year after the start.

### 5.4 Move the expiration with the start
Method: `moveExpiration`

When the start changes and the expiration was exactly one year after the old start, the expiration moves to one year after the new one. An expiration someone chose, or changes in the same edit, is left alone.

### 5.5 Require the expiration after the start
Method: `hasInvalidTerm`

Blocks an expiration on or before the start. On update it only runs when one of the dates changed.

---

## 6. Verification

Tested through the controller, the same way a real save reaches it. Each scenario runs as one mixed batch.

```
sf apex run test --class-names KJ_Dispatch_Membership_Test --result-format human --wait 10 --target-org kjhc-dev-org
```

| Operation | Tests |
|---|---|
| Routing | `receive_InvalidPackages_FailPath`, `receive_EmptyTriggerContext_HappyPath` |
| 5.1 | `insert_AccountValidation_MixedPath`, `update_TermAndAccount_MixedPath` |
| 5.2, 5.3 | `insert_FillsBlanks_HappyPath`, `insert_KeepsProvidedValues_HappyPath` |
| 5.4 | `update_TermAndAccount_MixedPath` |
| 5.5 | `insert_DateValidation_MixedPath`, `update_TermAndAccount_MixedPath` |
| All, at volume | `membershipTrigger_BulkBatch_HappyPath` (200 records through insert, update, delete and undelete) |

---

## 7. Status and gaps

**Status.** Deployed to dev on 2026-12-22, 113 of 113 local tests passing. Validated against prod the same day with the same result, but not deployed there yet.

**Gaps.**
- Moving a Membership to another Account doesn't take it off its unit.
- Nothing happens when a Membership expires. That needs a scheduled job, which isn't built.
- No model class.
