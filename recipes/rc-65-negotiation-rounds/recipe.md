# RC-65 Deal Desk · Negotiation Rounds (deep-clone rounds → sync the winner)

> **Status: validated** on a QuantumBit admin demo org (Release 264, Dec 18 2026). It ran twice: Acme (5% → 15%) and Global Media (0% → 10%). Each round was cloned, renamed, repriced and checked, and the winner was synced to the opportunity. It adds **no configuration**.
> Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), quote negotiation rounds, reviewed 05fd64ac. The script is rewritten for this recipe.

## Overview
Demo story: "Round 1 goes out at list minus 5%. The customer pushes back. Deal desk clones it into Round 2 at 15% (which re-triggers approval). Round 2 wins, is synced to the opportunity, and becomes the order."

- **One round = one quote**, deep-cloned from the previous round on the **same opportunity**.
- Clone headlessly with `POST /connect/rev/sales-transaction/actions/clone` `{"salesTransactionId": <quote>, "recordIds": [<quote>]}`.
- **Only one quote syncs per opportunity.** Sync the winner with the `syncQuoteOpportunity` action. **Never** write `Opportunity.SyncedQuoteId`: with asynchronous opportunity sync on, that leaves the quote "syncing" with no opportunity products, and Create Order then refuses it.

## Prerequisites
- A QuantumBit org; an account with a shipping address and a contact.
- Optional: RC-41/RC-42 approvals, so the deeper-discount round re-triggers approval.

## Files
- `negotiation_rounds.py.txt`: rename it to `.py` and run it with `python3`. It needs RC-67's `build_history.py` (rename its `.py.txt` to `.py`) in the same folder.

## Steps

### Step 1: Run the rounds
```bash
python3 negotiation_rounds.py --org {{ORG_ALIAS}} --account "Acme" --skus QB-API,QB-FLO-STRT \
    --discounts 5,15 --quantity 2 --deal-name "Acme Platform Expansion"
```
For each round after the first, the script:
1. Clones the previous round and waits for `CalculationStatus` to settle.
2. **Aligns attributes with the source** (see rule 3).
3. Renames the quote "‹deal› – Round N" and restores the header fields the clone blanks (`Description`, `ExpirationDate`).
4. Sets the new line discount through Place Sales Transaction (PATCH, Force pricing), so the quote stays priced.

It then syncs the last round. `--round1 <quoteId>` resumes from an existing Round 1.

### Step 2 (optional): Approval per round
Submit the winning round for approval (RC-41 tools or the quote's Submit for Approval). **Approval work items aren't copied to a clone.** Every round is approved from scratch, and Smart Approval skipping applies only to a resubmission of the same quote.

### Step 3 (optional): Order the winner
Order of operations:
1. Set status (Accepted), plus any other quote edits.
2. Sync.
3. `createOrdersFromQuote`.

If you edit the quote after syncing, Create Order can refuse it as "currently syncing". Retry after about 15 seconds, or sync again.

## Rules learned in validation
1. **Rename every clone.** It arrives as "‹name› Copy". No field links a clone to its source, so the opportunity and the name carry the round order.
2. **Header fields can come back blank or at their defaults.** `Description` and `ExpirationDate` were blank. Upstream also saw custom picklists and checkboxes reset. Write back every round header field that matters.
3. **A clone can add a default attribute, and it changes the price.** A line with **no** attribute row came back **with** the product's default (Additional API gained `Type = Flex`). Attribute-based pricing then cut Round 2's API line from 25,500 to 17,000. The script removes attribute rows the source didn't have before repricing. Verify by comparing `QuoteLineItemAttribute` between rounds.
4. **Force repricing on the source round doesn't reproduce the drift.** It's specific to the clone, so check every clone and not just the final total.

## Verification (org read-back)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, CalculationStatus, GrandTotal, Description, ExpirationDate, IsSyncing FROM Quote WHERE OpportunityId = '<OPP_ID>' ORDER BY CreatedDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT Quote.Name, Product2.Name, Quantity, Discount, NetTotalPrice FROM QuoteLineItem WHERE Quote.OpportunityId = '<OPP_ID>' ORDER BY Quote.CreatedDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT QuoteLineItem.Quote.Name, AttributeDefinition.Name, AttributeValue FROM QuoteLineItemAttribute WHERE QuoteLineItem.Quote.OpportunityId = '<OPP_ID>'"
sf data query -o {{ORG_ALIAS}} -q "SELECT SyncedQuote.Name, Amount, (SELECT Product2.Name, TotalPrice FROM OpportunityLineItems) FROM Opportunity WHERE Id = '<OPP_ID>'"
```
Validated results:

| Deal | Round 1 | Round 2 | Synced | Opportunity amount |
|---|---|---|---|---|
| Acme Platform Expansion (2 × Additional API + 2 × Additional Flows) | 5% → 74,100 | 15% → 66,300 (after attribute fix) | Round 2 | 66,300 |
| Global Media Renewal Negotiation (Additional API + Additional Messages) | 0% → 45,000 | 10% → 40,500 (script removed the clone-added attribute automatically) | Round 2 | 40,500 |

## Cleanup
Draft rounds can be deleted. Keep the losing rounds as negotiation history for the demo. Records carry "RC-65" in the opportunity name.

## Notes
- **Internal-only rounds** (a what-if the customer never sees) aren't a platform feature. Build and test a gate yourself, such as a flag field plus validation on status, sync, document and order. Note that a clone of the internal round comes back **unflagged**.
- Concepts and carry-over details: RC-K23.
