# Reconfigure Bundle Line – Code Snippets
> Extracted verbatim from `QuoteGroupWorkspaceController` / `quoteGroupWorkspace` (recipe `rlm-quote-group-workspace`). Paste into YOUR host Apex controller and LWC. Replace `QuoteGroupWorkspaceController` with <<HOST_CONTROLLER>>, and `Workspace` / `loadWorkspace(quoteId)` with your host's refreshed-payload type and loader. `requireQuote(quoteId)` must verify the quote exists and is readable WITH USER_MODE; `handled(msg)` returns `new AuraHandledException(msg)` with `setMessage(msg)`.

## Apex: launch + commit (add to host controller)
```apex
    /**
     * Builds the Product Configurator launch for an existing bundle root line.
     * @param quoteId Quote that owns the line
     * @param lineId Bundle root quote line
     * @return JSON {flowApiName, configuratorContext}
     */
    @AuraEnabled
    public static String getReconfigureLaunch(Id quoteId, Id lineId) {
        try {
            requireQuote(quoteId);
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            RLM_ConfiguratorLaunchService.Launch launch = RLM_ConfiguratorLaunchService.buildReconfigureLaunch(header, lineId);
            return JSON.serialize(new Map<String, Object>{
                'flowApiName' => launch.flowApiName,
                'configuratorContext' => launch.configuratorContext
            });
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            throw handled(ex.getMessage());
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Saves the configurator's result for an existing bundle: updates kept lines, adds new components,
     * removes dropped ones, and reprices, all in one Place Sales Transaction.
     * @param quoteId Quote that owns the bundle
     * @param lineId Bundle root quote line
     * @param transactionContextJson Configurator save payload (detail.transactionContext)
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace commitReconfigured(Id quoteId, Id lineId, String transactionContextJson) {
        try {
            requireQuote(quoteId);
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            Object parsed = JSON.deserializeUntyped(transactionContextJson);
            if (!(parsed instanceof Map<String, Object>)) {
                throw handled('The configuration could not be read.');
            }
            System.debug(LoggingLevel.INFO, 'QuoteGroupWorkspace.commitReconfigured context = ' + transactionContextJson);
            RLM_SalesTransactionGraphBuilder.Built built = RLM_SalesTransactionGraphBuilder.forReconfiguredTree(
                header,
                (Map<String, Object>) parsed,
                lineId
            );
            if (built.lineCount > 0) {
                RLM_PlaceSalesTransaction.Result res = RLM_PlaceSalesTransaction.commitConfigured(built.graphName, built.records);
                if (!res.isSuccess) {
                    throw handled(res.errorMessage);
                }
            }
            return loadWorkspace(quoteId);
        } catch (RLM_SalesTransactionGraphBuilder.GraphException ex) {
            throw handled(ex.getMessage());
        } catch (JSONException ex) {
            throw handled('The configuration could not be read.');
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

```

