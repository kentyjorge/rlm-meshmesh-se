/**
 * Shared helper for adding a product to a quote as a bundle COMPONENT (not a standalone line).
 *
 * A component line is only linked to its bundle when a QuoteLineRelationship is created in the
 * same Place Sales Transaction graph as the new QuoteLineItem. This class finds the bundle line
 * that allows the product (via ProductRelatedComponent) and builds that relationship record.
 *
 * Used by AddProductToBundleAction (non-ramped quotes) and QuoteRampController.addProductToRampSegments
 * (ramped quotes, one bundle line per segment).
 */
public with sharing class BundleComponentService {

    public class BundleException extends Exception {}

    /** A bundle line on the quote that accepts the product as a component. */
    public class BundleMatch {
        public QuoteLineItem bundleLine;
        public ProductRelatedComponent component;
        public Boolean alreadyHasComponent = false;
    }

    /**
     * All lines on the quote whose product is a parent of product2Id in ProductRelatedComponent.
     * When groupIds is not null, only lines in those groups are returned.
     */
    public static List<BundleMatch> findBundleLines(Id quoteId, Id product2Id, Set<Id> groupIds) {
        Map<Id, ProductRelatedComponent> componentByParent = new Map<Id, ProductRelatedComponent>();
        for (ProductRelatedComponent prc : [
            SELECT Id, ParentProductId, ChildProductId, ProductRelationshipTypeId, Quantity, QuantityScaleMethod, DoesBundlePriceIncludeChild
            FROM ProductRelatedComponent
            WHERE ChildProductId = :product2Id AND ParentProductId != null
        ]) {
            if (!componentByParent.containsKey(prc.ParentProductId)) {
                componentByParent.put(prc.ParentProductId, prc);
            }
        }
        List<BundleMatch> matches = new List<BundleMatch>();
        if (componentByParent.isEmpty()) {
            return matches;
        }

        Set<Id> parentProducts = componentByParent.keySet();
        String soql =
            'SELECT Id, Product2Id, Product2.Name, Product2.ProductCode, QuoteLineGroupId, QuoteLineGroup.Name, ' +
            'StartDate, EndDate, PeriodBoundary, BillingFrequency, Quantity ' +
            'FROM QuoteLineItem WHERE QuoteId = :quoteId AND Product2Id IN :parentProducts';
        if (groupIds != null) {
            soql += ' AND QuoteLineGroupId IN :groupIds';
        }
        soql += ' ORDER BY QuoteLineGroup.SortOrder NULLS FIRST, CreatedDate';
        List<QuoteLineItem> bundleLines = Database.query(soql);
        if (bundleLines.isEmpty()) {
            return matches;
        }

        Set<Id> bundleLineIds = new Map<Id, QuoteLineItem>(bundleLines).keySet();
        Set<Id> bundlesWithComponent = new Set<Id>();
        for (QuoteLineItem child : [
            SELECT ParentQuoteLineItemId
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND ParentQuoteLineItemId IN :bundleLineIds AND Product2Id = :product2Id
        ]) {
            bundlesWithComponent.add(child.ParentQuoteLineItemId);
        }

        for (QuoteLineItem line : bundleLines) {
            BundleMatch m = new BundleMatch();
            m.bundleLine = line;
            m.component = componentByParent.get(line.Product2Id);
            m.alreadyHasComponent = bundlesWithComponent.contains(line.Id);
            matches.add(m);
        }
        return matches;
    }

    /** First match per QuoteLineGroupId (null key = ungrouped). */
    public static Map<Id, BundleMatch> firstMatchByGroup(List<BundleMatch> matches) {
        Map<Id, BundleMatch> byGroup = new Map<Id, BundleMatch>();
        for (BundleMatch m : matches) {
            if (!byGroup.containsKey(m.bundleLine.QuoteLineGroupId)) {
                byGroup.put(m.bundleLine.QuoteLineGroupId, m);
            }
        }
        return byGroup;
    }

    /**
     * Graph record that links a new line (referenced by newLineRefId in the same graph) to an
     * existing bundle line. Copies the component's catalog scaling and bundle-price setting, as the native UI does.
     */
    public static String relationshipRecordJson(String refId, Id bundleLineId, String newLineRefId, ProductRelatedComponent prc) {
        return relationshipRecordJson(refId, bundleLineId, newLineRefId, prc, false);
    }

    /**
     * skipScaling: Revenue Cloud rejects every later group-ramp action on a quote that has a One-Time or
     * Evergreen child with Proportional quantity scaling ("Group ramping is not allowed for One-Time/Evergreen
     * child with Proportional QSM"), so ramped-quote adds of those children omit the catalog scaling.
     */
    public static String relationshipRecordJson(String refId, Id bundleLineId, String newLineRefId, ProductRelatedComponent prc, Boolean skipScaling) {
        Map<String, Object> rec = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineRelationship', 'method' => 'POST' },
            'MainQuoteLineId' => String.valueOf(bundleLineId),
            'AssociatedQuoteLineId' => '@{' + newLineRefId + '.id}',
            'ProductRelatedComponentId' => String.valueOf(prc.Id),
            'ProductRelationshipTypeId' => String.valueOf(prc.ProductRelationshipTypeId),
            'AssociatedQuoteLinePricing' => prc.DoesBundlePriceIncludeChild == true ? 'IncludedInBundlePrice' : 'NotIncludedInBundlePrice'
        };
        // Copy the catalog's scaling, like the native UI. Blank scaling keeps the child quantity editable.
        if (String.isNotBlank(prc.QuantityScaleMethod) && skipScaling != true) rec.put('AssociatedQuantScaleMethod', prc.QuantityScaleMethod);
        return JSON.serialize(new Map<String, Object>{ 'referenceId' => refId, 'record' => rec });
    }

    /** Short description of candidate bundle lines, for "which bundle?" questions. */
    public static String describe(List<BundleMatch> matches) {
        List<String> parts = new List<String>();
        for (BundleMatch m : matches) {
            parts.add(m.bundleLine.Product2.Name + ' (line ' + m.bundleLine.Id +
                (m.bundleLine.QuoteLineGroupId != null ? ', group ' + m.bundleLine.QuoteLineGroup.Name : '') + ')');
        }
        return String.join(parts, '; ');
    }

    // Product / price lookup

    public static Product2 resolveProduct(String identifier) {
        Id asId;
        try { asId = (Id) identifier; } catch (Exception e) { asId = null; }
        if (asId != null) {
            if (asId.getSobjectType() == PricebookEntry.SObjectType) {
                List<PricebookEntry> e = [SELECT Product2Id FROM PricebookEntry WHERE Id = :asId LIMIT 1];
                if (!e.isEmpty()) asId = e[0].Product2Id;
            }
            List<Product2> byId = [SELECT Id, Name, ProductCode FROM Product2 WHERE Id = :asId AND IsActive = TRUE LIMIT 1];
            if (!byId.isEmpty()) return byId[0];
            throw new BundleException('No active product found for Id "' + identifier + '".');
        }
        List<Product2> byCode = [SELECT Id, Name, ProductCode FROM Product2 WHERE ProductCode = :identifier AND IsActive = TRUE LIMIT 2];
        if (byCode.size() == 1) return byCode[0];
        List<Product2> byName = [SELECT Id, Name, ProductCode FROM Product2 WHERE Name = :identifier AND IsActive = TRUE LIMIT 2];
        if (byName.size() == 1) return byName[0];
        String likeStr = '%' + identifier + '%';
        List<Product2> fuzzy = [SELECT Id, Name, ProductCode FROM Product2 WHERE Name LIKE :likeStr AND IsActive = TRUE ORDER BY Name LIMIT 6];
        if (fuzzy.size() == 1) return fuzzy[0];
        if (fuzzy.isEmpty() && byCode.isEmpty() && byName.isEmpty()) {
            throw new BundleException('No active product matches "' + identifier + '".');
        }
        List<String> names = new List<String>();
        for (Product2 p : (fuzzy.isEmpty() ? (byName.isEmpty() ? byCode : byName) : fuzzy)) names.add(p.Name + ' (' + p.ProductCode + ')');
        throw new BundleException('"' + identifier + '" matches more than one product: ' + String.join(names, ', ') + '. Ask the user which one.');
    }

    /** Price book entry for the product's default selling model on the quote's price book. */
    public static PricebookEntry resolvePbe(Id product2Id, Id pricebookId) {
        Set<Id> defaultModels = new Set<Id>();
        for (ProductSellingModelOption o : [
            SELECT ProductSellingModelId FROM ProductSellingModelOption WHERE Product2Id = :product2Id AND IsDefault = TRUE
        ]) {
            defaultModels.add(o.ProductSellingModelId);
        }
        List<PricebookEntry> entries = [
            SELECT Id, Product2Id, UnitPrice, ProductSellingModelId, ProductSellingModel.SellingModelType
            FROM PricebookEntry
            WHERE Product2Id = :product2Id AND Pricebook2Id = :pricebookId AND IsActive = TRUE
            ORDER BY CreatedDate
        ];
        if (entries.isEmpty()) {
            throw new BundleException('The product has no active price on this quote\'s price book.');
        }
        for (PricebookEntry e : entries) {
            if (defaultModels.contains(e.ProductSellingModelId)) return e;
        }
        return entries[0];
    }


    // ---------------------------------------------------------------------------------------------
    // Ramped quotes: add the product under the bundle in each target segment (year).
    // ---------------------------------------------------------------------------------------------

    public class RampAddResult {
        /** False when no target segment has a bundle that allows the product (caller adds standalone). */
        public Boolean handled = false;
        public Boolean added = false;
        public Integer segmentCount = 0;
        public Integer bundledSegmentCount = 0;
        public String productName;
        public String message;
    }

    /**
     * If at least one target ramp segment contains a bundle line that allows the product, adds the product
     * to every target segment in ONE AddProducts graph, linked to that segment's bundle line where one exists.
     * Returns handled = false (and does nothing) when no target segment has such a bundle.
     */
    public static RampAddResult addToRampSegments(Id quoteId, String productIdentifier, Decimal quantity, String segmentNumbersJson) {
        RampAddResult res = new RampAddResult();
        List<Quote> quotes = [SELECT Id, Pricebook2Id FROM Quote WHERE Id = :quoteId LIMIT 1];
        if (quotes.isEmpty() || quotes[0].Pricebook2Id == null) {
            return res;
        }
        Product2 prod = resolveProduct(productIdentifier.trim());
        res.productName = prod.Name;

        List<QuoteLineGroup> ramped = [
            SELECT Id, Name, SortOrder, StartDate, EndDate
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder ASC NULLS LAST, Name
        ];
        if (ramped.isEmpty()) {
            return res;
        }
        List<QuoteLineGroup> targets = selectSegments(ramped, segmentNumbersJson);
        Set<Id> targetIds = new Set<Id>();
        for (QuoteLineGroup g : targets) targetIds.add(g.Id);

        Map<Id, BundleMatch> bundleByGroup = firstMatchByGroup(findBundleLines(quoteId, prod.Id, targetIds));
        if (bundleByGroup.isEmpty()) {
            return res; // not a bundle component in these segments: let the standard path add it
        }
        res.handled = true;

        Set<Id> groupsHaving = new Set<Id>();
        for (QuoteLineItem qli : [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE QuoteLineGroupId IN :targetIds AND Product2Id = :prod.Id]) {
            groupsHaving.add(qli.QuoteLineGroupId);
        }
        List<QuoteLineGroup> toAdd = new List<QuoteLineGroup>();
        for (QuoteLineGroup g : targets) {
            if (!groupsHaving.contains(g.Id)) toAdd.add(g);
        }
        if (toAdd.isEmpty()) {
            res.message = '"' + prod.Name + '" is already in all of the requested ramp segment(s); nothing to add.';
            return res;
        }

        PricebookEntry pbe = resolvePbe(prod.Id, quotes[0].Pricebook2Id);
        Decimal qty = quantity;
        if (qty == null || qty <= 0) {
            ProductRelatedComponent prc = bundleByGroup.values()[0].component;
            qty = (prc.Quantity != null && prc.Quantity > 0) ? prc.Quantity : 1;
        }
        HttpResponse http = RevConnectCallout.postRev('sales-transaction/actions/place', buildRampPayload(quoteId, pbe, qty, toAdd, bundleByGroup));
        assertOk(http);

        for (QuoteLineGroup g : toAdd) {
            if (bundleByGroup.containsKey(g.Id)) res.bundledSegmentCount++;
        }
        res.added = true;
        res.segmentCount = toAdd.size();
        res.message = 'Added "' + prod.Name + '" to ' + toAdd.size() + ' ramped segment(s)' +
            (res.bundledSegmentCount == toAdd.size() ? ', under the bundle in each segment.'
                : ', under the bundle in ' + res.bundledSegmentCount + ' of them (standalone in the rest).');
        return res;
    }

    @TestVisible
    private static List<QuoteLineGroup> selectSegments(List<QuoteLineGroup> ordered, String segmentNumbersJson) {
        if (String.isBlank(segmentNumbersJson)) return ordered;
        List<Object> raw;
        try {
            raw = (List<Object>) JSON.deserializeUntyped(segmentNumbersJson);
        } catch (Exception e) {
            throw new BundleException('segmentNumbersJson must be a JSON array of segment numbers, e.g. [2,3].');
        }
        List<QuoteLineGroup> out = new List<QuoteLineGroup>();
        Set<Integer> seen = new Set<Integer>();
        for (Object o : raw) {
            if (o == null) continue;
            Integer n;
            try { n = Integer.valueOf(String.valueOf(o)); } catch (Exception e) { continue; }
            if (n < 1 || n > ordered.size() || seen.contains(n)) continue;
            seen.add(n);
            out.add(ordered[n - 1]);
        }
        return out;
    }

    @TestVisible
    private static String buildRampPayload(Id quoteId, PricebookEntry pbe, Decimal qty, List<QuoteLineGroup> groups, Map<Id, BundleMatch> bundleByGroup) {
        List<String> records = new List<String>();
        records.add(anchor(String.valueOf(quoteId), 'Quote'));
        Boolean recurring = pbe.ProductSellingModel == null || pbe.ProductSellingModel.SellingModelType != 'OneTime';
        Integer i = 0;
        for (QuoteLineGroup g : groups) {
            records.add(anchor(String.valueOf(g.Id), 'QuoteLineGroup'));
            String ref = 'addLine_' + i;
            i++;
            Map<String, Object> line = new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem', 'method' => 'POST' },
                'QuoteId' => String.valueOf(quoteId),
                'Product2Id' => String.valueOf(pbe.Product2Id),
                'PricebookEntryId' => String.valueOf(pbe.Id),
                'Quantity' => qty,
                'UnitPrice' => pbe.UnitPrice == null ? 0 : pbe.UnitPrice,
                'QuoteLineGroupId' => String.valueOf(g.Id)
            };
            // One-time lines carry a start date only (like natively configured one-time components);
            // an end date on them breaks later segment clones ("end time after start time").
            if (recurring) {
                line.put('PeriodBoundary', 'Anniversary');
                line.put('BillingFrequency', 'Annual');
            }
            if (g.StartDate != null) line.put('StartDate', String.valueOf(g.StartDate));
            if (recurring && g.EndDate != null) line.put('EndDate', String.valueOf(g.EndDate));
            records.add(JSON.serialize(new Map<String, Object>{ 'referenceId' => ref, 'record' => line }));
            BundleMatch bm = bundleByGroup.get(g.Id);
            if (bm != null) {
                records.add(relationshipRecordJson('rel_' + ref, bm.bundleLine.Id, ref, bm.component, isOneTimeOrEvergreen(pbe)));
            }
        }
        return '{"groupRampAction":"AddProducts","pricingPref":"System","catalogRatesPref":"Skip",' +
            '"configurationPref":{"configurationMethod":"Skip","configurationOptions":{' +
            '"validateProductCatalog":true,"validateAmendRenewCancel":true,' +
            '"executeConfigurationRules":true,"addDefaultConfiguration":false}},' +
            '"graph":{"graphId":"addBundleComponentRamp","records":[' + String.join(records, ',') + ']}}';
    }

    private static String anchor(String id, String type) {
        return JSON.serialize(new Map<String, Object>{
            'referenceId' => 'anchor_' + id,
            'record' => new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => type, 'method' => 'PATCH', 'id' => id }
            }
        });
    }

    public static void assertOk(HttpResponse http) {
        String body = http == null ? '' : http.getBody();
        Boolean ok = http != null && http.getStatusCode() >= 200 && http.getStatusCode() < 300;
        if (ok) {
            try {
                Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(body);
                if (resp.get('isSuccess') == false) ok = false;
            } catch (Exception parseErr) {
                // non-JSON 2xx body: treat as success
            }
        }
        if (!ok) {
            throw new BundleException('Revenue Cloud rejected the add: ' + (String.isBlank(body) ? 'no response' : body.left(1500)));
        }
    }

    @TestVisible
    private static Boolean isOneTimeOrEvergreen(PricebookEntry pbe) {
        String t = (pbe == null || pbe.ProductSellingModel == null) ? null : pbe.ProductSellingModel.SellingModelType;
        return t == 'OneTime' || t == 'Evergreen';
    }
}