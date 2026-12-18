# RC-K21 Knowledge · Asset Lifecycle in Depth (amend, cancel, renew, swap)

Release 264 (API 68.0). This builds on RC-K9 (data model). It's used by RC-60/61/62, RC-63/64/64.1, RC-67 and RC-84.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), asset lifecycle changes and renewal asset creation, reviewed 05fd64ac. Paraphrased. Points marked *measured upstream* were tested on 264 orgs there. Points marked *verified here* were re-checked on our QuantumBit admin demo org.

## 1. How assets come to exist
- Assets are created by **quote → order → activation**, never by inserting `Asset` rows. Activation derives lifecycle dates, state periods (quantity, amount, MRR) and the initial-sale action. (*Verified here*, RC-67.)
- **Quantity and MRR live on `AssetStatePeriod`.** `Asset.Quantity` can be blank. (*Verified here.*)
- Activation fails unless the account has a **shipping address and a bill-to contact**. (*Verified here.*)
- After activation, the QuantumBit renewal flow creates a renewal opportunity per account and end date. Upstream found it can create duplicates when two orders share an account and end date. (*Measured upstream; single-order case verified here.*)

## 2. Which assets you can act on
- **Amend, renew and cancel act on top-level (root) assets.** Cancelling or renewing a bundle component on its own, or swapping a component asset, is refused. To remove a component, amend the root and set the component line to −n.
- A future-dated renewal blocks a second renewal of the same asset ("already renewed").
- A renewal dated before a scheduled one overrides later state periods. A cancellation is terminal: no further amend, renew or cancel.
- If a source document lists several changes, run them **in effective-date order on the same assets**, each one through activation, rather than each from a fresh asset.

## 3. Mapping a change policy
| Customer rule | Platform action | Watch for |
|---|---|---|
| "New units co-term with the existing term and are charged for the time left" | Amendment (`quantityChange` > 0) on the root | The amendment keeps the subscription end date |
| "Tiered price re-evaluated on the combined quantity" | Amendment | As shipped, the amendment line's volume tier sees the **delta**, not the total. Test it |
| "Swap plan A for plan B" | Swap action (or an amendment that removes A and adds B) | A swap is an add plus a negative amendment, co-termed by day. Both lines share a `ReplacementGroupId`. Swap the root, not a component |
| "Credit for unused time on early cancel or reduction" | Cancellation, or an amendment with `quantityChange` < 0 | See §5 for how credits are calculated |
| "Renew at current net plus N%" | Renewal plus a price revision policy | One-time lines renew at quantity 0. Evergreen assets take no renewal uplift |
| "Escalate N% a year" | Group ramp with uplift (RC-31 / RC-K22) | API-built ramped bundles with one-time or evergreen children can't be amended later |
| "Changes must still satisfy configuration rules" | Amend or swap with rules on | A rule can silently remove a line, or add a required line dated today |

## 4. Where the price lands
- On **renewal, cancellation and negative amendment** lines, the unit price moves to `QuoteLineDetail` / `OrderItemDetail` rows and the parent `UnitPrice` is null. A positive API amendment keeps it on the parent; a positive UI amendment moves it.
- A reduction draws from earlier lots **last in, first out**. A renewal prices each lot on its own row.
- Read detail rows or `GrandTotal`, not a line-level roll-up. This matters for dashboards and RC-80/81.
- An amendment keeps the asset's price book and currency. A price book entry change moved the amendment line's list price but not its net price (one asset, upstream).
- The amend action takes a **dateTime** start (`yyyy-MM-ddTHH:mm:ss`). A plain date returns `INVALID_DATE_FORMAT`.

## 5. Credits follow the selling model
| Selling model | Credit on the quote | Credit on the invoice |
|---|---|---|
| One-time | Full price | Full price |
| Evergreen | One period | **By day.** E.g. a 2,000/month line reduced by one unit: −2,000 on the quote, −1,000 invoiced |
| Term Defined | Quantity × net unit price × remaining periods, **counted from the asset start** (not the calendar) | Matches the period math |

Cancelling a bundle root credits each Term Defined child by day using **the child's own term**, the one-time child in full, and the root 0. In a demo, state the quote and invoice values separately.

## 6. Never reprice after activation
After the order is activated, a full reprice (Force) of a **renewal** or **cancellation** quote set its totals to 0 (*measured upstream*). Amend-add and Evergreen reductions were unchanged. Ramped quotes and other shapes are untested, so treat them the same way. Read and record values **before** activating.

## 7. Attributes on amendments
A quantity change can reset configured attributes to their CML defaults when the asset's configurator node status is missing on its action-source rows. With the node status present, answers held. After each activation in a multi-step demo, **read attributes as well as prices**.

## 8. Linking renewals and amendments
- *Generate Renewal Quote* run on a renewal forecast opportunity links the quote to that opportunity; run without it, the quote is unlinked.
- `initiateAmendment` with `amendOpportunityId` returns a linked, priced quote in one call. With `amendRecordId`, it adds assets to an **existing open quote**. The developer guide lists that field as output only, but it works as input; duplicates are refused.
- Editing a renewal line's quantity through Place (Skip, then Force) reprices at the prior net price.

## 9. Read-back checklist after any lifecycle change
1. Each line's `QuoteAction.Type`, quantity change, start and end date.
2. Detail rows (`QuoteLineDetail` / `OrderItemDetail`) and `GrandTotal`.
3. Attributes compared with the source asset.
4. After activation: `AssetStatePeriod` (quantity, MRR, dates) and the new `AssetAction`.
5. The renewal opportunity: exactly one per account and end date.
