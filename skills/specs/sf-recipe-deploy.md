# S5 · `sf-recipe-deploy`

**Tier 1** · score 11/12 (recurrence 3, variability 2, risk 3, tooling ready 3) · size M · status: proposed

## Description (front matter)

> Use when deploying a recipe's files to an org: lay flat recipe files into an SFDX project (or unpack a JSON source bundle), pre-check name collisions, deploy in dependency order with specified tests, and re-run tests explicitly.

## Use when

- Any recipe that ships metadata (Apex, LWC, flows, objects, reports)
- Re-deploying after a rename or prefix change

## Do not use for

- Patching existing shared pages (S4)

## Inputs

- recipe folder or bundle JSON
- file → path map (Object.Field.field-meta.xml, lwc.<name>.*)
- test classes
- deploy order groups
- apiVersion (68.0, with fallback to the org maximum)

## Operations

1. **Lay out / unpack**
   - Map flat files to force-app paths; unpack bundles with the shared unpacker (reads dict-keyed and list layouts); verify checksum; path-safety check
2. **Collision preflight**
   - Tooling queries for ApexClass, ApexTrigger, Flow, LWC, QuickActionDefinition, CustomObject/Field names; stop and ask on collision
3. **Ordered deploy**
   - fields/objects → report types → Apex → LWC → flows → pages/tabs/app/permission sets → reports → dashboards
   - Dry run first (deploy start --dry-run; validate does not accept NoTestRun)
   - --test-level RunSpecifiedTests with the recipe's tests, even in orgs that skip tests
4. **Explicit tests**
   - If the deploy reports "0 tests" / "Total: 0", run sf apex run test for the classes and check coverage >= 75%

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-80-revenue-dashboards/unpack.py.txt` | shared unpacker (reads both bundle layouts; identical copy in RC-82) |
| `recipes/rc-80-revenue-dashboards/deploy.sh.txt` | ordered deploy, --validate |
| `recipes/rc-82-billing-finance-cockpit/deploy.sh.txt` | placeholder substitution in a temp copy (--running-user, --approver) |

## Guardrails (known errors and fixes)

- "Expected --test-level=NoTestRun to be one of..." on validate: use deploy start --dry-run
- "Invalid apiVersion 68.0": lower to the org maximum in meta files and sfdx-project.json
- Page.<name> does not exist: deploy pages before Apex
- Reference-only files (SOURCE_*, legacy-*) must not be deployed
- Create force-app/ before retrieve in a new project
- Some trial orgs finish a `RunSpecifiedTests` deploy with **0 tests run** and no coverage gate. Always run the named tests afterwards (`sf apex run test … -c`), and record coverage for a stricter target org.
- McpServerDefinition: deploy the Apex classes first, so the `aa:apex-<Class>` API Catalog entries resolve. Then reconnect the client (RC-36, RC-K29).

## Verification (read-only)

- Deploy status Succeeded; tests pass; coverage per class >= 75%
- Every component in the recipe manifest exists by query

## Reference material

- `recipes/rc-00-demo-orchestrator/recipe.md`

## Recipes that will call it

every build recipe

## Resolved conflict

C6 resolved in main 7e39f05: RC-80 and RC-82 share one unpack.py that reads both bundle layouts.

## Proposed package layout

```
skills/sf-recipe-deploy/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
