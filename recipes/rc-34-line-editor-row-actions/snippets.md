# Line Editor Row Actions – Code Snippets
> Extracted verbatim from `QuoteGroupWorkspaceController` / `quoteGroupWorkspace` (recipe `rlm-quote-group-workspace`). Paste into YOUR host Apex controller and LWC. Replace `QuoteGroupWorkspaceController` with <<HOST_CONTROLLER>>, and `Workspace` / `loadWorkspace(quoteId)` with your host's refreshed-payload type and loader. `requireQuote(quoteId)` must verify the quote exists and is readable WITH USER_MODE; `handled(msg)` returns `new AuraHandledException(msg)` with `setMessage(msg)`.

## Apex: deleteLine + deleteLineRecords (add to host controller)
Requires `quotePatch` and `placeWithPricing` (see the `rlm-reconfigure-bundle-line` snippets, section "PST helpers").
```apex
    /**
     * Deletes a parent or standalone quote line, with any configured components and their
     * relationships, in one Place Sales Transaction, then reprices.
     * @param quoteId Quote that owns the line
     * @param lineId Parent or standalone quote line
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace deleteLine(Id quoteId, Id lineId) {
        try {
            requireQuote(quoteId);
            if (lineId == null) {
                throw handled('A line is required.');
            }
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            Integer onQuote = [SELECT COUNT() FROM QuoteLineItem WHERE Id = :lineId AND QuoteId = :quoteId WITH USER_MODE];
            if (onQuote == 0) {
                throw handled('That line is not on this quote.');
            }
            Integer asComponent = [
                SELECT COUNT() FROM QuoteLineRelationship WHERE AssociatedQuoteLineId = :lineId WITH USER_MODE
            ];
            if (asComponent > 0) {
                throw handled('Delete is only available for parent and standalone lines.');
            }
            placeWithPricing('deleteLine', deleteLineRecords(quoteId, lineId));
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /** Header PATCH, relationship DELETEs, then line DELETEs deepest first with the root last. */
    @TestVisible
    private static List<RevSalesTrxn.RecordWithReferenceRequest> deleteLineRecords(Id quoteId, Id rootLineId) {
        Map<Id, Integer> depthByLine = new Map<Id, Integer>{ rootLineId => 0 };
        Set<Id> frontier = new Set<Id>{ rootLineId };
        for (Integer depth = 1; depth <= 5 && !frontier.isEmpty(); depth++) {
            Set<Id> next = new Set<Id>();
            for (QuoteLineRelationship rel : [
                SELECT AssociatedQuoteLineId
                FROM QuoteLineRelationship
                WHERE MainQuoteLineId IN :frontier
                WITH USER_MODE
            ]) {
                Id child = rel.AssociatedQuoteLineId;
                if (child != null && !depthByLine.containsKey(child)) {
                    depthByLine.put(child, depth);
                    next.add(child);
                }
            }
            frontier = next;
        }
        Set<Id> lineIds = depthByLine.keySet();
        List<RevSalesTrxn.RecordWithReferenceRequest> records = new List<RevSalesTrxn.RecordWithReferenceRequest>{
            quotePatch(quoteId)
        };
        Integer idx = 0;
        for (QuoteLineRelationship rel : [
            SELECT Id
            FROM QuoteLineRelationship
            WHERE MainQuoteLineId IN :lineIds OR AssociatedQuoteLineId IN :lineIds
            WITH USER_MODE
        ]) {
            records.add(new RevSalesTrxn.RecordWithReferenceRequest(
                'refDelRel' + idx,
                new RevSalesTrxn.RecordResource(QuoteLineRelationship.SObjectType, 'DELETE', rel.Id)
            ));
            idx++;
        }
        for (Integer depth = 5; depth >= 0; depth--) {
            for (Id lid : lineIds) {
                if (depthByLine.get(lid) == depth) {
                    records.add(new RevSalesTrxn.RecordWithReferenceRequest(
                        'refDelLine' + idx,
                        new RevSalesTrxn.RecordResource(QuoteLineItem.SObjectType, 'DELETE', lid)
                    ));
                    idx++;
                }
            }
        }
        return records;
    }
```

