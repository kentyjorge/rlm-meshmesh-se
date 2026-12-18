/**
 * Server side of the Custom PLP (product list page) for a Quote or an Order.
 *
 * Every method takes one JSON string and returns JSON.serialize(Map) with { isSuccess, errorMessage, ... }
 * so failures render in the component instead of surfacing as Aura errors. Client-supplied record ids are
 * revalidated once here (header, group, PBE) and everything is read WITH USER_MODE; writes happen only
 * through Place Sales Transaction (RLM_PlaceSalesTransaction).
 *
 * Methods: getContext, getCategories, listProducts, getConfiguratorLaunch, addItems, commitConfigured.
 */
public with sharing class RLM_CustomPlpController {
    public class PlpException extends Exception {
    }

    private static final Integer DEFAULT_PAGE_SIZE = 12;

    /** Discovery service; tests swap in a stub subclass. */
    @TestVisible
    private static RLM_ProductDiscoveryService service = new RLM_ProductDiscoveryService();

    /** PST commit seam (PST cannot run in an Apex test); tests swap in a stub subclass. */
    @TestVisible
    private static Committer committer = new Committer();

    public virtual class Committer {
        public virtual RLM_PlaceSalesTransaction.Result place(
            RLM_SalesTransactionGraphBuilder.Built built,
            Boolean configured
        ) {
            if (built.isRamp) {
                return RLM_PlaceSalesTransaction.commitRampAdd(built.graphName, built.records);
            }
            return configured
                ? RLM_PlaceSalesTransaction.commitConfigured(built.graphName, built.records)
                : RLM_PlaceSalesTransaction.commitWithExpansion(built.graphName, built.records);
        }
    }

    // ---------- getContext ----------

    /** In: {recordId, objectApiName?, catalogId?, groupId?}. Out: {header, group?, catalogs?}. */
    @AuraEnabled(cacheable=false)
    public static String getContext(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            RLM_SalesTransactionHeader h = loadHeader(in0);
            Map<String, Object> out = new Map<String, Object>{
                'isSuccess' => true,
                'header' => new Map<String, Object>{
                    'objectApiName' => h.objectApiName,
                    'name' => h.name,
                    'pricebook2Id' => h.pricebook2Id,
                    'currencyCode' => h.currencyCode,
                    'accountId' => h.accountId,
                    'isEditable' => h.isEditable,
                    'notEditableReason' => h.notEditableReason
                }
            };
            Id groupId = optionalId(in0.get('groupId'));
            if (groupId != null) {
                out.put('group', loadGroup(h, groupId));
            }
            if (optionalId(in0.get('catalogId')) == null) {
                List<Map<String, Object>> catalogs = new List<Map<String, Object>>();
                for (ProductCatalog c : [SELECT Id, Name FROM ProductCatalog WITH USER_MODE ORDER BY Name LIMIT 50]) {
                    catalogs.add(new Map<String, Object>{ 'id' => c.Id, 'name' => c.Name });
                }
                out.put('catalogs', catalogs);
            }
            return JSON.serialize(out);
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- getCategories ----------

    /** In: {catalogId, parentCategoryId?, enableQualification?}. Out: {categories:[{id,name,parentId,isQualified,hasSubCategories}]}. */
    @AuraEnabled(cacheable=false)
    public static String getCategories(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            Id catalogId = parseId(asString(in0.get('catalogId')), 'catalogId');
            Boolean qualify = asBoolean(in0.get('enableQualification')) == true;
            RLM_ProductDiscoveryRequest req = new RLM_ProductDiscoveryRequest()
                .withCatalog(catalogId)
                .withParentCategory(optionalId(in0.get('parentCategoryId')))
                .withQualification(qualify);
            List<Map<String, Object>> rows = new List<Map<String, Object>>();
            for (RLM_ProductDiscoveryService.DiscoveredCategory c : service.getCategories(req)) {
                if (qualify && c.isQualified == false) {
                    continue;
                }
                rows.add(
                    new Map<String, Object>{
                        'id' => c.id,
                        'name' => c.name,
                        'parentId' => c.parentId,
                        'isQualified' => c.isQualified,
                        'hasSubCategories' => c.hasSubCategories
                    }
                );
            }
            return JSON.serialize(new Map<String, Object>{ 'isSuccess' => true, 'categories' => rows });
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- listProducts ----------

    /**
     * In: {recordId, catalogId, categoryId?, searchTerm?, facetFilters?, cursor?, pageSize, enablePricing, rollUpBundlePrices?,
     * enableQualification, additionalFields?, additionalContextData?, orderBy?, maxFacets, maxValuesPerFacet}.
     * Out: {products:[Row], cursor, hasMore, facets, fields}. A blank term browses (getProducts), otherwise findProducts.
     */
    @AuraEnabled(cacheable=false)
    public static String listProducts(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            RLM_SalesTransactionHeader h = loadHeader(in0);
            Boolean qualify = asBoolean(in0.get('enableQualification')) == true;
            List<String> fieldNames = additionalFieldNames(in0.get('additionalFields'));
            Integer pageSize = clampPageSize(asInteger(in0.get('pageSize')));
            RLM_ProductDiscoveryRequest req = new RLM_ProductDiscoveryRequest()
                .forTransaction(h.recordId)
                .withPricebook(h.pricebook2Id)
                .withCurrency(h.currencyCode)
                .withAccount(h.accountId)
                .withCatalog(optionalId(in0.get('catalogId')))
                .withCategory(optionalId(in0.get('categoryId')))
                .withPaging(pageSize, asString(in0.get('cursor')))
                .withPricing(asBoolean(in0.get('enablePricing')) == true)
                .withQualification(qualify)
                .withOrderBy(orderByFromInput(in0.get('orderBy')))
                .withAdditionalContextData(contextNodesFromInput(in0.get('additionalContextData')))
                .withDisplayFields(
                    fieldNames.isEmpty()
                        ? new Map<String, List<String>>()
                        : new Map<String, List<String>>{ 'Product2' => fieldNames }
                );
            if (qualify) {
                req.withFilter(null, 'isQualified', 'eq', 'true');
            }
            applyFacetFilters(req, in0.get('facetFilters'));

            String term = asString(in0.get('searchTerm'));
            RLM_ProductDiscoveryService.DiscoveryResult result = String.isBlank(term)
                ? service.browseProducts(req)
                : service.findProducts(req.withSearchTerm(term.trim()));

            List<RLM_ProductDiscoveryService.DiscoveredProduct> kept = new List<RLM_ProductDiscoveryService.DiscoveredProduct>();
            for (RLM_ProductDiscoveryService.DiscoveredProduct p : result.products) {
                if (qualify && p.isQualified == false) {
                    continue;
                }
                kept.add(p);
            }
            List<Map<String, Object>> rows = shapeRows(
                kept,
                sellingModelLabels(kept),
                listPrices(kept, h.pricebook2Id)
            );
            applyStoredConfigurability(rows);
            if (asBoolean(in0.get('rollUpBundlePrices')) == true) {
                applyBundlePrices(rows, h.pricebook2Id);
            }
            return JSON.serialize(
                new Map<String, Object>{
                    'isSuccess' => true,
                    'products' => rows,
                    'cursor' => result.cursor,
                    // The API hands back a cursor even on a short last page; a page smaller than the
                    // requested size (before qualification filtering) is the end of the category.
                    'hasMore' => String.isNotBlank(result.cursor) && result.products.size() >= pageSize,
                    'facets' => shapeFacets(
                        result.facets,
                        asInteger(in0.get('maxFacets')),
                        asInteger(in0.get('maxValuesPerFacet'))
                    ),
                    'fields' => fieldNames
                }
            );
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- getConfiguratorLaunch ----------

    /** In: {recordId, pbeId, productId?, productSellingModelId?}. Out: {flowApiName, configuratorContext}. */
    @AuraEnabled(cacheable=false)
    public static String getConfiguratorLaunch(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            RLM_SalesTransactionHeader h = loadHeader(in0);
            RLM_ConfiguratorLaunchService.Launch launch = RLM_ConfiguratorLaunchService.buildLaunch(
                h,
                parseId(asString(in0.get('pbeId')), 'pbeId'),
                optionalId(in0.get('productId')),
                optionalId(in0.get('productSellingModelId'))
            );
            return JSON.serialize(
                new Map<String, Object>{
                    'isSuccess' => true,
                    'flowApiName' => launch.flowApiName,
                    'configuratorContext' => launch.configuratorContext
                }
            );
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- addItems ----------

    /**
     * In: {recordId, groupId?, rampAddScopeToAll?, lines:[{pbeId,productId,productSellingModelId,quantity}]}.
     * Out: {addedCount, addedLineIds} (line ids present after the commit and not before).
     */
    @AuraEnabled(cacheable=false)
    public static String addItems(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            RLM_SalesTransactionHeader h = loadHeader(in0);
            requireEditable(h);
            List<RLM_SalesTransactionGraphBuilder.LineRequest> lines = new List<RLM_SalesTransactionGraphBuilder.LineRequest>();
            if (in0.get('lines') instanceof List<Object>) {
                for (Object o : (List<Object>) in0.get('lines')) {
                    Map<String, Object> m = (Map<String, Object>) o;
                    RLM_SalesTransactionGraphBuilder.LineRequest l = new RLM_SalesTransactionGraphBuilder.LineRequest();
                    l.pbeId = optionalId(m.get('pbeId'));
                    l.productId = optionalId(m.get('productId'));
                    l.productSellingModelId = optionalId(m.get('productSellingModelId'));
                    l.quantity = asDecimal(m.get('quantity'));
                    lines.add(l);
                }
            }
            RLM_SalesTransactionGraphBuilder.Built built = RLM_SalesTransactionGraphBuilder.forAddLines(
                h,
                lines,
                groupTarget(in0)
            );
            Set<Id> before = lineIds(h);
            RLM_PlaceSalesTransaction.Result res = committer.place(built, false);
            if (!res.isSuccess) {
                return errorResult(res.errorMessage);
            }
            return JSON.serialize(
                new Map<String, Object>{
                    'isSuccess' => true,
                    'addedCount' => built.lineCount,
                    'addedLineIds' => newLineIds(h, before)
                }
            );
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- commitConfigured ----------

    /** In: {recordId, groupId?, transactionContext}. Out: {addedCount}. Pricing FORCE + configuration SKIP. */
    @AuraEnabled(cacheable=false)
    public static String commitConfigured(String inputJson) {
        try {
            Map<String, Object> in0 = parseInput(inputJson);
            RLM_SalesTransactionHeader h = loadHeader(in0);
            requireEditable(h);
            Object ctx = in0.get('transactionContext');
            if (!(ctx instanceof Map<String, Object>)) {
                return errorResult('transactionContext is required.');
            }
            System.debug(
                LoggingLevel.INFO,
                'RLM_CustomPlpController.commitConfigured inbound context = ' + JSON.serialize(ctx)
            );
            RLM_SalesTransactionGraphBuilder.Built built = RLM_SalesTransactionGraphBuilder.forConfiguredTree(
                h,
                (Map<String, Object>) ctx,
                groupTarget(in0)
            );
            RLM_PlaceSalesTransaction.Result res = committer.place(built, true);
            if (!res.isSuccess) {
                return errorResult(res.errorMessage);
            }
            return JSON.serialize(new Map<String, Object>{ 'isSuccess' => true, 'addedCount' => built.lineCount });
        } catch (Exception e) {
            return errorResult(e.getMessage());
        }
    }

    // ---------- shaping (test-visible) ----------

    /**
     * One row per product. Top-level pbeId/productSellingModelId/sellingModelType/price mirror the default
     * selling model (the price flagged isDefault, else the first); `sellingModels` lists every addable PBE.
     * Products without an addable PBE are skipped.
     */
    @TestVisible
    private static List<Map<String, Object>> shapeRows(
        List<RLM_ProductDiscoveryService.DiscoveredProduct> products,
        Map<Id, String> modelLabelById,
        Map<Id, Decimal> listPriceByPbeId
    ) {
        List<Map<String, Object>> rows = new List<Map<String, Object>>();
        if (products == null) {
            return rows;
        }
        Map<Id, String> labels = (modelLabelById != null) ? modelLabelById : new Map<Id, String>();
        Map<Id, Decimal> lists = (listPriceByPbeId != null) ? listPriceByPbeId : new Map<Id, Decimal>();
        for (RLM_ProductDiscoveryService.DiscoveredProduct p : products) {
            if (p.prices == null || p.prices.isEmpty()) {
                continue;
            }
            List<Map<String, Object>> sellingModels = new List<Map<String, Object>>();
            RLM_ProductDiscoveryService.DiscoveredPrice defaultPrice = null;
            for (RLM_ProductDiscoveryService.DiscoveredPrice price : p.prices) {
                sellingModels.add(
                    new Map<String, Object>{
                        'pbeId' => price.pbeId,
                        'productSellingModelId' => price.productSellingModelId,
                        'sellingModelType' => price.sellingModelType,
                        'label' => labels.containsKey(price.productSellingModelId)
                            ? labels.get(price.productSellingModelId)
                            : price.sellingModelType,
                        'price' => price.price
                    }
                );
                if (defaultPrice == null || price.isDefault == true) {
                    defaultPrice = price;
                }
            }
            rows.add(
                new Map<String, Object>{
                    'productId' => p.productId,
                    'name' => p.name,
                    'code' => p.code,
                    'family' => p.family,
                    'description' => p.description,
                    'imageUrl' => p.imageUrl,
                    'isBundle' => p.isBundle,
                    'isConfigurable' => p.isConfigurable,
                    'isQualified' => p.isQualified,
                    'pbeId' => defaultPrice.pbeId,
                    'productSellingModelId' => defaultPrice.productSellingModelId,
                    'sellingModelType' => defaultPrice.sellingModelType,
                    'price' => defaultPrice.price,
                    'listPrice' => lists.get(defaultPrice.pbeId),
                    'sellingModels' => sellingModels,
                    'fields' => (p.fields == null) ? new Map<String, Object>() : p.fields
                }
            );
        }
        return rows;
    }

    /**
     * Configure shows only for bundles: Product2.Type = 'Bundle' AND ConfigureDuringSale = 'Allowed'.
     * The search payload can mark simple products configurable, so the stored product fields win.
     */
    private static void applyStoredConfigurability(List<Map<String, Object>> rows) {
        Set<Id> productIds = new Set<Id>();
        for (Map<String, Object> row : rows) {
            Id productId = optionalId(row.get('productId'));
            if (productId != null) {
                productIds.add(productId);
            }
        }
        Set<Id> configurableIds = new Set<Id>();
        if (!productIds.isEmpty()) {
            for (Product2 product : [
                SELECT Id
                FROM Product2
                WHERE Id IN :productIds AND Type = 'Bundle' AND ConfigureDuringSale = 'Allowed'
                WITH USER_MODE
            ]) {
                configurableIds.add(product.Id);
            }
        }
        for (Map<String, Object> row : rows) {
            Id productId = optionalId(row.get('productId'));
            row.put('isConfigurable', productId != null && configurableIds.contains(productId));
        }
    }

    private static final Integer MAX_BUNDLE_DEPTH = 3;

    /**
     * A bundle's own price entry is usually 0 because its price comes from its components. For bundle rows
     * priced 0 (or null), add `bundlePrice`: the estimated price of the default configuration, i.e. the sum
     * of each default component's price (preferred selling model) times its quantity, nested bundles
     * included. Rows with no default components get no `bundlePrice`. Estimate only: pricing-procedure
     * adjustments, tiers and discounts are not applied.
     */
    @TestVisible
    private static void applyBundlePrices(List<Map<String, Object>> rows, Id pricebook2Id) {
        Set<Id> bundleIds = new Set<Id>();
        for (Map<String, Object> r : rows) {
            Decimal own = (Decimal) r.get('price');
            if (r.get('isBundle') == true && (own == null || own == 0)) {
                bundleIds.add((Id) r.get('productId'));
            }
        }
        if (bundleIds.isEmpty() || pricebook2Id == null) {
            return;
        }
        Map<Id, List<ProductRelatedComponent>> componentsByParent = new Map<Id, List<ProductRelatedComponent>>();
        Set<Id> frontier = bundleIds;
        Set<Id> priceIds = new Set<Id>();
        for (Integer depth = 0; depth < MAX_BUNDLE_DEPTH && !frontier.isEmpty(); depth++) {
            Set<Id> next = new Set<Id>();
            for (ProductRelatedComponent c : [
                SELECT ParentProductId, ChildProductId, Quantity
                FROM ProductRelatedComponent
                WHERE ParentProductId IN :frontier AND IsDefaultComponent = TRUE
                WITH USER_MODE
            ]) {
                if (!componentsByParent.containsKey(c.ParentProductId)) {
                    componentsByParent.put(c.ParentProductId, new List<ProductRelatedComponent>());
                }
                componentsByParent.get(c.ParentProductId).add(c);
                priceIds.add(c.ChildProductId);
                if (!componentsByParent.containsKey(c.ChildProductId)) {
                    next.add(c.ChildProductId);
                }
            }
            frontier = next;
        }
        Map<Id, Decimal> unit = new Map<Id, Decimal>();
        for (PricebookEntry pe : RLM_DiscoveryPbeService.preferredPbeByProduct(priceIds, pricebook2Id).values()) {
            unit.put(pe.Product2Id, pe.UnitPrice);
        }
        for (Map<String, Object> r : rows) {
            Id productId = (Id) r.get('productId');
            if (bundleIds.contains(productId) && componentsByParent.containsKey(productId)) {
                Decimal total = rollUp(productId, componentsByParent, unit, 0);
                if (total > 0) {
                    r.put('bundlePrice', total);
                }
            }
        }
    }

    private static Decimal rollUp(
        Id productId,
        Map<Id, List<ProductRelatedComponent>> componentsByParent,
        Map<Id, Decimal> unit,
        Integer depth
    ) {
        Decimal total = 0;
        for (ProductRelatedComponent c : componentsByParent.get(productId)) {
            Decimal qty = (c.Quantity == null) ? 1 : c.Quantity;
            Decimal own = unit.get(c.ChildProductId);
            if (
                (own == null ||
                own == 0) &&
                depth < MAX_BUNDLE_DEPTH &&
                componentsByParent.containsKey(c.ChildProductId)
            ) {
                own = rollUp(c.ChildProductId, componentsByParent, unit, depth + 1);
            }
            total += qty * (own == null ? 0 : own);
        }
        return total;
    }

    /** Facets trimmed to maxFacets (by displayRank, already ordered) and maxValuesPerFacet values each. */
    @TestVisible
    private static List<Map<String, Object>> shapeFacets(
        List<RLM_ProductDiscoveryService.DiscoveredFacet> facets,
        Integer maxFacets,
        Integer maxValues
    ) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (facets == null) {
            return out;
        }
        Integer facetCap = (maxFacets == null || maxFacets < 1) ? facets.size() : maxFacets;
        for (RLM_ProductDiscoveryService.DiscoveredFacet f : facets) {
            if (out.size() >= facetCap) {
                break;
            }
            List<Map<String, Object>> values = new List<Map<String, Object>>();
            Integer valueCap = (maxValues == null || maxValues < 1) ? f.values.size() : maxValues;
            for (RLM_ProductDiscoveryService.FacetValue v : f.values) {
                if (values.size() >= valueCap) {
                    break;
                }
                values.add(new Map<String, Object>{ 'displayName' => v.displayName, 'nameOrId' => v.nameOrId });
            }
            out.add(
                new Map<String, Object>{
                    'attributeType' => f.attributeType,
                    'displayName' => f.displayName,
                    'nameOrId' => f.nameOrId,
                    'displayRank' => f.displayRank,
                    'values' => values
                }
            );
        }
        return out;
    }

    private static Map<Id, String> sellingModelLabels(List<RLM_ProductDiscoveryService.DiscoveredProduct> products) {
        Set<Id> psmIds = new Set<Id>();
        for (RLM_ProductDiscoveryService.DiscoveredProduct p : products) {
            for (RLM_ProductDiscoveryService.DiscoveredPrice price : p.prices) {
                if (price.productSellingModelId != null) {
                    psmIds.add(price.productSellingModelId);
                }
            }
        }
        return RLM_DiscoveryPbeService.sellingModelLabels(psmIds);
    }

    /** List price (PBE UnitPrice) per surfaced PBE, one query. */
    private static Map<Id, Decimal> listPrices(
        List<RLM_ProductDiscoveryService.DiscoveredProduct> products,
        Id pricebook2Id
    ) {
        Set<Id> pbeIds = new Set<Id>();
        for (RLM_ProductDiscoveryService.DiscoveredProduct p : products) {
            for (RLM_ProductDiscoveryService.DiscoveredPrice price : p.prices) {
                if (price.pbeId != null) {
                    pbeIds.add(price.pbeId);
                }
            }
        }
        Map<Id, Decimal> out = new Map<Id, Decimal>();
        for (PricebookEntry pe : RLM_DiscoveryPbeService.queryValidPbes(pbeIds, pricebook2Id).values()) {
            out.put(pe.Id, pe.UnitPrice);
        }
        return out;
    }

    // ---------- input helpers ----------

    private static RLM_SalesTransactionHeader loadHeader(Map<String, Object> in0) {
        return RLM_SalesTransactionHeader.load(parseId(asString(in0.get('recordId')), 'recordId'));
    }

    private static void requireEditable(RLM_SalesTransactionHeader h) {
        if (!h.isEditable) {
            throw new PlpException(
                String.isNotBlank(h.notEditableReason) ? h.notEditableReason : 'This transaction cannot be changed.'
            );
        }
    }

    private static RLM_SalesTransactionGraphBuilder.GroupTarget groupTarget(Map<String, Object> in0) {
        RLM_SalesTransactionGraphBuilder.GroupTarget t = new RLM_SalesTransactionGraphBuilder.GroupTarget();
        t.groupId = optionalId(in0.get('groupId'));
        t.rampAddScopeToAll = asBoolean(in0.get('rampAddScopeToAll')) == true;
        return t;
    }

    /** {id,name,isRamped,startDate,endDate} for a group that belongs to the header; throws otherwise. */
    private static Map<String, Object> loadGroup(RLM_SalesTransactionHeader h, Id groupId) {
        Id hid = h.recordId;
        String soql =
            'SELECT Id, Name, IsRamped, StartDate, EndDate FROM ' +
            h.schema.groupObject +
            ' WHERE Id = :groupId AND ' +
            h.schema.lineHeaderField +
            ' = :hid WITH USER_MODE LIMIT 1';
        List<SObject> rows = Database.query(soql);
        if (rows.isEmpty()) {
            throw new PlpException('Group not found on this ' + h.objectApiName.toLowerCase() + '.');
        }
        SObject g = rows[0];
        return new Map<String, Object>{
            'id' => g.Id,
            'name' => g.get('Name'),
            'isRamped' => g.get('IsRamped') == true,
            'startDate' => g.get('StartDate'),
            'endDate' => g.get('EndDate')
        };
    }

    private static Set<Id> lineIds(RLM_SalesTransactionHeader h) {
        Id hid = h.recordId;
        Set<Id> ids = new Set<Id>();
        for (
            SObject r : Database.query(
                'SELECT Id FROM ' +
                    h.schema.lineObject +
                    ' WHERE ' +
                    h.schema.lineHeaderField +
                    ' = :hid WITH USER_MODE'
            )
        ) {
            ids.add(r.Id);
        }
        return ids;
    }

    private static List<Id> newLineIds(RLM_SalesTransactionHeader h, Set<Id> before) {
        Id hid = h.recordId;
        List<Id> out = new List<Id>();
        for (
            SObject r : Database.query(
                'SELECT Id FROM ' +
                    h.schema.lineObject +
                    ' WHERE ' +
                    h.schema.lineHeaderField +
                    ' = :hid AND Id NOT IN :before WITH USER_MODE ORDER BY CreatedDate, Id'
            )
        ) {
            out.add(r.Id);
        }
        return out;
    }

    /** Each facet filter becomes one criterion; multiple values are comma-joined into the single String value. */
    private static void applyFacetFilters(RLM_ProductDiscoveryRequest req, Object raw) {
        if (!(raw instanceof List<Object>)) {
            return;
        }
        for (Object o : (List<Object>) raw) {
            if (!(o instanceof Map<String, Object>)) {
                continue;
            }
            Map<String, Object> f = (Map<String, Object>) o;
            List<String> values = toStringList(f.get('values'));
            if (values.isEmpty()) {
                continue;
            }
            String op = String.isBlank(asString(f.get('operator')))
                ? (values.size() > 1 ? 'in' : 'eq')
                : asString(f.get('operator'));
            req.withFilter(asString(f.get('attributeType')), asString(f.get('property')), op, String.join(values, ','));
        }
    }

    /** Product2 field names from a list of 'Product2.Family' / 'Family' entries (max 10, de-duplicated). */
    @TestVisible
    private static List<String> additionalFieldNames(Object raw) {
        List<String> out = new List<String>();
        Set<String> seen = new Set<String>();
        for (String s : toStringList(raw)) {
            String name = s.startsWithIgnoreCase('Product2.') ? s.substring(9) : s;
            if (String.isNotBlank(name) && seen.add(name.toLowerCase()) && out.size() < 10) {
                out.add(name);
            }
        }
        return out;
    }

    @TestVisible
    private static List<String> orderByFromInput(Object raw) {
        List<String> v = toStringList(raw);
        return v.isEmpty() ? new List<String>{ 'name:asc' } : v;
    }

    private static List<Map<String, Object>> contextNodesFromInput(Object raw) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (raw instanceof List<Object>) {
            for (Object o : (List<Object>) raw) {
                if (o instanceof Map<String, Object>) {
                    out.add((Map<String, Object>) o);
                }
            }
        }
        return out;
    }

    private static Integer clampPageSize(Integer requested) {
        if (requested == null || requested <= 0) {
            return DEFAULT_PAGE_SIZE;
        }
        return Math.min(requested, RLM_ProductDiscoveryRequest.PD_MAX_LIMIT);
    }

    private static Map<String, Object> parseInput(String inputJson) {
        if (String.isBlank(inputJson)) {
            throw new PlpException('Request body is required.');
        }
        try {
            return (Map<String, Object>) JSON.deserializeUntyped(inputJson);
        } catch (Exception e) {
            throw new PlpException('Invalid request: malformed JSON.');
        }
    }

    private static Id parseId(String raw, String label) {
        if (String.isBlank(raw)) {
            throw new PlpException(label + ' is required.');
        }
        try {
            return Id.valueOf(raw.trim());
        } catch (Exception e) {
            throw new PlpException('Invalid ' + label + '.');
        }
    }

    private static Id optionalId(Object raw) {
        if (raw == null || String.isBlank(String.valueOf(raw))) {
            return null;
        }
        try {
            return Id.valueOf(String.valueOf(raw).trim());
        } catch (Exception e) {
            throw new PlpException('Invalid id: ' + raw);
        }
    }

    private static List<String> toStringList(Object raw) {
        List<String> out = new List<String>();
        if (raw instanceof List<Object>) {
            for (Object o : (List<Object>) raw) {
                if (o != null && String.isNotBlank(String.valueOf(o))) {
                    out.add(String.valueOf(o).trim());
                }
            }
        } else if (raw != null && String.isNotBlank(String.valueOf(raw))) {
            for (String s : String.valueOf(raw).split(',')) {
                if (String.isNotBlank(s)) {
                    out.add(s.trim());
                }
            }
        }
        return out;
    }

    private static String asString(Object o) {
        return (o == null) ? null : String.valueOf(o);
    }

    private static Integer asInteger(Object o) {
        if (o == null) {
            return null;
        }
        try {
            if (o instanceof Integer) {
                return (Integer) o;
            }
            if (o instanceof Decimal) {
                return ((Decimal) o).intValue();
            }
            if (o instanceof Long) {
                return ((Long) o).intValue();
            }
            if (o instanceof Double) {
                return ((Double) o).intValue();
            }
            return Integer.valueOf(String.valueOf(o));
        } catch (Exception e) {
            return null;
        }
    }

    private static Boolean asBoolean(Object o) {
        if (o instanceof Boolean) {
            return (Boolean) o;
        }
        if (o == null) {
            return null;
        }
        return Boolean.valueOf(String.valueOf(o));
    }

    private static Decimal asDecimal(Object o) {
        if (o == null) {
            return null;
        }
        try {
            if (o instanceof Decimal) {
                return (Decimal) o;
            }
            if (o instanceof Integer) {
                return (Decimal) ((Integer) o);
            }
            if (o instanceof Long) {
                return (Decimal) ((Long) o);
            }
            if (o instanceof Double) {
                return Decimal.valueOf((Double) o);
            }
            return Decimal.valueOf(String.valueOf(o));
        } catch (Exception e) {
            return null;
        }
    }

    private static String errorResult(String message) {
        return JSON.serialize(new Map<String, Object>{ 'isSuccess' => false, 'errorMessage' => message });
    }
}