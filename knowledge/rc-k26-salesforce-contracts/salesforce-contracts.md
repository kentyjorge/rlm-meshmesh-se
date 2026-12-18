# RC-K26 Knowledge · Salesforce Contracts (CLM) in Revenue Cloud

Release 264 (API 68.0). Used by RC-60, RC-40, RC-63/64 and RC-67.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), Salesforce Contracts, reviewed 05fd64ac. Paraphrased. Facts marked *measured upstream* come from 264 harness builds there.

## 1. Set it up in dependency order
1. **Access:** CLM feature enablement, edition and licences, permission set licences, permission sets, sharing, file access. Follow the persona and licence table rather than assigning every CLM licence. QB builds group the CLM admin, clause designer, document generation designer, Word designer and obligation manager permissions in one group.
2. **Contract creation:** contract and document record types, **contract types** and their configurations, defaults, and any Context Service mappings.
3. **Lifecycle:** state definitions, values, transitions, transition actions, and a matching status picklist. Check the configuration's object and `AppUsageType`.
4. **Authoring:** clause category configurations, document clause sets, clause versions and content tokens, kept aligned (see RC-40). Document templates and data mappers: RC-K5.
5. **Integrations** are separate, optional capabilities, each with its own licence: Microsoft 365, e-signature, community users, Contracts AI, search, analytics, obligations.

The QB build seeds clause categories, clause sets and the state model. It **doesn't** seed clause bodies or a full template library.

## 2. Quote → contract → order behaviours (feed RC-60)
- **Creating a contract from a synced quote blocks Create Order until you re-sync.** *Verified here* (Dec 18, 264): `createContract` with `contractPriceOption = CONTRACT_HEADER_ONLY` (what RC-60 uses) succeeded. `createOrdersFromQuote` straight afterwards was refused: "currently syncing with its opportunity and has uncommitted changes". It was still refused after about 60 seconds. **One `syncQuoteOpportunity` call fixed it**, and the order was created and linked to the contract. So a Close Won flow that creates the contract and then the order needs a **re-sync in between**.
- **Pricing-option variant (*measured upstream*):** with a contract pricing option that writes item prices, `createContract` also set `Quote.ValidationResult = TransactionIncomplete`. Create Order then refused with "prices aren't updated… Reprice All" until one Force reprice (Place Sales Transaction, `pricingPref` Force, `configurationMethod` Skip). With header-only pricing this did **not** happen here.
- **Start date defaults to the GMT calendar date**, not the user's local date, so east of UTC in the early hours it can be yesterday. It stays editable on a Draft contract; `EndDate` recalculates from `ContractTerm`.
- **Order-triggered contract creation** (the build's order-contract flow) ships **Draft**. When active, it skips amend-only orders and orders without subscriptions.
- **Asset Contract Relationships** are created at activation **only** when the contract carries an `AppUsageAssignment` for Revenue Lifecycle Management. Without it, assets are created but aren't linked. (*Measured upstream*)
- `createContract` from an **order** creates no contract item prices; from the **quote** with net-unit-price pricing, every product is priced. An order already linked to a contract is refused.

## 3. Locks on an activated contract (*measured upstream*)
- **Start date:** movable on a bare activated contract. It's refused once a linked order exists (a Draft order counts) or once asset contract relationships exist. With item prices, a later date is refused and an earlier one is allowed.
- **End date:** extending works; shortening below the item-price end is refused.

## 4. Diagnose in this order
Licence/feature → permissions and sharing → contract type and state configuration → Context Service mappings → content (clauses, templates) → workflow. Label any live check with org, release and date.

## 5. Read-back
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT ContractNumber, Status, StartDate, EndDate, ContractTerm, AccountId FROM Contract ORDER BY CreatedDate DESC LIMIT 10"
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, ValidationResult, CalculationStatus FROM Quote WHERE Id = '<QUOTE_ID>'"
```
After creating a contract from a quote, `ValidationResult` should return to a completed value only after the Force reprice.