## HTML: header cell (first column of the lines table)
```html
<th scope="col" class="row-actions"><span class="slds-assistive-text">Actions</span></th>
```

## HTML: row cell (first cell of each line row; `line` is the for:each item)
```html
                                            <td class="row-actions">
                                                <template lwc:if={line.showActions}>
                                                    <lightning-button-menu
                                                        alternative-text={line.actionsLabel}
                                                        title={line.actionsLabel}
                                                        icon-name="utility:down"
                                                        icon-size="x-small"
                                                        menu-alignment="left"
                                                        data-line={line.id}
                                                        onselect={handleRowAction}
                                                        disabled={isSaving}
                                                    >
                                                        <template lwc:if={line.isConfigurable}>
                                                            <lightning-menu-item
                                                                value="configure"
                                                                label="Configure"
                                                                prefix-icon-name="utility:settings"
                                                            ></lightning-menu-item>
                                                        </template>
                                                        <lightning-menu-item
                                                            value="delete"
                                                            label="Delete Line"
                                                            prefix-icon-name="utility:delete"
                                                        ></lightning-menu-item>
                                                    </lightning-button-menu>
                                                </template>
                                            </td>
```
Bump every full-width `colspan` (group header / empty-state rows) by +1.

## LWC JS: imports
```js
import deleteLine from '@salesforce/apex/<<HOST_CONTROLLER>>.deleteLine';
import LightningConfirm from 'lightning/confirm';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
```

## LWC JS: handlers (configureLine comes from the reconfigure recipe)
```js
    async handleRowAction(event) {
        const action = event.detail.value;
        const lineId = event.currentTarget.dataset.line;
        if (!lineId || this.isSaving) {
            return;
        }
        if (this.hasPendingEdits) {
            this.error = 'Save or cancel your line edits first.';
            return;
        }
        if (action === 'configure') {
            await this.configureLine(lineId);
        } else if (action === 'delete') {
            await this.deleteLineWithConfirm(lineId);
        }
    }

    async deleteLineWithConfirm(lineId) {
        const line = this.lines.find((item) => item.id === lineId);
        const name = (line && line.productName) || 'this line';
        const confirmed = await LightningConfirm.open({
            label: 'Delete Line',
            message: `Delete ${name} and any options configured under it?`,
            variant: 'header',
            theme: 'warning'
        });
        if (!confirmed) {
            return;
        }
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await deleteLine({ quoteId: this.recordId, lineId });
            this.applyWorkspace(workspace, true);
            this.dispatchEvent(
                new ShowToastEvent({ title: 'Line deleted', message: `${name} was removed.`, variant: 'success' })
            );
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }
```

## LWC JS: row decoration (adds showActions; components get no menu)
```js
function decorateLine(line, dirtyFields) {
    const dirty = dirtyFields || {};
    const isDirty = Object.keys(dirty).length > 0;
    return {
        ...line,
        startDateVal: inputDate(valueOrOriginal('startDate', dirty, line)),
        endDateVal: inputDate(valueOrOriginal('endDate', dirty, line)),
        quantityVal: inputNumber(valueOrOriginal('quantity', dirty, line)),
        discountVal: inputNumber(valueOrOriginal('discount', dirty, line)),
        listPriceDisplay: formatMoney(line.listPrice, line.currencyCode),
        netUnitPriceDisplay: formatMoney(line.netUnitPrice, line.currencyCode),
        netTotalPriceDisplay: formatMoney(line.netTotalPrice, line.currencyCode),
        showActions: !line.isComponent,
        actionsLabel: `Actions for ${line.productName || 'line'}`,
        productClass: line.isComponent ? 'product product_component' : 'product',
        rowClass: isDirty ? 'line-row line-row_dirty' : 'line-row'
    };
}
```

## CSS
```css
.line-table th.row-actions,
.line-table td.row-actions {
    width: 2.5rem;
    padding-left: 2px;
    padding-right: 2px;
    text-align: center;
}
```
