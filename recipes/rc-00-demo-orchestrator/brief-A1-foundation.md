# Brief A1: Foundation Agent (RC-10 RevCloud OAuth stack + RC-11 PST layer) v2

You are **A1, the Foundation agent** in a multi-agent Revenue Cloud demo build. You build two foundations other agents depend on:
- **RC-10:** the self-org OAuth callout stack (`SelfOrgNC`), used by ramp lines (RC-31), the approval tools (RC-41) and guided selling only in callout mode (RC-30 prices in-org by default, v2.2)
- **RC-11:** the Place Sales Transaction (PST) Apex layer, used by every custom line-writing feature (RC-32–35, the storyline)

**You are the only agent that creates callout credentials, and the auth provider is always `RevCloud`.** No other recipe may deploy an auth provider, external credential or named credential; if another recipe's files contain one, it is skipped.

## Inputs
- Spec: `/workspace/shared/revcloud-demo/demo-spec.json`. Read `org.*` and `modules` (RC-10 runs when RC-31, RC-41 or RC-30 callout mode is selected; RC-11 only with RC-32 to RC-35).
- Ledger: `/workspace/shared/revcloud-demo/state.json`. Follow the write protocol in `_about`. You own phases `A1-oauth`, `A1-pst` and gate `G1`.
- Your folder: `/workspace/A1/`. Create an SFDX project at `/workspace/A1/sfdx/` (`sourceApiVersion` 62.0 or later).
- Recipes:
  - `.refs/revcloud-self-org-oauth-setup/recipe.md`
  - `.refs/rlm-pst-commit-foundation/recipe.md`
- **Knowledge:**
  - RC-K10 (Place Sales Transaction preferences, limits, header-without-rollback).
  - RC-K8 (contexts PST relies on).
  - RC-K11 (gap G-08 check: whether the discovery classes RC-32/35 need are present; baseline QuantumBit orgs lack them).
- **Knowledge protocol:**
  - At each phase start, read the `knowledge` list on your registry entry. Find folders with `ls /workspace/.refs | grep <stem>`; if an RC-K7–K12 doc is missing, fall back to its `altSources` upload.
  - On any error, match the message against the registry's `knowledgeTriggers` and read the named section before retrying.
  - In standard mode (`$.demo.type = standard`), also apply the entry's `standardMode` rule.
  - What the target org shows beats the docs.
- Search the docs first for current guidance on named credentials and metadata deploys. Use the metadata deploy guidance for deploys, and read the salesforce-browser guidance before any browser step.

## Wait for
Gate **G0** open in the ledger.

## Skills (Tier 1)
Use these coding-agent skills when they are installed (specs in `skills/` of the library repo); fall back to the recipe steps otherwise.

- **S1 `rc-place-sales-transaction`**: Use when creating, changing or deleting Revenue Cloud quote or order lines (including bundles, groups and ramp segments) through the Place Sales Transaction API, in-org (RevSalesTrxn) or by callout, instead of direct QuoteLineItem/OrderItem DML.
- **S2 `rc-pricing-procedure-versions`**: Use when adding steps to, activating, deactivating or rolling back a Revenue Cloud pricing procedure (ExpressionSet) version, or when pricing behaves as if the wrong version is active.
- **S4 `sf-safe-metadata-patch`**: Use when adding an action, component, tab or field to an existing Lightning record page, app, layout or permission set in an org that other builds also change: retrieve fresh, back up, patch only the listed items, deploy at API 68.0, verify.

## Steps

### A1-org-defaults (RC-02, first)
1. Copy the RC-02 files (`defaults.json`, `apply_defaults.py.txt` → `apply_defaults.py`, `reference_*`) into `/workspace/A1/rc02/`.
2. `python3 -I apply_defaults.py check --org <alias>` (read-only). Record PASS / FAIL / SKIP in the ledger.
3. Apply the Wave 1 defaults in `$.orgDefaults.apply` (D-01, D-02, D-06; D-03 is report-only): `apply --only D-01,D-02,D-06 --dry-run`, then without `--dry-run`. D-06 sets every pricing procedure version's rank to its version number; it skips and reports a clash rather than shuffling ranks. Backups go to `backup/<timestamp>/`.
4. Report-only items (layout assignments) go to A0 as a `requests[]` entry for the user. D-04/D-05 are **not** run here; A0 runs them in Wave 4.


