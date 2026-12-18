# RC-02 capture notes: the source demo org (Dec 15, 2026)

Read-only retrieve at API 66.0 from the source demo org (alias `<source-org-alias>`). Files are in `reference/`. Baseline for comparison: a second test org (`<test-org-alias>`), an older template with its own additions (RC-80 and other recipes).

| Item | Assigned / used by | Recorded setup | vs test org |
|---|---|---|---|
| Opportunity action `RLM_New_Quote` ("New Quote") | `RLM_Opportunity_Record_Page` | Flow action → `RLM_Create_New_Quote` | Same |
| Flow `RLM_Create_New_Quote` (active v7) | New Quote | `Create_Quote` sets CurrencyIsoCode, PartnerAccountId (Account → Primary Reseller), RLM_Distributor_Account__c (Primary Reseller → Primary Distributor); apiVersion 68.0 | Those 3 assignments are new; the test org lacks the 3 fields |
| `RLM_Opportunity_Record_Page` | Opportunity | 12 highlight buttons (order and visibility in D-04); Contract field; tabs Details, Collaborate, Activity, Related | test org: 7 buttons (RLM_ Close Won), no Contract field, extra "ACV & Revenue" tab |
| `RLM_Quote_Record_Page` | Quote | 11 highlight buttons with standard Create Contract and Initiate Sync; line-table columns and actions; tabs Quote Lines, Quote Special Terms, Statement of Work, Approvals, Details, Related | test org: RLM_CreateContract quick action, SyncQuote, ACV tab, fewer line columns |
| Layout `Quote-RLM Quote Layout` | System Administrator (master) | Standard Create Contract button; no clause checkboxes | test org: Quote.RLM_CreateContract + clause checkboxes |
| Layout `Quote-Quote Layout` | RLM Sales Operations, Standard User | As-is | Same |
| Layout `Account-RLM Account Layout` | System Administrator (master) | As-is | Same |
| Layout `Account-Account Layout` | Standard User (master); System Administrator, RLM Sales Operations, Standard User (Business Account record type) | As-is | Same |
| Pricing procedure ranks (D-06) | Pricing engine | Default Pricing V1 v1/rank 1, V2 v2/rank 2 (V2 was rank 1 until the user corrected it on Dec 15); **DISTI `RLM_PRM_DISTI_Pricing_Procedure_V1` is version 2 / rank 1**, left as-is in the source demo org (noted only; D-06 would set rank 2) | All 17 ranked versions already have rank = version |

Fields `Account.RLM_Primary_Reseller__c`, `Account.RLM_Primary_Distributor__c` and `Quote.RLM_Distributor_Account__c` were created at org spin-up (Dec 9 12:15), so newer QuantumBit templates ship them.