## Apex: line rows with isComponent / isConfigurable and bundle ordering
`LineRow` needs at least `@AuraEnabled` `id, groupId, productName, quantity, isComponent, isConfigurable` (plus any price columns you display).
Remove `CurrencyIsoCode` from the query if the org is not multi-currency.
```apex
    private static List<LineRow> linesForQuote(Id quoteId) {
        List<LineRow> rows = new List<LineRow>();
        Set<Id> componentLineIds = new Set<Id>();
        Map<Id, List<Id>> childIdsByMain = new Map<Id, List<Id>>();
        for (QuoteLineRelationship rel : [
            SELECT MainQuoteLineId, AssociatedQuoteLineId
            FROM QuoteLineRelationship
            WHERE MainQuoteLine.QuoteId = :quoteId
            WITH USER_MODE
        ]) {
            componentLineIds.add(rel.AssociatedQuoteLineId);
            if (!childIdsByMain.containsKey(rel.MainQuoteLineId)) {
                childIdsByMain.put(rel.MainQuoteLineId, new List<Id>());
            }
            childIdsByMain.get(rel.MainQuoteLineId).add(rel.AssociatedQuoteLineId);
        }
        for (QuoteLineItem line : [
            SELECT Id,
                QuoteLineGroupId,
                Quantity,
                StartDate,
                EndDate,
                ListPrice,
                UnitPrice,
                Discount,
                NetUnitPrice,
                NetTotalPrice,
                CurrencyIsoCode,
                Product2.Name,
                Product2.Type,
                Product2.ConfigureDuringSale
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
            WITH USER_MODE
            ORDER BY Product2.Name, Id
        ]) {
            LineRow row = new LineRow();
            row.id = line.Id;
            row.groupId = line.QuoteLineGroupId;
            row.productName = line.Product2 == null ? null : line.Product2.Name;
            row.quantity = line.Quantity;
            row.startDate = line.StartDate;
            row.endDate = line.EndDate;
            row.listPrice = line.ListPrice;
            row.salesPrice = line.UnitPrice;
            row.discount = line.Discount;
            row.netUnitPrice = line.NetUnitPrice;
            row.netTotalPrice = line.NetTotalPrice;
            row.currencyCode = line.CurrencyIsoCode;
            row.isComponent = componentLineIds.contains(line.Id);
            row.isConfigurable =
                !row.isComponent &&
                line.Product2 != null &&
                line.Product2.Type == 'Bundle' &&
                line.Product2.ConfigureDuringSale == 'Allowed';
            rows.add(row);
        }
        return bundleOrdered(rows, componentLineIds, childIdsByMain);
    }

    /** Keeps the name order for top-level lines and places each bundle's components right under it. */
    private static List<LineRow> bundleOrdered(List<LineRow> rows, Set<Id> componentLineIds, Map<Id, List<Id>> childIdsByMain) {
        if (childIdsByMain.isEmpty()) {
            return rows;
        }
        Map<Id, LineRow> rowById = new Map<Id, LineRow>();
        Map<Id, Integer> positionById = new Map<Id, Integer>();
        for (Integer i = 0; i < rows.size(); i++) {
            rowById.put(rows[i].id, rows[i]);
            positionById.put(rows[i].id, i);
        }
        List<LineRow> ordered = new List<LineRow>();
        Set<Id> placed = new Set<Id>();
        for (LineRow row : rows) {
            if (!componentLineIds.contains(row.id)) {
                appendWithChildren(row, rowById, positionById, childIdsByMain, ordered, placed, 0);
            }
        }
        for (LineRow row : rows) {
            if (!placed.contains(row.id)) {
                ordered.add(row);
            }
        }
        return ordered;
    }

    private static void appendWithChildren(
        LineRow row,
        Map<Id, LineRow> rowById,
        Map<Id, Integer> positionById,
        Map<Id, List<Id>> childIdsByMain,
        List<LineRow> ordered,
        Set<Id> placed,
        Integer depth
    ) {
        if (row == null || placed.contains(row.id) || depth > 5) {
            return;
        }
        ordered.add(row);
        placed.add(row.id);
        List<Id> children = childIdsByMain.get(row.id);
        if (children == null) {
            return;
        }
        // Children follow the same name order as the full list.
        List<Integer> childPositions = new List<Integer>();
        for (Id childId : children) {
            if (positionById.containsKey(childId)) {
                childPositions.add(positionById.get(childId));
            }
        }
        childPositions.sort();
        for (Integer pos : childPositions) {
            for (Id childId : children) {
                if (positionById.get(childId) == pos) {
                    appendWithChildren(rowById.get(childId), rowById, positionById, childIdsByMain, ordered, placed, depth + 1);
                }
            }
        }
    }
```

## Apex: PST helpers used by every write
```apex
    private static RevSalesTrxn.RecordWithReferenceRequest quotePatch(Id quoteId) {
        RevSalesTrxn.RecordResource quoteRecord = new RevSalesTrxn.RecordResource(
            Quote.SObjectType,
            'PATCH',
            quoteId
        );
        quoteRecord.fieldValues = new Map<String, Object>();
        return new RevSalesTrxn.RecordWithReferenceRequest('refQuote', quoteRecord);
    }

    private static void placeWithPricing(String graphName, List<RevSalesTrxn.RecordWithReferenceRequest> records) {
        RevSalesTrxn.PlaceSalesTransactionResponse response = RevSalesTrxn.PlaceSalesTransactionExecutor.execute(
            new RevSalesTrxn.GraphRequest(graphName, records),
            RevSalesTrxn.PricingPreferenceEnum.Force,
            RevSalesTrxn.ConfigurationExecutionEnum.Skip,
            new RevSalesTrxn.ConfigurationOptionsInput(),
            null
        );
        if (response == null || !response.isSuccess) {
            String detail = response != null && response.errorResponse != null
                ? String.valueOf(response.errorResponse)
                : 'Pricing failed';
            throw handled(detail);
        }
```

## LWC JS: imports
```js
import getReconfigureLaunch from '@salesforce/apex/<<HOST_CONTROLLER>>.getReconfigureLaunch';
import commitReconfigured from '@salesforce/apex/<<HOST_CONTROLLER>>.commitReconfigured';
import RlmConfiguratorModal from 'c/rlmConfiguratorModal';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { RefreshEvent } from 'lightning/refresh';
```

## LWC JS: open configurator for an existing line and commit
```js
    async configureLine(lineId) {
        this.isSaving = true;
        this.error = undefined;
        try {
            const launch = JSON.parse(await getReconfigureLaunch({ quoteId: this.recordId, lineId }));
            const result = await RlmConfiguratorModal.open({
                size: 'full',
                label: 'Product configurator',
                description: 'Product configurator',
                flowApiName: launch.flowApiName,
                configuratorContext: launch.configuratorContext
            });
            if (result && result.status === 'finished' && result.transactionContext) {
                const workspace = await commitReconfigured({
                    quoteId: this.recordId,
                    lineId,
                    transactionContextJson: JSON.stringify(result.transactionContext)
                });
                this.applyWorkspace(workspace, true);
            }
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }
```

## LWC JS: apply refreshed payload + refresh record header (Grand Total)
```js

```
