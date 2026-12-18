/**
 * Quote-level group ramp: new flow — all lines in segment 1, selected lines duplicated into segment 2…N via AddProducts.
 */
public with sharing class QuoteRampController {
    /**
     * Ramp errors: AuraHandledException only when called from the Ramp Lines screen (Aura/VF).
     * From invocable / MCP / REST callers an AuraHandledException becomes an uncatchable
     * System.LimitException that hides the real message, so a catchable RampException is used there.
     */
    public class RampException extends Exception {}
    @TestVisible
    private static Exception rampError(String msg) {
        Quiddity q = Request.getCurrent().getQuiddity();
        if (q == Quiddity.AURA || q == Quiddity.VF) {
            AuraHandledException e = new AuraHandledException(msg);
            e.setMessage(msg);
            return e;
        }
        return new RampException(msg);
    }
    public class LineRow {
        @AuraEnabled public String id;
        @AuraEnabled public String productName;
        @AuraEnabled public String quoteLineGroupId;
        @AuraEnabled public String parentQuoteLineItemId;
        @AuraEnabled public Integer lineNumber;
        @AuraEnabled public Decimal quantity;
        @AuraEnabled public Decimal pricingTerm;
    }

    public class GroupRow {
        @AuraEnabled public String id;
        @AuraEnabled public String name;
        @AuraEnabled public Integer sortOrder;
        @AuraEnabled public Boolean isRamped;
        @AuraEnabled public String segmentType;
        @AuraEnabled public String parentQuoteLineGroupId;
        @AuraEnabled public String type;
    }

    public class ContextPayload {
        @AuraEnabled public List<LineRow> lines;
        @AuraEnabled public List<GroupRow> groups;
        @AuraEnabled public String quoteStartDate; // ISO yyyy-MM-dd, for LWC segment-1 default
    }

    public class SegmentInput {
        public String segmentType;
        public String startDate;
        public String endDate;
        public Decimal uplift;   // maps to QuoteLineGroup.UnitPriceUplift
        public Decimal discount; // maps to QuoteLineItem.Discount
        public String name;      // maps to QuoteLineGroup.Name
    }

    @AuraEnabled(cacheable=true)
    public static ContextPayload getQuoteRampContext(Id quoteId) {
        if (quoteId == null) {
            throw rampError('Quote Id is required.');
        }
        assertQuoteAccess(quoteId);

        ContextPayload ctx = new ContextPayload();
        ctx.lines = new List<LineRow>();
        ctx.groups = new List<GroupRow>();

        Quote qRec = [SELECT StartDate FROM Quote WHERE Id = :quoteId LIMIT 1];
        ctx.quoteStartDate = qRec.StartDate != null ? String.valueOf(qRec.StartDate) : null;

        for (QuoteLineItem qli : [
            SELECT
                Id,
                LineNumber,
                Quantity,
                PricingTerm,
                QuoteLineGroupId,
                ParentQuoteLineItemId,
                Product2.Name
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
            ORDER BY LineNumber NULLS LAST, CreatedDate
        ]) {
            LineRow row = new LineRow();
            row.id = qli.Id;
            row.productName = qli.Product2 != null ? qli.Product2.Name : '';
            row.quoteLineGroupId = qli.QuoteLineGroupId;
            row.parentQuoteLineItemId = qli.ParentQuoteLineItemId;
            row.lineNumber = toInteger(qli.LineNumber);
            row.quantity = qli.Quantity;
            row.pricingTerm = qli.PricingTerm;
            ctx.lines.add(row);
        }

        for (QuoteLineGroup g : [
            SELECT Id, Name, SortOrder, IsRamped, SegmentType, ParentQuoteLineGroupId, Type
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId
            ORDER BY SortOrder NULLS LAST, Name
        ]) {
            GroupRow gr = new GroupRow();
            gr.id = g.Id;
            gr.name = g.Name;
            gr.sortOrder = g.SortOrder;
            gr.isRamped = g.IsRamped == true;
            gr.segmentType = g.SegmentType;
            gr.parentQuoteLineGroupId = g.ParentQuoteLineGroupId;
            gr.type = g.Type;
            ctx.groups.add(gr);
        }

        return ctx;
    }

    /**
     * New flow: create/resolve segment-1 group, move ALL lines there, ramp N segments, then AddProducts into segment 2…N.
     * @param additionalSegmentLinesJson Map as JSON: { "2": ["lineId"], "3": ["lineId1","lineId2"] } keys are 1-based segment numbers (2…N)
     */
    /** Names of one-time bundle components removed from segments 2+ by the last ramp run (for callers' messages). */
    public static List<String> lastRemovedOneTimeComponents = new List<String>();

    @AuraEnabled
    public static void applyGroupRamp(Id quoteId, String segmentsJson, String additionalSegmentLinesJson) {
        if (quoteId != null) {
            Integer rampedCount = [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :quoteId AND IsRamped = TRUE];
            if (rampedCount > 0) {
                throw rampError(
                    'This quote is already ramped (' + rampedCount + ' segment(s)). Adjust segments, dates and products '
                    + 'directly on the quote, or rebuild the ramp from the AI assistant.'
                );
            }
        }
        applyGroupRampInternal(quoteId, segmentsJson, additionalSegmentLinesJson, null, false);
    }

    @TestVisible
    private static void applyGroupRampInternal(
        Id quoteId,
        String segmentsJson,
        String additionalSegmentLinesJson,
        Id forcedGroupOneId,
        Boolean clearSegmentOneUplift
    ) {
        lastRemovedOneTimeComponents = new List<String>();
        if (quoteId == null) {
            throw rampError('Quote Id is required.');
        }
        if (String.isBlank(segmentsJson)) {
            throw rampError('Segment definition is required.');
        }

        assertQuoteAccess(quoteId);

        List<SegmentInput> segments = parseSegments(segmentsJson);
        if (segments.isEmpty()) {
            throw rampError('At least one segment is required.');
        }
        assertNoEmptyRampSegments(quoteId);

        Map<String, List<String>> additionalBySegment = parseAdditionalSegmentLines(additionalSegmentLinesJson);

        List<QuoteLineItem> allLines = [
            SELECT Id
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
        ];
        if (allLines.isEmpty()) {
            throw rampError('Add products to the quote before applying a ramp.');
        }
        List<Id> allLineIds = new List<Id>();
        for (QuoteLineItem q : allLines) {
            allLineIds.add(q.Id);
        }

        GroupOneResult groupOneResult;
        if (forcedGroupOneId != null) {
            groupOneResult = new GroupOneResult();
            groupOneResult.groupId = forcedGroupOneId;
            groupOneResult.wasCreated = false;
        } else {
            groupOneResult = ensureSegmentOneGroup(quoteId, allLineIds, segments);
        }
        Id groupOneId = groupOneResult.groupId;

        // 1) All lines → segment 1 group. Skipped when ensureSegmentOneGroup just created the
        // group via the GroupAll action, since GroupAll already moved every ungrouped line into it.
        if (!groupOneResult.wasCreated) {
            String groupAllBody = buildGroupQuoteLinesPayload(quoteId, groupOneId, allLineIds);
            throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', groupAllBody));
        }

        QuoteLineGroup g1 = [
            SELECT Id, SortOrder
            FROM QuoteLineGroup
            WHERE Id = :groupOneId
            LIMIT 1
        ];
        Integer expectedSort = g1.SortOrder != null ? g1.SortOrder : 1;

        SegmentInput first = segments[0];
        String segmentTypeApi = mapSegmentType(first.segmentType);

        // 2) First ramp segment (EditGroup on group 1)
        String editGroupBody = buildEditGroupPayload(quoteId, groupOneId, first, segmentTypeApi, expectedSort);
        throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', editGroupBody));

        // 2b) Temporarily ungroup one-time bundles via Revenue Connect so clone doesn't include them.
        // Rule: if a root parent (no ParentQuoteLineItemId) is OneTime, the entire bundle goes to "One Time" group.
        List<QuoteLineItem> oneTimeRoots = [
            SELECT Id
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
              AND QuoteLineGroupId = :groupOneId
              AND SellingModelType = 'OneTime'
              AND ParentQuoteLineItemId = NULL
        ];
        Set<Id> oneTimeRootIds = new Set<Id>();
        for (QuoteLineItem qli : oneTimeRoots) {
            oneTimeRootIds.add(qli.Id);
        }
        List<QuoteLineItem> oneTimeChildren = new List<QuoteLineItem>();
        if (!oneTimeRootIds.isEmpty()) {
            oneTimeChildren = [
                SELECT Id
                FROM QuoteLineItem
                WHERE QuoteId = :quoteId
                  AND ParentQuoteLineItemId IN :oneTimeRootIds
            ];
        }
        List<QuoteLineItem> oneTimeLines = new List<QuoteLineItem>();
        oneTimeLines.addAll(oneTimeRoots);
        oneTimeLines.addAll(oneTimeChildren);
        if (!oneTimeLines.isEmpty()) {
            List<Id> oneTimeLineIds = new List<Id>();
            for (QuoteLineItem qli : oneTimeLines) {
                oneTimeLineIds.add(qli.Id);
            }
            throwIfNotOk(RevConnectCallout.postRev(
                'sales-transaction/actions/place',
                buildUngroupLinesPayload(quoteId, oneTimeLineIds)
            ));
        }

        // 3) Clone additional ramp segments (N-1)
        for (Integer i = 1; i < segments.size(); i++) {
            Id cloneSourceGroupId = findLastRampedGroupId(quoteId);
            if (cloneSourceGroupId == null) {
                throw rampError(
                    'Could not find the last ramp segment to clone. Verify segment 1 was created as ramped.'
                );
            }
            Id fallbackCloneLineId = findPrimaryRampedGroupLineId(quoteId, cloneSourceGroupId);
            String groupCloneBody = buildClonePayload(quoteId, cloneSourceGroupId, true);
            logLong('RevConnect clone payload (group)', groupCloneBody);
            HttpResponse cloneRes = RevConnectCallout.postRev('sales-transaction/actions/clone', groupCloneBody);
            if (isSuccessStatus(cloneRes)) {
                continue;
            }
            String cloneBody = cloneRes != null ? cloneRes.getBody() : null;
            if (isClonePrimarySegmentError(cloneBody) && fallbackCloneLineId != null) {
                String lineCloneBody = buildClonePayload(quoteId, fallbackCloneLineId, true);
                logLong('RevConnect clone payload (line fallback)', lineCloneBody);
                HttpResponse fallbackRes = RevConnectCallout.postRev('sales-transaction/actions/clone', lineCloneBody);
                throwIfNotOk(fallbackRes);
                continue;
            }
            throwIfNotOk(cloneRes);
        }

        // 4) Align dates on all ramped groups
        List<QuoteLineGroup> ramped = [
            SELECT Id, SortOrder
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder ASC NULLS LAST, Name
        ];
        if (ramped.size() < segments.size()) {
            throw rampError(
                'Expected ' +
                    segments.size() +
                    ' ramped group(s) but found ' +
                    ramped.size() +
                    '. Verify Revenue Cloud ramp settings and clone behavior in this org.'
            );
        }
        List<QuoteLineGroup> ordered = new List<QuoteLineGroup>();
        for (Integer j = 0; j < segments.size(); j++) {
            ordered.add(ramped[j]);
        }
        throwIfNotOk(
            RevConnectCallout.postRev('sales-transaction/actions/place', buildEditRampSchedulePayload(quoteId, ordered, segments))
        );

        // 4b) Create a separate non-ramped "One Time" group and move one-time lines there
        if (!oneTimeLines.isEmpty()) {
            List<Id> oneTimeLineIds = new List<Id>();
            for (QuoteLineItem qli : oneTimeLines) {
                oneTimeLineIds.add(qli.Id);
            }
            throwIfNotOk(RevConnectCallout.postRev(
                'sales-transaction/actions/place',
                buildOneTimeGroupPayload(quoteId, oneTimeLineIds)
            ));
        }

        // 5) AddProducts: segment 2…N — duplicate selected lines into those groups
        Map<Id, QuoteLineItem> lineById = new Map<Id, QuoteLineItem>(
            [
                SELECT
                    Id,
                    Product2Id,
                    PricebookEntryId,
                    Quantity,
                    UnitPrice,
                    QuoteId,
                    ParentQuoteLineItemId,
                    BillingFrequency,
                    PeriodBoundary
                FROM QuoteLineItem
                WHERE QuoteId = :quoteId
            ]
        );

        Map<Id, Set<Id>> sourceLineIdsByTargetGroup = new Map<Id, Set<Id>>();
        Map<Id, SegmentInput> segByTargetGroup = new Map<Id, SegmentInput>();
        for (Integer segNum = 2; segNum <= segments.size(); segNum++) {
            List<String> rawIds = additionalBySegment.get(String.valueOf(segNum));
            if (rawIds == null || rawIds.isEmpty()) {
                continue;
            }
            Set<Id> expanded = expandSelectionWithBundles(lineById, rawIds);
            if (expanded.isEmpty()) {
                continue;
            }
            Id targetGroupId = ordered[segNum - 1].Id;
            Set<Id> deduped = removeProductsAlreadyInGroup(targetGroupId, expanded, lineById);
            if (deduped.isEmpty()) {
                continue;
            }
            sourceLineIdsByTargetGroup.put(targetGroupId, deduped);
            segByTargetGroup.put(targetGroupId, segments[segNum - 1]);
        }
        if (!sourceLineIdsByTargetGroup.isEmpty()) {
            String addBody = buildAddProductsPayloadMulti(quoteId, sourceLineIdsByTargetGroup, segByTargetGroup, lineById);
            if (String.isNotBlank(addBody)) {
                throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', addBody));
            }
        }

        // 5b) One-time components inside a term bundle belong to segment 1 only. The clone (and any
        // AddProducts duplication) copies them into segments 2..N, so remove those copies in one
        // DeleteProducts call (Revenue Cloud requires all later-segment copies in the same request).
        removeOneTimeComponentsFromLaterSegments(quoteId, ordered);

        // 6) Apply per-segment Uplift/Discount and propagate SegmentType to line items,
        // across all ramped groups, in a single combined Revenue Connect call.
        applySegmentAttributesAcrossGroups(quoteId, ordered, segments, clearSegmentOneUplift);

        // 6b) Create/reuse a parent RampScheduleGroup for this quote, link every segment group
        // under it, and write each segment's uplift onto its group.
        QuoteLineGroup parentRampGroup = ensureParentRampScheduleGroup(quoteId, 'Ramp Schedule');
        linkSegmentGroupsToParent(ordered, segments, parentRampGroup.Id);

        // 7) Update Quote-level dates and term from segment definitions
        updateQuoteDates(quoteId, segments);
    }

    /**
     * Idempotently resolves the quote's parent RampScheduleGroup — a pure grouping container
     * (no line items, no dates) that every ramp segment group is linked under via
     * ParentQuoteLineGroupId. Plain DML; no Revenue Connect callout needed since this group
     * never holds QuoteLineItems.
     */
    @TestVisible
    private static QuoteLineGroup ensureParentRampScheduleGroup(Id quoteId, String name) {
        List<QuoteLineGroup> existing = [
            SELECT Id
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND Type = 'RampScheduleGroup' AND ParentQuoteLineGroupId = NULL
            LIMIT 1
        ];
        if (!existing.isEmpty()) {
            return existing[0];
        }
        QuoteLineGroup parent = new QuoteLineGroup(
            QuoteId = quoteId,
            Name = String.isNotBlank(name) ? name : 'Ramp Schedule',
            Type = 'RampScheduleGroup',
            SortOrder = 0
        );
        insert parent;
        return parent;
    }

    /**
     * Links every ordered ramp segment group under the given parent RampScheduleGroup and mirrors
     * each segment's uplift value onto its group's UnitPriceUplift. ordered and segments are
     * index-aligned 1:1 (same convention used elsewhere in applyGroupRamp, e.g. ordered[segNum - 1]).
     * UnitPriceUplift always mirrors the current segment input — including clearing to null when a
     * re-run leaves the field blank — so re-applying a ramp never leaves stale uplift values behind.
     */
    @TestVisible
    private static void linkSegmentGroupsToParent(List<QuoteLineGroup> ordered, List<SegmentInput> segments, Id parentGroupId) {
        List<QuoteLineGroup> groupsToLink = new List<QuoteLineGroup>();
        for (Integer i = 0; i < ordered.size(); i++) {
            SegmentInput seg = (i < segments.size()) ? segments[i] : null;
            groupsToLink.add(new QuoteLineGroup(
                Id = ordered[i].Id,
                ParentQuoteLineGroupId = parentGroupId,
                UnitPriceUplift = seg != null ? seg.uplift : null
            ));
        }
        update groupsToLink;
    }

    public class AddProductResult {
        @AuraEnabled public Boolean added;
        @AuraEnabled public Integer segmentCount;
        @AuraEnabled public String productName;
        @AuraEnabled public String message;
    }

    /**
     * Catchable exception for the add-product-to-ramp path.
     *
     * AuraHandledException can ONLY be thrown from an Aura/VF context — from an invocable
     * (Agentforce/Flow) context it raises an *uncatchable* System.LimitException that bypasses
     * the action wrapper's try/catch and surfaces as the generic agent fallback. This path is
     * reached from an invocable action, so it must throw a normal, catchable exception instead.
     */
    public class AddProductException extends Exception {}

    /**
     * Add a NEW catalog product (not an existing quote line) into the quote's ramped segments.
     * Resolves productIdentifier (Product2 Id, PricebookEntry Id, ProductCode, or Product2 Name)
     * to a PricebookEntry on the quote's price book, then AddProducts it into every ramped group
     * (or only the 1-based segment numbers in segmentNumbersJson, e.g. "[2,3]").
     */
    @AuraEnabled
    public static AddProductResult addProductToRampSegments(
        Id quoteId,
        String productIdentifier,
        Decimal quantity,
        String segmentNumbersJson
    ) {
        // NOTE: this path is reached from an invocable (Agentforce/Flow) action, so it must throw
        // catchable AddProductException — never AuraHandledException (uncatchable here). See class doc.
        if (quoteId == null) {
            throw new AddProductException('Quote Id is required.');
        }
        if (String.isBlank(productIdentifier)) {
            throw new AddProductException('A product Id, product code, or product name is required.');
        }
        if ([SELECT COUNT() FROM Quote WHERE Id = :quoteId] == 0) {
            throw new AddProductException('Quote not found or no access.');
        }

        Id pricebookId = resolveQuotePricebookId(quoteId);
        PricebookEntry pbe = resolvePbe(productIdentifier.trim(), pricebookId);

        // Ramped groups in order (segment 1..N).
        List<QuoteLineGroup> rampedGroups = [
            SELECT Id, Name, SortOrder, StartDate, EndDate
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder ASC NULLS LAST, Name
        ];
        if (rampedGroups.isEmpty()) {
            throw new AddProductException('Apply a ramp to this quote before adding products to its segments.');
        }

        List<QuoteLineGroup> targetGroups = selectTargetGroups(rampedGroups, segmentNumbersJson);
        if (targetGroups.isEmpty()) {
            throw new AddProductException('No matching ramp segments were found for the requested segment numbers.');
        }

        // Skip groups that already contain this product.
        List<Id> targetGroupIds = new List<Id>();
        for (QuoteLineGroup g : targetGroups) {
            targetGroupIds.add(g.Id);
        }
        Set<Id> groupsAlreadyHaving = groupsContainingProduct(targetGroupIds, pbe.Product2Id);
        List<QuoteLineGroup> groupsToAdd = new List<QuoteLineGroup>();
        for (QuoteLineGroup g : targetGroups) {
            if (!groupsAlreadyHaving.contains(g.Id)) {
                groupsToAdd.add(g);
            }
        }

        AddProductResult result = new AddProductResult();
        result.productName = pbe.Product2 != null ? pbe.Product2.Name : null;

        if (groupsToAdd.isEmpty()) {
            result.added = false;
            result.segmentCount = 0;
            result.message = 'Product "' + result.productName + '" is already present in all of the requested ramp segment(s); nothing to add.';
            return result;
        }

        Decimal qty = (quantity != null && quantity > 0) ? quantity : 1;
        String payload = buildAddNewProductPayload(quoteId, pbe, qty, groupsToAdd);
        assertRevOk(RevConnectCallout.postRev('sales-transaction/actions/place', payload));

        result.added = true;
        result.segmentCount = groupsToAdd.size();
        result.message = 'Added "' + result.productName + '" to ' + groupsToAdd.size() + ' ramped segment(s).';
        return result;
    }

    private static Id resolveQuotePricebookId(Id quoteId) {
        List<Quote> rows = [SELECT Id, Pricebook2Id FROM Quote WHERE Id = :quoteId LIMIT 1];
        if (!rows.isEmpty() && rows[0].Pricebook2Id != null) {
            return rows[0].Pricebook2Id;
        }
        List<Pricebook2> std = [SELECT Id FROM Pricebook2 WHERE IsStandard = TRUE AND IsActive = TRUE LIMIT 1];
        if (std.isEmpty()) {
            throw new AddProductException('No price book is set on the quote and no active standard price book was found.');
        }
        return std[0].Id;
    }

    /**
     * Resolve a product identifier to an active PricebookEntry on the given price book.
     * Order: explicit PBE Id → Product2 Id → exact ProductCode → Name LIKE → tokenized Name.
     */
    private static PricebookEntry resolvePbe(String identifier, Id pricebookId) {
        // 1) Direct Id — could be a PricebookEntry Id or a Product2 Id.
        Id asId = tryParseId(identifier);
        if (asId != null) {
            String prefix = String.valueOf(asId).substring(0, 3);
            if (prefix == PricebookEntry.SObjectType.getDescribe().getKeyPrefix()) {
                List<PricebookEntry> byPbe = [
                    SELECT Id, UnitPrice, Product2Id, Product2.Name,
                           ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit
                    FROM PricebookEntry
                    WHERE Id = :asId AND Pricebook2Id = :pricebookId
                      AND IsActive = TRUE AND Product2.IsActive = TRUE
                    LIMIT 1
                ];
                if (!byPbe.isEmpty()) {
                    return byPbe[0];
                }
            }
            if (prefix == Product2.SObjectType.getDescribe().getKeyPrefix()) {
                List<PricebookEntry> byProd = pbesForProducts(new Set<Id>{ asId }, pricebookId);
                if (!byProd.isEmpty()) {
                    return byProd[0];
                }
            }
            throw new AddProductException('No active product found for Id "' + identifier + '" on this quote\'s price book.');
        }

        // 2) Exact ProductCode.
        List<PricebookEntry> byCode = [
            SELECT Id, UnitPrice, Product2Id, Product2.Name,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit
            FROM PricebookEntry
            WHERE Pricebook2Id = :pricebookId AND IsActive = TRUE AND Product2.IsActive = TRUE
              AND Product2.ProductCode = :identifier
            ORDER BY Product2.Name
            LIMIT 5
        ];
        PricebookEntry resolvedByCode = pickSingleProduct(identifier, byCode);
        if (resolvedByCode != null) {
            return resolvedByCode;
        }

        // 3) Name LIKE.
        String term = '%' + identifier + '%';
        List<PricebookEntry> byName = [
            SELECT Id, UnitPrice, Product2Id, Product2.Name,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit
            FROM PricebookEntry
            WHERE Pricebook2Id = :pricebookId AND IsActive = TRUE AND Product2.IsActive = TRUE
              AND Product2.Name LIKE :term
            ORDER BY Product2.Name
            LIMIT 10
        ];
        PricebookEntry resolvedByName = pickSingleProduct(identifier, byName);
        if (resolvedByName != null) {
            return resolvedByName;
        }

        // 4) Tokenized Name fallback (AND of significant tokens).
        List<String> tokens = new List<String>();
        for (String t : identifier.split('\\s+')) {
            if (t.trim().length() >= 2) {
                tokens.add(t.trim());
            }
        }
        if (!tokens.isEmpty()) {
            String query = 'SELECT Id, UnitPrice, Product2Id, Product2.Name, ' +
                'ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit ' +
                'FROM PricebookEntry WHERE Pricebook2Id = :pricebookId AND IsActive = TRUE AND Product2.IsActive = TRUE';
            for (String token : tokens) {
                query += ' AND Product2.Name LIKE \'%' + String.escapeSingleQuotes(token) + '%\'';
            }
            query += ' ORDER BY Product2.Name LIMIT 10';
            List<PricebookEntry> byTokens = Database.query(query);
            PricebookEntry resolvedByTokens = pickSingleProduct(identifier, byTokens);
            if (resolvedByTokens != null) {
                return resolvedByTokens;
            }
        }

        throw new AddProductException('No active product found for "' + identifier + '" on this quote\'s price book.');
    }

    /**
     * Reduce a set of candidate PricebookEntries to a single one.
     * Returns null when there were no matches (caller tries the next strategy).
     * Multiple rows for the SAME Product2 (e.g. different selling-model variants) are NOT ambiguous —
     * pick one deterministically (lowest PricebookEntry Id). Genuinely different products throw
     * a catchable ambiguity error listing the distinct product names.
     */
    @TestVisible
    private static PricebookEntry pickSingleProduct(String identifier, List<PricebookEntry> matches) {
        if (matches == null || matches.isEmpty()) {
            return null;
        }
        Map<Id, PricebookEntry> byProduct = new Map<Id, PricebookEntry>();
        for (PricebookEntry pe : matches) {
            PricebookEntry existing = byProduct.get(pe.Product2Id);
            if (existing == null || String.valueOf(pe.Id) < String.valueOf(existing.Id)) {
                byProduct.put(pe.Product2Id, pe);
            }
        }
        if (byProduct.size() == 1) {
            return byProduct.values()[0];
        }
        throw ambiguous(identifier, byProduct.values());
    }

    private static List<PricebookEntry> pbesForProducts(Set<Id> productIds, Id pricebookId) {
        return [
            SELECT Id, UnitPrice, Product2Id, Product2.Name,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit
            FROM PricebookEntry
            WHERE Product2Id IN :productIds AND Pricebook2Id = :pricebookId
              AND IsActive = TRUE AND Product2.IsActive = TRUE
            ORDER BY Product2.Name
        ];
    }

    private static AddProductException ambiguous(String identifier, List<PricebookEntry> matches) {
        Set<String> names = new Set<String>();
        for (PricebookEntry pe : matches) {
            if (pe.Product2 != null && String.isNotBlank(pe.Product2.Name)) {
                names.add(pe.Product2.Name);
            }
        }
        return new AddProductException(
            'More than one product matches "' + identifier + '": ' + String.join(new List<String>(names), ', ') +
            '. Please specify the exact product name, product code, or Id.'
        );
    }

    private static Id tryParseId(String raw) {
        if (String.isBlank(raw)) {
            return null;
        }
        try {
            return Id.valueOf(raw);
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * Pick the target groups. Blank segmentNumbersJson → all ramped groups. Otherwise a JSON array
     * of 1-based segment numbers mapped onto the ordered ramped-group list (out-of-range numbers ignored).
     */
    private static List<QuoteLineGroup> selectTargetGroups(List<QuoteLineGroup> orderedRamped, String segmentNumbersJson) {
        if (String.isBlank(segmentNumbersJson)) {
            return orderedRamped;
        }
        List<Object> raw;
        try {
            raw = (List<Object>) JSON.deserializeUntyped(segmentNumbersJson);
        } catch (Exception e) {
            throw new AddProductException('segmentNumbersJson must be a JSON array of segment numbers, e.g. [2,3].');
        }
        List<QuoteLineGroup> out = new List<QuoteLineGroup>();
        Set<Integer> seen = new Set<Integer>();
        for (Object o : raw) {
            if (o == null) {
                continue;
            }
            Integer n = toInteger(o);
            if (n == null || n < 1 || n > orderedRamped.size() || seen.contains(n)) {
                continue;
            }
            seen.add(n);
            out.add(orderedRamped[n - 1]);
        }
        return out;
    }

    private static Set<Id> groupsContainingProduct(List<Id> groupIds, Id product2Id) {
        Set<Id> out = new Set<Id>();
        for (QuoteLineItem qli : [
            SELECT QuoteLineGroupId
            FROM QuoteLineItem
            WHERE QuoteLineGroupId IN :groupIds AND Product2Id = :product2Id
        ]) {
            out.add(qli.QuoteLineGroupId);
        }
        return out;
    }

    /**
     * AddProducts payload placing ONE resolved catalog product into each target group.
     * Structurally mirrors buildAddProductsPayloadMulti, but the product fields come from the
     * resolved PricebookEntry rather than an existing quote line.
     */
    @TestVisible
    private static String buildAddNewProductPayload(Id quoteId, PricebookEntry pbe, Decimal qty, List<QuoteLineGroup> targetGroups) {
        String q = String.valueOf(quoteId);
        String p2 = String.valueOf(pbe.Product2Id);
        String pbeId = String.valueOf(pbe.Id);
        String price = pbe.UnitPrice == null ? '0' : String.valueOf(pbe.UnitPrice);
        String qtyStr = String.valueOf(qty);
        String billingFrequency = deriveBillingFrequency(pbe);
        Boolean oneTime = pbe.ProductSellingModel != null && pbe.ProductSellingModel.SellingModelType == 'OneTime';

        List<String> records = new List<String>();
        records.add(quotePatchAnchor(q));

        Integer ref = 0;
        for (QuoteLineGroup grp : targetGroups) {
            String g = String.valueOf(grp.Id);
            String startIso = isoDate(grp.StartDate);
            String endIso = isoDate(grp.EndDate);
            records.add(groupPatchAnchor(g));
            String refId = 'addNewLine_' + String.valueOf(ref);
            ref++;
            records.add(
                '{ "referenceId": "' +
                    refId +
                    '", "record": { "attributes": { "type": "QuoteLineItem", "method": "POST", "id": "' +
                    refId +
                    '" },' +
                    '"QuoteId": "' + q + '",' +
                    '"Product2Id": "' + p2 + '",' +
                    '"PricebookEntryId": "' + pbeId + '",' +
                    '"Quantity": ' + qtyStr + ',' +
                    '"UnitPrice": ' + price + ',' +
                    (String.isNotBlank(billingFrequency) ? '"BillingFrequency": "' + billingFrequency + '",' : '') +
                    (String.isNotBlank(startIso) ? '"StartDate": "' + startIso + '",' : '') +
                    (String.isNotBlank(endIso) && !oneTime ? '"EndDate": "' + endIso + '",' : '') +
                    (oneTime ? '' : '"PeriodBoundary": "Anniversary",') +
                    '"QuoteLineGroupId": "' + g + '"' +
                    ' } }'
            );
        }

        return '{' +
            '"groupRampAction": "AddProducts",' +
            '"pricingPref": "System",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() +
            ',' +
            '"graph": {' +
            '"graphId": "updateQuote",' +
            '"records": [' +
            String.join(records, ',') +
            ']' +
            '}' +
            '}';
    }

    private static String isoDate(Date d) {
        return d == null
            ? null
            : DateTime.newInstanceGmt(d, Time.newInstance(0, 0, 0, 0)).formatGmt('yyyy-MM-dd') + 'T00:00:00.000Z';
    }

    private static String deriveBillingFrequency(PricebookEntry pbe) {
        if (pbe.ProductSellingModel == null) {
            return null;
        }
        String term = String.valueOf(pbe.ProductSellingModel.PricingTermUnit);
        if (String.isBlank(term)) {
            return null;
        }
        Map<String, String> termToFrequency = new Map<String, String>{
            'Months' => 'Monthly',
            'Annual' => 'Annual',
            'Quarterly' => 'Quarterly',
            'Semi-Annual' => 'Semi-Annual'
        };
        return termToFrequency.get(term);
    }

    private class GroupOneResult {
        Id groupId;
        Boolean wasCreated;
    }

    private static GroupOneResult ensureSegmentOneGroup(Id quoteId, List<Id> allLineIds, List<SegmentInput> segments) {
        // Pick the first group that is not a ramp-schedule container (a group other groups sit under);
        // Revenue Cloud does not allow line items directly in a ramp schedule group.
        List<QuoteLineGroup> allGroups = [
            SELECT Id, ParentQuoteLineGroupId
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId
            ORDER BY SortOrder ASC NULLS LAST, CreatedDate ASC
        ];
        Set<Id> containerIds = new Set<Id>();
        for (QuoteLineGroup g : allGroups) {
            if (g.ParentQuoteLineGroupId != null) {
                containerIds.add(g.ParentQuoteLineGroupId);
            }
        }
        for (QuoteLineGroup g : allGroups) {
            if (!containerIds.contains(g.Id)) {
                GroupOneResult r = new GroupOneResult();
                r.groupId = g.Id;
                r.wasCreated = false;
                return r;
            }
        }

        String seg1Name = (segments != null && !segments.isEmpty() && String.isNotBlank(segments[0].name))
            ? segments[0].name
            : 'Ramp - Segment 1';
        throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', buildInitialGroupAllPayload(quoteId, seg1Name)));

        List<QuoteLineGroup> created = [
            SELECT Id
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId
            ORDER BY SortOrder ASC NULLS LAST, CreatedDate ASC
            LIMIT 1
        ];
        if (created.isEmpty()) {
            throw rampError(
                'Revenue Connect did not create a quote line group. Verify Revenue Cloud permissions and quote state.'
            );
        }
        GroupOneResult r = new GroupOneResult();
        r.groupId = created[0].Id;
        r.wasCreated = true;
        return r;
    }

    private static String buildInitialGroupAllPayload(Id quoteId, String groupName) {
        String q = String.valueOf(quoteId);
        String safeName = String.isNotBlank(groupName) ? groupName : 'Ramp - Segment 1';
        return '{' +
            '"pricingPref": "Force",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() +
            ',' +
            '"graph": {' +
            '"graphId": "groupQuote",' +
            '"records": [' +
            '{ "referenceId": "refQuote", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
            q +
            '" } } },' +
            '{ "referenceId": "refQlg1", "record": { "attributes": { "type": "QuoteLineGroup", "method": "POST", "action": "GroupAll" },' +
            '"Name": "' + safeName + '",' +
            '"QuoteId": "@{refQuote.id}"' +
            ' } }' +
            ']' +
            '}' +
            '}';
    }

    private static Map<String, List<String>> parseAdditionalSegmentLines(String jsonStr) {
        Map<String, List<String>> out = new Map<String, List<String>>();
        if (String.isBlank(jsonStr)) {
            return out;
        }
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(jsonStr);
        for (String key : root.keySet()) {
            List<Object> arr = (List<Object>) root.get(key);
            List<String> ids = new List<String>();
            if (arr != null) {
                for (Object o : arr) {
                    if (o != null) {
                        ids.add(String.valueOf(o));
                    }
                }
            }
            out.put(key, ids);
        }
        return out;
    }

    /**
     * Include bundle children when a parent or any member is selected (same root subtree).
     */
    private static Set<Id> expandSelectionWithBundles(Map<Id, QuoteLineItem> lineById, List<String> selectedIds) {
        Set<Id> selected = new Set<Id>();
        for (String s : selectedIds) {
            if (!String.isBlank(s)) {
                selected.add((Id) s);
            }
        }
        Map<Id, Id> parentById = new Map<Id, Id>();
        Map<Id, List<Id>> childrenByParent = new Map<Id, List<Id>>();
        for (QuoteLineItem q : lineById.values()) {
            if (q.ParentQuoteLineItemId != null) {
                parentById.put(q.Id, q.ParentQuoteLineItemId);
                if (!childrenByParent.containsKey(q.ParentQuoteLineItemId)) {
                    childrenByParent.put(q.ParentQuoteLineItemId, new List<Id>());
                }
                childrenByParent.get(q.ParentQuoteLineItemId).add(q.Id);
            }
        }
        Set<Id> roots = new Set<Id>();
        for (Id sid : selected) {
            Id root = sid;
            while (parentById.containsKey(root)) {
                root = parentById.get(root);
            }
            roots.add(root);
        }
        Set<Id> expanded = new Set<Id>();
        for (Id root : roots) {
            expanded.add(root);
            addDescendants(root, childrenByParent, expanded);
        }
        return expanded;
    }

    private static void addDescendants(Id parent, Map<Id, List<Id>> childrenByParent, Set<Id> expanded) {
        if (!childrenByParent.containsKey(parent)) {
            return;
        }
        for (Id c : childrenByParent.get(parent)) {
            expanded.add(c);
            addDescendants(c, childrenByParent, expanded);
        }
    }

    private static Set<Id> removeProductsAlreadyInGroup(Id targetGroupId, Set<Id> sourceLineIds, Map<Id, QuoteLineItem> lineById) {
        Set<Id> existingProductIds = new Set<Id>();
        for (QuoteLineItem qli : [
            SELECT Product2Id
            FROM QuoteLineItem
            WHERE QuoteLineGroupId = :targetGroupId
        ]) {
            if (qli.Product2Id != null) {
                existingProductIds.add(qli.Product2Id);
            }
        }

        Set<Id> out = new Set<Id>();
        for (Id lineId : sourceLineIds) {
            QuoteLineItem src = lineById.get(lineId);
            if (src == null || src.Product2Id == null) {
                continue;
            }
            if (!existingProductIds.contains(src.Product2Id)) {
                out.add(lineId);
            }
        }
        return out;
    }

    private static String quotePatchAnchor(String quoteId) {
        return '{ "referenceId": "' +
            quoteId +
            '", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
            quoteId +
            '" } } }';
    }

    private static String groupPatchAnchor(String groupId) {
        return '{ "referenceId": "' +
            groupId +
            '", "record": { "attributes": { "type": "QuoteLineGroup", "method": "PATCH", "id": "' +
            groupId +
            '" } } }';
    }

    /**
     * Builds a single AddProducts graph spanning every target segment that has additional lines,
     * instead of one Revenue Connect call per segment.
     */
    private static String buildAddProductsPayloadMulti(
        Id quoteId,
        Map<Id, Set<Id>> sourceLineIdsByTargetGroup,
        Map<Id, SegmentInput> segByTargetGroup,
        Map<Id, QuoteLineItem> lineById
    ) {
        String q = String.valueOf(quoteId);
        List<String> records = new List<String>();
        records.add(quotePatchAnchor(q));

        Integer ref = 0;
        for (Id targetGroupId : sourceLineIdsByTargetGroup.keySet()) {
            Set<Id> sourceLineIds = sourceLineIdsByTargetGroup.get(targetGroupId);
            if (sourceLineIds == null || sourceLineIds.isEmpty()) {
                continue;
            }
            String g = String.valueOf(targetGroupId);
            records.add(groupPatchAnchor(g));

            SegmentInput segRow = segByTargetGroup.get(targetGroupId);
            String startIso = (segRow != null && segRow.startDate != null) ? segRow.startDate + 'T00:00:00.000Z' : '';

            for (Id lid : sourceLineIds) {
                QuoteLineItem src = lineById.get(lid);
                if (src == null) {
                    continue;
                }
                String refId = 'addLine_' + String.valueOf(ref);
                ref++;
                String pbe = String.valueOf(src.PricebookEntryId);
                String p2 = String.valueOf(src.Product2Id);
                String qty = src.Quantity == null ? '1' : String.valueOf(src.Quantity);
                String price = src.UnitPrice == null ? '0' : String.valueOf(src.UnitPrice);
                String billingFrequency = String.valueOf(src.BillingFrequency);
                String periodBoundary = String.valueOf(src.PeriodBoundary);
                if (String.isBlank(periodBoundary) || periodBoundary == 'null') {
                    periodBoundary = 'Anniversary';
                }

                records.add(
                    '{ "referenceId": "' +
                        refId +
                        '", "record": { "attributes": { "type": "QuoteLineItem", "method": "POST", "id": "' +
                        refId +
                        '" },' +
                        '"QuoteId": "' +
                        q +
                        '",' +
                        '"Product2Id": "' +
                        p2 +
                        '",' +
                        '"PricebookEntryId": "' +
                        pbe +
                        '",' +
                        '"Quantity": ' +
                        qty +
                        ',' +
                        '"UnitPrice": ' +
                        price +
                        ',' +
                        (String.isNotBlank(billingFrequency) && billingFrequency != 'null'
                            ? '"BillingFrequency": "' + billingFrequency + '",'
                            : '') +
                        '"PeriodBoundary": "' +
                        periodBoundary +
                        '",' +
                        (String.isNotBlank(startIso) ? '"StartDate": "' + startIso + '",' : '') +
                        '"QuoteLineGroupId": "' +
                        g +
                        '"' +
                        ' } }'
                );
            }
        }

        if (ref == 0) {
            return null;
        }

        return '{' +
            '"groupRampAction": "AddProducts",' +
            '"pricingPref": "System",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() +
            ',' +
            '"graph": {' +
            '"graphId": "updateQuote",' +
            '"records": [' +
            String.join(records, ',') +
            ']' +
            '}' +
            '}';
    }

    private static Integer toInteger(Object v) {
        if (v == null) {
            return null;
        }
        if (v instanceof Integer) {
            return (Integer) v;
        }
        if (v instanceof Decimal) {
            return ((Decimal) v).intValue();
        }
        try {
            return Integer.valueOf(String.valueOf(v));
        } catch (Exception e) {
            return null;
        }
    }

    private static void assertQuoteAccess(Id quoteId) {
        List<Quote> rows = [SELECT Id FROM Quote WHERE Id = :quoteId LIMIT 1];
        if (rows.isEmpty()) {
            throw rampError('Quote not found or no access.');
        }
    }

    private static List<SegmentInput> parseSegments(String jsonStr) {
        List<SegmentInput> out = new List<SegmentInput>();
        List<Object> raw = (List<Object>) JSON.deserializeUntyped(jsonStr);
        for (Object o : raw) {
            Map<String, Object> m = (Map<String, Object>) o;
            SegmentInput s = new SegmentInput();
            s.segmentType = (String) m.get('segmentType');
            s.startDate = (String) m.get('startDate');
            s.endDate = (String) m.get('endDate');
            s.uplift = m.get('uplift') != null ? (Decimal) m.get('uplift') : null;
            s.discount = m.get('discount') != null ? (Decimal) m.get('discount') : null;
            s.name = (String) m.get('name');
            out.add(s);
        }
        return out;
    }

    private static String mapSegmentType(String uiValue) {
        if (String.isBlank(uiValue)) {
            return 'Custom';
        }
        String v = uiValue.toLowerCase();
        if (v == 'yearly') {
            return 'Yearly';
        }
        return 'Custom';
    }

    private static String buildConfigurationPrefJson() {
        return '"configurationPref": {' +
            '"configurationMethod": "Skip",' +
            '"configurationOptions": {' +
            '"validateProductCatalog": true,' +
            '"validateAmendRenewCancel": true,' +
            '"executeConfigurationRules": true,' +
            '"addDefaultConfiguration": true' +
            '}' +
            '}';
    }

    private static String buildGroupQuoteLinesPayload(Id quoteId, Id groupId, List<Id> lineIds) {
        List<String> records = new List<String>();
        records.add(
            '{ "referenceId": "' +
                String.valueOf(quoteId) +
                '", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
                String.valueOf(quoteId) +
                '" } } }'
        );
        for (Id lineId : lineIds) {
            records.add(
                '{ "referenceId": "' +
                    String.valueOf(lineId) +
                    '", "record": { "attributes": { "type": "QuoteLineItem", "method": "PATCH", "id": "' +
                    String.valueOf(lineId) +
                    '" }, "QuoteLineGroupId": "' +
                    String.valueOf(groupId) +
                    '" } }'
            );
        }
        return '{' +
            '"pricingPref": "System",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() +
            ',' +
            '"graph": {' +
            '"graphId": "groupQuoteLines",' +
            '"records": [' +
            String.join(records, ',') +
            ']' +
            '}' +
            '}';
    }

    private static String buildUngroupLinesPayload(Id quoteId, List<Id> lineIds) {
        List<String> records = new List<String>();
        records.add(
            '{ "referenceId": "' +
                String.valueOf(quoteId) +
                '", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
                String.valueOf(quoteId) +
                '" } } }'
        );
        for (Id lineId : lineIds) {
            records.add(
                '{ "referenceId": "' +
                    String.valueOf(lineId) +
                    '", "record": { "attributes": { "type": "QuoteLineItem", "method": "PATCH", "id": "' +
                    String.valueOf(lineId) +
                    '" }, "QuoteLineGroupId": null } }'
            );
        }
        return '{' +
            '"pricingPref": "Skip",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() +
            ',' +
            '"graph": {' +
            '"graphId": "ungroupOneTime",' +
            '"records": [' +
            String.join(records, ',') +
            ']' +
            '}' +
            '}';
    }

    private static String buildOneTimeGroupPayload(Id quoteId, List<Id> lineIds) {
        String q = String.valueOf(quoteId);
        List<String> records = new List<String>();
        records.add(
            '{ "referenceId": "refQuote", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
            q + '" } } }'
        );
        records.add(
            '{ "referenceId": "refOtGroup", "record": { "attributes": { "type": "QuoteLineGroup", "method": "POST" },' +
            '"Name": "One Time",' +
            '"QuoteId": "@{refQuote.id}"' +
            ' } }'
        );
        for (Id lineId : lineIds) {
            String lid = String.valueOf(lineId);
            records.add(
                '{ "referenceId": "' + lid + '", "record": { "attributes": { "type": "QuoteLineItem", "method": "PATCH", "id": "' +
                lid + '" }, "QuoteLineGroupId": "@{refOtGroup.id}" } }'
            );
        }
        return '{' +
            '"pricingPref": "Skip",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() + ',' +
            '"graph": {' +
            '"graphId": "createOneTimeGroup",' +
            '"records": [' + String.join(records, ',') + ']' +
            '}' +
            '}';
    }

    private static String buildEditGroupPayload(
        Id quoteId,
        Id groupId,
        SegmentInput seg,
        String segmentTypeApi,
        Integer sortOrder
    ) {
        String q = String.valueOf(quoteId);
        String g = String.valueOf(groupId);
        String nameField = '';
        if (String.isNotBlank(seg.name)) {
            nameField = '"Name": "' + seg.name + '",';
        }
        return '{' +
            '"groupRampAction": "EditGroup",' +
            '"pricingPref": "System",' +
            '"graph": {' +
            '"graphId": "updateQuote",' +
            '"records": [' +
            '{ "referenceId": "' +
            q +
            '", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
            q +
            '" } } },' +
            '{ "referenceId": "' +
            g +
            '", "record": { "attributes": { "type": "QuoteLineGroup", "method": "PATCH", "id": "' +
            g +
            '" },' +
            nameField +
            '"StartDate": "' +
            seg.startDate +
            '",' +
            '"EndDate": "' +
            seg.endDate +
            '",' +
            '"SortOrder": ' +
            sortOrder +
            ',' +
            '"IsRamped": true,' +
            '"SegmentType": "' +
            segmentTypeApi +
            '"' +
            ' } }' +
            ']' +
            '}' +
            '}';
    }

    private static String buildClonePayload(Id quoteId, Id recordId, Boolean includeLineScope) {
        String payload = '{' +
            '"recordIds": ["' +
            String.valueOf(recordId) +
            '"],' +
            '"salesTransactionId": "' +
            String.valueOf(quoteId) +
            '"';
        if (includeLineScope == true) {
            payload += ',"options": { "lineScope": "AllLines" }';
        }
        payload += '}';
        return payload;
    }

    private static String buildEditRampSchedulePayload(Id quoteId, List<QuoteLineGroup> groups, List<SegmentInput> segments) {
        String q = String.valueOf(quoteId);
        List<String> records = new List<String>();
        records.add(
            '{ "referenceId": "' +
                q +
                '", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' +
                q +
                '" } } }'
        );
        for (Integer i = 0; i < groups.size(); i++) {
            SegmentInput seg = segments[i];
            String gid = String.valueOf(groups[i].Id);
            String nameField = '';
            if (String.isNotBlank(seg.name)) {
                nameField = '"Name": "' + seg.name + '", ';
            }
            records.add(
                '{ "referenceId": "' +
                    gid +
                    '", "record": { "attributes": { "type": "QuoteLineGroup", "method": "PATCH", "id": "' +
                    gid +
                    '" }, ' + nameField + '"StartDate": "' +
                    seg.startDate +
                    '", "EndDate": "' +
                    seg.endDate +
                    '" } }'
            );
        }
        return '{' +
            '"groupRampAction": "EditRampSchedule",' +
            '"pricingPref": "System",' +
            '"graph": {' +
            '"graphId": "updateQuote",' +
            '"records": [' +
            String.join(records, ',') +
            ']' +
            '}' +
            '}';
    }

    private static Id findPrimaryRampedGroupId(Id quoteId) {
        List<QuoteLineGroup> primaryGroups = [
            SELECT Id
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder ASC NULLS LAST
            LIMIT 1
        ];
        if (primaryGroups.isEmpty()) {
            return null;
        }
        return primaryGroups[0].Id;
    }

    private static Id findLastRampedGroupId(Id quoteId) {
        List<QuoteLineGroup> lastGroups = [
            SELECT Id
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder DESC NULLS LAST
            LIMIT 1
        ];
        if (lastGroups.isEmpty()) {
            return null;
        }
        return lastGroups[0].Id;
    }

    private static Id findPrimaryRampedGroupLineId(Id quoteId, Id primaryGroupId) {
        if (primaryGroupId == null) {
            return null;
        }
        List<QuoteLineItem> qlis = [
            SELECT Id
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND QuoteLineGroupId = :primaryGroupId
            ORDER BY LineNumber NULLS LAST
            LIMIT 1
        ];
        return qlis.isEmpty() ? null : qlis[0].Id;
    }

    private static Boolean isSuccessStatus(HttpResponse res) {
        if (res == null) {
            return false;
        }
        Integer code = res.getStatusCode();
        return code >= 200 && code < 300;
    }

    private static Boolean isClonePrimarySegmentError(String body) {
        if (String.isBlank(body)) {
            return false;
        }
        String normalized = body.toLowerCase();
        return normalized.contains('isn&#39;t the primary segment') || normalized.contains('isn\'t the primary segment');
    }

    private static void throwIfNotOk(HttpResponse res) {
        if (res == null) {
            throw rampError('Empty response from Revenue Connect.');
        }
        Integer code = res.getStatusCode();
        if (code >= 200 && code < 300) {
            return;
        }
        String body = res.getBody();
        logLong('RevConnect response body', body);
        String msg = 'Revenue Connect error (' + code + '): ' + (String.isBlank(body) ? res.getStatus() : body.left(2000));
        throw rampError(msg);
    }

    /**
     * Catchable mirror of throwIfNotOk for the invocable add-product path (throws AddProductException,
     * not AuraHandledException). See AddProductException class doc for why the distinction matters.
     */
    private static void assertRevOk(HttpResponse res) {
        if (res == null) {
            throw new AddProductException('Empty response from Revenue Connect.');
        }
        Integer code = res.getStatusCode();
        if (code >= 200 && code < 300) {
            return;
        }
        String body = res.getBody();
        logLong('RevConnect response body', body);
        throw new AddProductException(
            'Revenue Connect error (' + code + '): ' + (String.isBlank(body) ? res.getStatus() : body.left(2000))
        );
    }


    /**
     * Applies per-segment Uplift/Discount (non-one-time lines only) and propagates each group's
     * SegmentType to its line items (all lines), across every ramped group, in a single Revenue
     * Connect call instead of up to two calls per group. Uplift is also mirrored onto each
     * segment's QuoteLineGroup.UnitPriceUplift (see linkSegmentGroupsToParent).
     */
    private static void applySegmentAttributesAcrossGroups(Id quoteId, List<QuoteLineGroup> orderedGroups, List<SegmentInput> segments) {
        applySegmentAttributesAcrossGroups(quoteId, orderedGroups, segments, false);
    }
    private static void applySegmentAttributesAcrossGroups(
        Id quoteId,
        List<QuoteLineGroup> orderedGroups,
        List<SegmentInput> segments,
        Boolean clearSegmentOneUplift
    ) {
        Id firstGroupId = orderedGroups.isEmpty() ? null : orderedGroups[0].Id;
        Set<Id> allGroupIds = new Set<Id>();
        Map<Id, SegmentInput> segByGroupId = new Map<Id, SegmentInput>();
        for (Integer i = 0; i < orderedGroups.size(); i++) {
            Id gId = orderedGroups[i].Id;
            allGroupIds.add(gId);
            if (i < segments.size()) {
                segByGroupId.put(gId, segments[i]);
            }
        }
        if (allGroupIds.isEmpty()) {
            return;
        }

        Map<Id, String> segTypeByGroupId = new Map<Id, String>();
        for (QuoteLineGroup g : [SELECT Id, SegmentType FROM QuoteLineGroup WHERE Id IN :allGroupIds]) {
            if (String.isNotBlank(g.SegmentType)) {
                segTypeByGroupId.put(g.Id, g.SegmentType);
            }
        }

        Set<Id> relevantGroupIds = new Set<Id>();
        for (Id gId : allGroupIds) {
            SegmentInput seg = segByGroupId.get(gId);
            Boolean hasUpliftOrDiscount = seg != null && (seg.uplift != null || seg.discount != null);
            if (hasUpliftOrDiscount || segTypeByGroupId.containsKey(gId) || (clearSegmentOneUplift == true && gId == firstGroupId)) {
                relevantGroupIds.add(gId);
            }
        }
        if (relevantGroupIds.isEmpty()) {
            return;
        }

        Map<Id, List<QuoteLineItem>> linesByGroup = new Map<Id, List<QuoteLineItem>>();
        for (QuoteLineItem qli : [
            SELECT Id, QuoteLineGroupId, SellingModelType
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
              AND QuoteLineGroupId IN :relevantGroupIds
        ]) {
            if (!linesByGroup.containsKey(qli.QuoteLineGroupId)) {
                linesByGroup.put(qli.QuoteLineGroupId, new List<QuoteLineItem>());
            }
            linesByGroup.get(qli.QuoteLineGroupId).add(qli);
        }

        String q = String.valueOf(quoteId);
        List<String> records = new List<String>();
        records.add(quotePatchAnchor(q));
        Boolean anyLine = false;

        for (Id gId : relevantGroupIds) {
            List<QuoteLineItem> lines = linesByGroup.get(gId);
            if (lines == null || lines.isEmpty()) {
                continue;
            }
            records.add(groupPatchAnchor(String.valueOf(gId)));

            SegmentInput seg = segByGroupId.get(gId);
            String segType = segTypeByGroupId.get(gId);
            for (QuoteLineItem qli : lines) {
                List<String> fieldParts = new List<String>();
                if (String.isNotBlank(segType)) {
                    fieldParts.add('"SegmentType": "' + segType + '"');
                }
                Boolean isOneTime = qli.SellingModelType == 'OneTime';
                if (!isOneTime && seg != null) {
                    if (seg.uplift != null) {
                        fieldParts.add('"UnitPriceUplift": ' + seg.uplift);
                    } else if (clearSegmentOneUplift == true && gId == firstGroupId) {
                        fieldParts.add('"UnitPriceUplift": null');
                    }
                    if (seg.discount != null) {
                        fieldParts.add('"Discount": ' + seg.discount);
                    }
                }
                if (fieldParts.isEmpty()) {
                    continue;
                }
                String lid = String.valueOf(qli.Id);
                records.add(
                    '{ "referenceId": "' + lid + '", "record": { "attributes": { "type": "QuoteLineItem", "method": "PATCH", "id": "' +
                    lid + '" }, ' + String.join(fieldParts, ', ') + ' } }'
                );
                anyLine = true;
            }
        }
        if (!anyLine) {
            return;
        }

        String payload = '{' +
            '"pricingPref": "System",' +
            '"catalogRatesPref": "Skip",' +
            buildConfigurationPrefJson() + ',' +
            '"graph": {' +
            '"graphId": "applySegmentAttributes",' +
            '"records": [' + String.join(records, ',') + ']' +
            '}' +
            '}';
        throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', payload));
    }

    private static void updateQuoteDates(Id quoteId, List<SegmentInput> segments) {
        if (segments.isEmpty()) {
            return;
        }
        String firstStart = segments[0].startDate;
        String lastEnd = segments[segments.size() - 1].endDate;

        Quote q = new Quote(Id = quoteId);
        if (String.isNotBlank(firstStart)) {
            q.StartDate = Date.valueOf(firstStart);
        }
        // Do not write the standard Quote.EndDate: native repricing copies it onto Evergreen lines.
        // The term end date lives in RLM_EndDate__c (set below).
        if (String.isNotBlank(lastEnd)) {
            // Keep the custom quote end date (used by docs + line date sync) aligned with the ramp.
            q.RLM_EndDate__c = Date.valueOf(lastEnd);
        }
        q.RLM_TermMonths__c = totalTermMonths(segments);
        update q;
    }

    /**
     * Total term in months across segments. Segment end dates are inclusive
     * (e.g. 2026-11-30 → 2027-11-29 is 12 months), so measure to endDate + 1 day.
     */
    @TestVisible
    private static Integer totalTermMonths(List<SegmentInput> segments) {
        Integer totalMonths = 0;
        for (SegmentInput seg : segments) {
            if (String.isNotBlank(seg.startDate) && String.isNotBlank(seg.endDate)) {
                Date segStart = Date.valueOf(seg.startDate);
                Date segEndExclusive = Date.valueOf(seg.endDate).addDays(1);
                totalMonths += segStart.monthsBetween(segEndExclusive);
            }
        }
        return totalMonths;
    }

    /**
     * Fails fast with a clear message when the quote already carries empty ramp segments
     * (e.g. a ramp schedule left by another process), which Revenue Cloud would otherwise
     * reject mid-way with "You can't add line items to a ramp schedule group".
     */
    private static void assertNoEmptyRampSegments(Id quoteId) {
        Set<Id> groupsWithLines = new Set<Id>();
        for (QuoteLineItem qli : [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE QuoteId = :quoteId AND QuoteLineGroupId != NULL]) {
            groupsWithLines.add(qli.QuoteLineGroupId);
        }
        Integer emptyRamped = 0;
        for (QuoteLineGroup g : [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :quoteId AND IsRamped = TRUE]) {
            if (!groupsWithLines.contains(g.Id)) {
                emptyRamped++;
            }
        }
        if (emptyRamped > 0) {
            throw rampError(
                'This quote already has ' + emptyRamped +
                ' empty ramp segment(s). Remove the existing ramp schedule before applying a new ramp.'
            );
        }
    }

    private static void logLong(String label, String text) {
        if (String.isBlank(text)) {
            System.debug(label + ': <empty>');
            return;
        }
        Integer chunkSize = 900;
        for (Integer i = 0; i < text.length(); i += chunkSize) {
            Integer endIdx = Math.min(i + chunkSize, text.length());
            System.debug(label + ' [' + i + '-' + (endIdx - 1) + ']: ' + text.substring(i, endIdx));
        }
    }

    // ---------------------------------------------------------------------
    // One-time bundle components: segment 1 only
    // ---------------------------------------------------------------------

    /**
     * Lines in the given later segments that are one-time components of a bundle whose root is
     * not one-time (one-time roots are already moved to the "One Time" group), plus their descendants.
     */
    @TestVisible
    private static Set<Id> oneTimeComponentIdsToRemove(List<QuoteLineItem> lines, Set<Id> laterGroupIds) {
        Map<Id, QuoteLineItem> byId = new Map<Id, QuoteLineItem>(lines);
        Map<Id, List<Id>> childrenByParent = new Map<Id, List<Id>>();
        for (QuoteLineItem l : lines) {
            if (l.ParentQuoteLineItemId != null) {
                if (!childrenByParent.containsKey(l.ParentQuoteLineItemId)) {
                    childrenByParent.put(l.ParentQuoteLineItemId, new List<Id>());
                }
                childrenByParent.get(l.ParentQuoteLineItemId).add(l.Id);
            }
        }
        Set<Id> out = new Set<Id>();
        for (QuoteLineItem l : lines) {
            if (!laterGroupIds.contains(l.QuoteLineGroupId) || l.SellingModelType != 'OneTime' || l.ParentQuoteLineItemId == null) {
                continue;
            }
            QuoteLineItem root = l;
            Integer guard = 0;
            while (root.ParentQuoteLineItemId != null && byId.containsKey(root.ParentQuoteLineItemId) && guard++ < 20) {
                root = byId.get(root.ParentQuoteLineItemId);
            }
            if (root.SellingModelType == 'OneTime') {
                continue;
            }
            out.add(l.Id);
            addDescendants(l.Id, childrenByParent, out);
        }
        return out;
    }

    private static void removeOneTimeComponentsFromLaterSegments(Id quoteId, List<QuoteLineGroup> ordered) {
        if (ordered == null || ordered.size() < 2) {
            return;
        }
        Set<Id> laterGroupIds = new Set<Id>();
        for (Integer i = 1; i < ordered.size(); i++) {
            laterGroupIds.add(ordered[i].Id);
        }
        List<QuoteLineItem> lines = [
            SELECT Id, QuoteLineGroupId, SellingModelType, ParentQuoteLineItemId, Product2.Name
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
        ];
        Set<Id> toRemove = oneTimeComponentIdsToRemove(lines, laterGroupIds);
        if (toRemove.isEmpty()) {
            return;
        }
        throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', buildDeleteProductsPayload(quoteId, new List<Id>(toRemove))));
        Set<String> names = new Set<String>();
        for (QuoteLineItem l : lines) {
            if (toRemove.contains(l.Id) && l.Product2 != null) {
                names.add(l.Product2.Name);
            }
        }
        lastRemovedOneTimeComponents = new List<String>(names);
        lastRemovedOneTimeComponents.sort();
    }

    @TestVisible
    private static String buildDeleteProductsPayload(Id quoteId, List<Id> lineIds) {
        List<String> records = new List<String>{ quotePatchAnchor(String.valueOf(quoteId)) };
        for (Id lid : lineIds) {
            records.add(recordJson('QuoteLineItem', 'DELETE', lid));
        }
        return rampActionPayload('DeleteProducts', 'deleteProducts', records);
    }

    @TestVisible
    private static String buildDeleteSegmentPayload(Id quoteId, Id groupId, List<Id> lineIds) {
        List<String> records = new List<String>{ quotePatchAnchor(String.valueOf(quoteId)), recordJson('QuoteLineGroup', 'DELETE', groupId) };
        for (Id lid : lineIds) {
            records.add(recordJson('QuoteLineItem', 'DELETE', lid));
        }
        return rampActionPayload('DeleteSegment', 'deleteSegment', records);
    }

    @TestVisible
    private static String buildConvertToNonRampedPayload(Id quoteId, Id groupId) {
        List<String> records = new List<String>{ quotePatchAnchor(String.valueOf(quoteId)), recordJson('QuoteLineGroup', 'PATCH', groupId) };
        return rampActionPayload('ConvertToNonRampedGroup', 'convertGroup', records);
    }

    private static String recordJson(String type, String method, Id recordId) {
        String rid = String.valueOf(recordId);
        return '{ "referenceId": "' + rid + '", "record": { "attributes": { "type": "' + type + '", "method": "' + method
            + '", "id": "' + rid + '" } } }';
    }

    private static String rampActionPayload(String action, String graphId, List<String> records) {
        return '{"groupRampAction": "' + action + '", "pricingPref": "System", "graph": {"graphId": "' + graphId
            + '", "records": [' + String.join(records, ',') + ']}}';
    }

    // ---------------------------------------------------------------------
    // Rebuild an existing ramp (AI assistant only)
    // ---------------------------------------------------------------------

    public class RebuildResult {
        public Integer removedSegments = 0;
        public List<String> segmentOnlyProductsDropped = new List<String>();
        public List<String> oneTimeComponentsKeptInSegmentOne = new List<String>();
    }

    /**
     * Rebuilds the ramp on an already-ramped quote: deletes segments 2..N (with their lines),
     * converts segment 1 back to a normal group, then runs the normal ramp from segment 1's lines.
     * Segment 1 lines (quantities, discounts) are kept; products that exist only in later segments
     * are dropped and reported. Not exposed to the Ramp Lines screen (users edit ramps directly there).
     */
    public static RebuildResult rebuildGroupRamp(Id quoteId, String segmentsJson, String additionalSegmentLinesJson) {
        if (quoteId == null) {
            throw rampError('Quote Id is required.');
        }
        assertQuoteAccess(quoteId);
        RebuildResult result = new RebuildResult();
        List<QuoteLineGroup> ramped = [
            SELECT Id, Name
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId AND IsRamped = TRUE
            ORDER BY SortOrder ASC NULLS LAST, Name
        ];
        if (ramped.isEmpty()) {
            applyGroupRampInternal(quoteId, segmentsJson, additionalSegmentLinesJson, null, false);
            result.oneTimeComponentsKeptInSegmentOne = lastRemovedOneTimeComponents;
            return result;
        }
        Id segOneId = ramped[0].Id;
        Map<Id, List<Id>> lineIdsByGroup = new Map<Id, List<Id>>();
        Set<Id> segOneProducts = new Set<Id>();
        Map<Id, String> laterProductNames = new Map<Id, String>();
        for (QuoteLineItem l : [
            SELECT Id, QuoteLineGroupId, Product2Id, Product2.Name
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND QuoteLineGroupId IN :new Map<Id, QuoteLineGroup>(ramped).keySet()
        ]) {
            if (!lineIdsByGroup.containsKey(l.QuoteLineGroupId)) {
                lineIdsByGroup.put(l.QuoteLineGroupId, new List<Id>());
            }
            lineIdsByGroup.get(l.QuoteLineGroupId).add(l.Id);
            if (l.QuoteLineGroupId == segOneId) {
                segOneProducts.add(l.Product2Id);
            } else if (l.Product2 != null) {
                laterProductNames.put(l.Product2Id, l.Product2.Name);
            }
        }
        for (Id pid : laterProductNames.keySet()) {
            if (!segOneProducts.contains(pid)) {
                result.segmentOnlyProductsDropped.add(laterProductNames.get(pid));
            }
        }
        result.segmentOnlyProductsDropped.sort();

        // Delete later segments last-first, each with its lines (Revenue Cloud requires the lines in the request).
        for (Integer i = ramped.size() - 1; i >= 1; i--) {
            List<Id> lineIds = lineIdsByGroup.containsKey(ramped[i].Id) ? lineIdsByGroup.get(ramped[i].Id) : new List<Id>();
            throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', buildDeleteSegmentPayload(quoteId, ramped[i].Id, lineIds)));
            result.removedSegments++;
        }
        throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place', buildConvertToNonRampedPayload(quoteId, segOneId)));

        // Segment 1 lines keep the dates of the old ramp's first segment; reset them to the new first segment
        // so the clones get continuous dates (stale end dates make the second clone fail).
        List<SegmentInput> newSegments = parseSegments(segmentsJson);
        if (!newSegments.isEmpty()) {
            List<QuoteLineItem> segOneLines = [
                SELECT Id, SellingModelType FROM QuoteLineItem WHERE QuoteId = :quoteId AND QuoteLineGroupId = :segOneId
            ];
            if (!segOneLines.isEmpty()) {
                throwIfNotOk(RevConnectCallout.postRev('sales-transaction/actions/place',
                    buildLineDatesPayload(quoteId, segOneLines, newSegments[0].startDate, newSegments[0].endDate)));
            }
        }

        Set<Id> groupsBefore = new Map<Id, QuoteLineGroup>([SELECT Id FROM QuoteLineGroup WHERE QuoteId = :quoteId]).keySet();
        applyGroupRampInternal(quoteId, segmentsJson, additionalSegmentLinesJson, segOneId, true);
        result.oneTimeComponentsKeptInSegmentOne = lastRemovedOneTimeComponents;

        // Plain DML after all callouts: remove groups left empty by the rebuild (e.g. the old "One Time" group).
        deleteEmptyNonRampedGroups(quoteId, groupsBefore);
        return result;
    }

    private static void deleteEmptyNonRampedGroups(Id quoteId, Set<Id> candidateIds) {
        Set<Id> withLines = new Set<Id>();
        for (QuoteLineItem l : [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE QuoteId = :quoteId AND QuoteLineGroupId != NULL]) {
            withLines.add(l.QuoteLineGroupId);
        }
        Set<Id> containers = new Set<Id>();
        List<QuoteLineGroup> groups = [SELECT Id, IsRamped, ParentQuoteLineGroupId FROM QuoteLineGroup WHERE QuoteId = :quoteId];
        for (QuoteLineGroup g : groups) {
            if (g.ParentQuoteLineGroupId != null) {
                containers.add(g.ParentQuoteLineGroupId);
            }
        }
        List<QuoteLineGroup> toDelete = new List<QuoteLineGroup>();
        for (QuoteLineGroup g : groups) {
            if (candidateIds.contains(g.Id) && g.IsRamped != true && !withLines.contains(g.Id) && !containers.contains(g.Id)) {
                toDelete.add(g);
            }
        }
        if (!toDelete.isEmpty()) {
            Database.delete(toDelete, false);
        }
    }

    @TestVisible
    private static String buildLineDatesPayload(Id quoteId, List<QuoteLineItem> lines, String startDate, String endDate) {
        List<String> records = new List<String>{ quotePatchAnchor(String.valueOf(quoteId)) };
        for (QuoteLineItem l : lines) {
            String lid = String.valueOf(l.Id);
            String fields = '"StartDate": "' + startDate + '"';
            if (l.SellingModelType == 'OneTime') {
                fields += ', "EndDate": null';
            } else if (String.isNotBlank(endDate)) {
                fields += ', "EndDate": "' + endDate + '"';
            }
            records.add('{ "referenceId": "' + lid + '", "record": { "attributes": { "type": "QuoteLineItem", "method": "PATCH", "id": "'
                + lid + '" }, ' + fields + ' } }');
        }
        return '{"pricingPref": "Skip", "catalogRatesPref": "Skip", ' + buildConfigurationPrefJson()
            + ', "graph": {"graphId": "resetSegmentOneDates", "records": [' + String.join(records, ',') + ']}}';
    }
}