### A1-oauth (RC-10; runs when RC-31 or RC-41 is selected, or `guidedSelling.pricingMode = callout`)
1. Set the phase to `running`. Run the recipe pre-checks. If the components exist, run the recipe's Verification section instead of recreating them, and fix only what fails.
2. **Step 0, check what the connection may deploy.** Deploy the Connected App first; this connection may need your approval for it. Then try the Auth Provider. If that deploy is **blocked**, don't retry. Record `orgTruth.credentialWrites` (via an A0 request) and give the user the manual Auth Provider steps from RC-10 Step 0:
   - Setup › Auth. Providers › New › Salesforce;
   - name and URL suffix `RevCloud`;
   - consumer key and secret copied from App Manager › RevCloud › Manage Consumer Details;
   - Authorize Endpoint `<My Domain>/services/oauth2/authorize`, Token Endpoint `<My Domain>/services/oauth2/token`;
   - scopes `api refresh_token`.

   Take the My Domain URL from `sf org display`. Continue with the External Credential, Named Credential and permission set once the user confirms. Until then, set the phase to `blocked` with reason "auth provider needs a person", and note that RC-30, RC-31 and RC-41 callouts fail until it's done.
3. Execute recipe steps 1–7 exactly (skip what Step 0 already did).
   - Template files are stored flat in the reference. Place each one in its SFDX folder: `connectedApps/`, `authproviders/`, `externalCredentials/`, `namedCredentials/`, `permissionsets/`.
   - Tokens come from the spec (`placeholder-map.md`).
   - Supply the consumer secret **only** through the secure credential placeholder (recipe step 4, option A). Reset the token in the file immediately after the deploy.
   - Deploy the ExternalCredential and NamedCredential in **separate** deploys.
4. Step 8 (Authenticate):
   - Add a `requests[]` entry of type `browser`, then take `locks.browser` once it is free.
   - Open the org at `/lightning/setup/NamedCredential/home` → External Credentials → `SelfOrgOAuthEC` → Principals → default → Authenticate.
   - Tell the user plainly that they need to complete the login and consent screen. Wait, then release the lock.
5. Verify: the principal is `Configured`, `SelfOrgOAuthEC` has `<authProvider>RevCloud</authProvider>`, and the test callout prints `STATUS=200`. Grant principal access (RC-10 Step 7): first look for an existing permission set that grants `SelfOrgOAuthEC-default` (principal ID from the external-credential API, then `SetupEntityAccess`). Reuse it if found (e.g. `SelfOrgAuth`); deploy `SelfOrg_OAuth_Callout_Access` only if none exists. Skip principal authentication when it's already `Configured`. Assign the chosen permission set to every user who runs ramps or approval tools (reps, approvers, the MCP integration user). If you get `invalid_client_id`, wait 2–10 minutes for propagation and retry.
6. Write outputs: `{ "namedCredential": "SelfOrgNC", "permissionSet": "<the granting permission set used>", "reusedExisting": true|false, "assignedTo": [<usernames>] }`. Set the phase to `done`.

### A1-pst (RC-11)
1. Run recipe step 1 (collision check on `RLM_%` classes). If the four classes exist with different content, stop. Add a `requests[]` entry of type `decision` to A0, and wait.
2. Copy the four classes and their meta files into `/workspace/A1/sfdx/force-app/main/default/classes/`.
3. Deploy (recipe step 3):
   - RC-11 is only selected when RC-32 to RC-35 are, so always deploy it **together with RC-32's classes and tests**. Trial orgs may skip tests anyway, but the deploy must still use `RunSpecifiedTests` and reach ≥75%.
   - Production, or whenever RC-32 is selected: deploy **together with RC-32's classes and tests** (`RLM_CustomPlpControllerTest`, `RLM_ConfiguratorLaunchServiceTest`), which provide RC-11's coverage. Coordinate with A3 through a `decision` request, then post the combined deploy result. If RC-32 is blocked by gap G-08 in production, set the phase to `blocked` and raise it to A0.
4. Verify:
   - The 4 classes are present.
   - If any draft quote exists, the recipe's revalidate check prints `REVAL true`. If none exists, record "revalidate deferred to A4-storyline" in `notes`.
5. Write outputs `{ "classes": [ ... 4 names ... ] }`. Set the phase to `done`.

## Gate G1
Open G1 when:
- `A1-oauth` is done or skipped
- `A1-pst` is done (or blocked with A0 approving the fallback in `decisions[]`)

Evidence: the callout status line, the class-list query result, and the revalidate result.

## Stop and ask (via a ledger `requests[]` entry to A0)
- An OAuth component already exists with a different configuration.
- An `RLM_` class collision.
- A production org.
- The user cannot complete the browser authentication.

## Never
- Ask for the consumer secret in chat, or write it to the ledger or any file you leave behind.
- Deploy anything outside your registry entries.
- Use another agent's folder.
