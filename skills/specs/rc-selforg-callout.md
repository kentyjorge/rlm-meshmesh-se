# S14 · `rc-selforg-callout`

**Tier 2** · score 9/12 (recurrence 2, variability 1, risk 3, tooling ready 3) · size S · status: proposed

## Description (front matter)

> Use when a Revenue Cloud build needs Apex callouts to the same org: set up or verify the RevCloud connected app, auth provider, external and named credential, grant principal access, and run the test callout.

## Use when

- RC-31 ramps, RC-41 approval preview, RC-30 callout mode
- Callout returns 401 or "couldn't access the credential"

## Do not use for

- In-org pricing (no callout needed)

## Inputs

- My Domain URL, contact email
- consumer secret (secure placeholder only)
- users to grant

## Operations

1. **Check first**
   - Reuse an existing stack: auth provider RevCloud, EC SelfOrgOAuthEC, NC SelfOrgNC; find permission sets that already grant the principal
2. **Set up (if missing)**
   - Separate ordered deploys: ConnectedApp → AuthProvider → ExternalCredential → NamedCredential → PermissionSet; authenticate the principal in the browser
3. **Verify**
   - Test callout GET /limits through callout:SelfOrgNC returns 200

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-10-self-org-oauth/test-callout.apex.txt` | test callout |
| `recipes/rc-10-self-org-oauth/recipe.md` | tokenised templates and order |

## Guardrails (known errors and fixes)

- Never create a second auth provider
- "External Credential doesn't exist": deploy the EC first, separately
- invalid_client_id: connected app not propagated (2-10 min)
- redirect_uri_mismatch: use My Domain
- "We couldn't access the credential(s)": user lacks principal access

## Verification (read-only)

- Callout status 200; principal Configured

## Reference material

- `knowledge/rc-k12-approval-orchestration`

## Recipes that will call it

RC-10, RC-30 (callout mode), RC-31, RC-41

## Resolved conflict

C7 resolved in main 7e39f05: RevConnectCallout defaults to API 68.0 in RC-30 and RC-31; RC-52 no longer uses jq.

## Proposed package layout

```
skills/rc-selforg-callout/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
