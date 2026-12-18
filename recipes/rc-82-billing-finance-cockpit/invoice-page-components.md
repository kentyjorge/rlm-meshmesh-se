# Invoice record page: add the billing controls

The recipe does not ship whole Invoice record pages, because those pages are org-specific. Add the two components to the org's active Invoice page in either of these ways:

**Lightning App Builder:** open an Invoice › gear › Edit Page › drag **adInvoiceControls** (Approve / Post / PO / Credit request / Take payment) to the top of the right column and **adInvoiceJournals** (GL journal lines) under the Details tab › Save › Activate.

**Metadata:** retrieve the active page (for example `RLM_Billing_Invoice_Record_Page`), paste these into a region's `<itemInstances>` list, and deploy:

```xml
<itemInstances>
    <componentInstance>
        <componentName>adInvoiceControls</componentName>
        <identifier>adInvoiceControls</identifier>
    </componentInstance>
</itemInstances>
<itemInstances>
    <componentInstance>
        <componentName>adInvoiceJournals</componentName>
        <identifier>c_adInvoiceJournals</identifier>
    </componentInstance>
</itemInstances>
```
