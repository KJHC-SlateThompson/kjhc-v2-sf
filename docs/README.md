# kjhc-v2-sf docs
Author: Slate Thompson
Status: stable
Last verified: 2026-12-22
Verified against: kjhc-v2-sf@feature/object-engines

Code-level docs for KJHC's Salesforce platform. Platform-level docs (data model, integrations, decisions, glossary) live in kjhc-docs: `kjhc-docs:platforms/salesforce/overview.md`.

- [architecture.md](architecture.md): domains, layers, trigger and called-operation pipelines, package, errors
- [conventions.md](conventions.md): naming, class structure, factories, picklists, engines
- [development.md](development.md): sandbox, deploy, test, logs, branching
- [cli-cheatsheet.md](cli-cheatsheet.md): general git and `sf` command reference

## Engines
One doc per object, next to its class. Each covers what runs, when, and its tests.
- [KJ_Engine_Account](../KJ_Engine/main/default/classes/account/KJ_Engine_Account.md)
- [KJ_Engine_Contact](../KJ_Engine/main/default/classes/contact/KJ_Engine_Contact.md)
- [KJ_Engine_CustomerProperty](../KJ_Engine/main/default/classes/customer_property/KJ_Engine_CustomerProperty.md)
- [KJ_Engine_Membership](../KJ_Engine/main/default/classes/membership/KJ_Engine_Membership.md)
- [KJ_Engine_HvacUnit](../KJ_Engine/main/default/classes/hvac_unit/KJ_Engine_HvacUnit.md)
- [KJ_Engine_Project](../KJ_Engine/main/default/classes/project/KJ_Engine_Project.md)
- [KJ_Engine_Job](../KJ_Engine/main/default/classes/job/KJ_Engine_Job.md)
