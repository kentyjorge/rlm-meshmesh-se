/**
 * Assembles Place Sales Transaction (PST) record graphs for a Quote or an Order header
 * (schema names come from RLM_SalesTransactionHeader.schemaFor).
 *
 * - forAddLines: plain "add products" graph. Header PATCH + (ramp) group PATCHes + one line POST
 *   per (line x segment). Client PBE/product/selling-model ids are untrusted and revalidated here once.
 * - forConfiguredTree: translates the Product Configurator's saved SalesTransaction tree (synthetic
 *   ref_ ids) into lines/attributes/relationships to be committed with configuration SKIP.
 *
 * Ramp rule: the target group must be IsRamped; siblings share its parent group (null parent = all ramped
 * groups on the header) ordered by StartDate. Scope all = the target plus later siblings. RampIdentifier and
 * SegmentIdentifier are never written; the platform stamps them under GroupRampActionEnum.AddProducts.
 *
 * Pure graph assembly: no DML, no PST call. Callers commit via RLM_PlaceSalesTransaction.
 */
public with sharing class RLM_SalesTransactionGraphBuilder {
    public class GraphException extends Exception {}

    public static final Integer MAX_EMITTED_LINES = 200;

    private static final Map<String, String> PRICING_TERM_TO_BILLING_FREQUENCY = new Map<String, String>{
        'Months' => 'Monthly',
        'Annual' => 'Annual',
        'Quarterly' => 'Quarterly',
        'Semi-Annual' => 'Semi-Annual'
    };

    /** One requested line: the PBE is authoritative; productId/productSellingModelId are tamper-checked claims. */
    public class LineRequest {
        public Id pbeId;
        public Id productId;
        public Id productSellingModelId;
        public Decimal quantity;
    }

    /** Where the lines go. groupId null = ungrouped; rampAddScopeToAll applies to ramped groups only. */
    public class GroupTarget {
        public Id groupId;
        public Boolean rampAddScopeToAll = false;
    }

    /** A group on the header (read once, USER_MODE). */
    public class GroupInfo {
        public Id id;
        public Id parentId;
        public Boolean isRamped;
        public Date startDate;
        public Date endDate;
    }

    public class Built {
        public List<RevSalesTrxn.RecordWithReferenceRequest> records = new List<RevSalesTrxn.RecordWithReferenceRequest>();
        public Boolean isRamp = false;
        public Integer lineCount = 0;
        public String graphName;
    }

    // ---------- plain add ----------

    public static Built forAddLines(RLM_SalesTransactionHeader header, List<LineRequest> lines, GroupTarget target) {
        if (lines == null || lines.isEmpty()) {
            throw new GraphException('Select at least one product to add.');
        }
        if (lines.size() > MAX_EMITTED_LINES) {
            throw new GraphException('Too many products in one add (max ' + MAX_EMITTED_LINES + ').');
        }
        Map<Integer, PricebookEntry> resolved = resolvePbes(header, lines);
        List<GroupInfo> segments = resolveSegments(header, target);
        Boolean ramp = !segments.isEmpty() && segments[0].isRamped == true;
        Integer perLine = segments.isEmpty() ? 1 : segments.size();
        if (lines.size() * perLine > MAX_EMITTED_LINES) {
            throw new GraphException('Too many lines for one add (max ' + MAX_EMITTED_LINES + ').');
        }

        Built b = new Built();
        b.isRamp = ramp;
        b.graphName = ramp ? 'CustomPlpRampAdd' : 'CustomPlpAdd';
        b.records.add(headerPatch(header));
        if (ramp) {
            for (Integer i = 0; i < segments.size(); i++) {
                b.records.add(RLM_PlaceSalesTransaction.patch(
                    'refGrp' + i, schemaType(header.schema.groupObject), segments[i].id, new Map<String, Object>()));
            }
        }
        Integer n = 0;
        for (Integer li = 0; li < lines.size(); li++) {
            PricebookEntry pbe = resolved.get(li);
            for (Integer s = 0; s < perLine; s++) {
                GroupInfo seg = segments.isEmpty() ? null : segments[s];
                b.records.add(RLM_PlaceSalesTransaction.post(
                    'refLine' + n, schemaType(header.schema.lineObject), lineFields(header, pbe, lines[li].quantity, seg)));
                n++;
            }
        }
        b.lineCount = n;
        return b;
    }

    // ---------- configured tree ----------

    public static Built forConfiguredTree(RLM_SalesTransactionHeader header, Map<String, Object> transactionContext, GroupTarget target) {
        if (transactionContext == null) {
            throw new GraphException('transactionContext is required.');
        }
        List<Object> sts = asList(transactionContext.get('SalesTransaction'));
        if (sts.isEmpty()) {
            throw new GraphException('No sales transaction was returned by the configurator.');
        }
        Map<String, Object> st = (Map<String, Object>) sts[0];
        Id ctxId = optionalId(st.get('id'));
        if (ctxId != null && ctxId != header.recordId) {
            throw new GraphException('The configured transaction does not match this ' + header.objectApiName.toLowerCase() + '.');
        }
        List<Object> items = asList(st.get('SalesTransactionItem'));
        if (items.isEmpty()) {
            throw new GraphException('The configured product has no lines to add.');
        }
        if (items.size() > MAX_EMITTED_LINES) {
            throw new GraphException('The configured tree is too large (max ' + MAX_EMITTED_LINES + ' lines).');
        }
        // v1 commits to the current segment only (scope forced off).
        GroupTarget single = new GroupTarget();
        single.groupId = (target == null) ? null : target.groupId;
        List<GroupInfo> segments = resolveSegments(header, single);
        GroupInfo grp = segments.isEmpty() ? null : segments[0];

        Built b = new Built();
        b.graphName = 'CustomPlpConfigured';
        b.records.add(headerPatch(header));

        Map<String, String> refByItemId = new Map<String, String>();
        Integer idx = 0;
        for (Object o : items) {
            String itemId = asString(((Map<String, Object>) o).get('id'));
            if (String.isNotBlank(itemId) && !refByItemId.containsKey(itemId)) {
                refByItemId.put(itemId, 'refLine' + idx);
                idx++;
            }
        }
        Integer attrIdx = 0;
        Integer relIdx = 0;
        for (Object o : items) {
            Map<String, Object> item = (Map<String, Object>) o;
            String lineRef = refByItemId.get(asString(item.get('id')));
            if (String.isBlank(lineRef)) {
                continue;
            }
            b.records.add(RLM_PlaceSalesTransaction.post(
                lineRef, schemaType(header.schema.lineObject), configuredLineFields(header, item, grp)));
            for (Object ao : asList(item.get('SalesTransactionItemAttribute'))) {
                b.records.add(RLM_PlaceSalesTransaction.post(
                    'refAttr' + attrIdx, schemaType(header.schema.attributeObject),
                    attributeFields(header, (Map<String, Object>) ao, lineRef)));
                attrIdx++;
            }
            for (Object ro : asList(item.get('SalesTrxnItemRelationship'))) {
                Map<String, Object> relFields = relationshipFields(header, (Map<String, Object>) ro, refByItemId);
                if (relFields != null) {
                    b.records.add(RLM_PlaceSalesTransaction.post('refRel' + relIdx, schemaType(header.schema.relationshipObject), relFields));
                    relIdx++;
                }
            }
        }
        b.lineCount = refByItemId.size();
        return b;
    }

    // ---------- reconfigured tree ----------

    /**
     * Diff the configurator's saved tree for an EXISTING bundle root against the persisted bundle:
     *  - tree item whose id is a persisted line of this bundle -> PATCH (Quantity) + attribute PATCH/POST
     *  - tree item with any other id (ref_...)                  -> POST line + attributes + relationships
     *  - persisted bundle line missing from the tree            -> DELETE its relationships, then the line
     * New lines land in the root line's group. Commit with configuration SKIP (tree is already expanded).
     */
    public static Built forReconfiguredTree(RLM_SalesTransactionHeader header, Map<String, Object> transactionContext, Id rootLineId) {
        if (transactionContext == null) {
            throw new GraphException('transactionContext is required.');
        }
        if (rootLineId == null) {
            throw new GraphException('The bundle line is required.');
        }
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        List<Object> sts = asList(transactionContext.get('SalesTransaction'));
        if (sts.isEmpty()) {
            throw new GraphException('No sales transaction was returned by the configurator.');
        }
        Map<String, Object> st = (Map<String, Object>) sts[0];
        Id ctxId = optionalId(st.get('id'));
        if (ctxId != null && ctxId != header.recordId) {
            throw new GraphException('The configured transaction does not match this ' + header.objectApiName.toLowerCase() + '.');
        }
        List<Object> items = asList(st.get('SalesTransactionItem'));
        if (items.isEmpty()) {
            throw new GraphException('The configured product has no lines.');
        }
        if (items.size() > MAX_EMITTED_LINES) {
            throw new GraphException('The configured tree is too large (max ' + MAX_EMITTED_LINES + ' lines).');
        }

        // Persisted bundle: root + descendants (walk Main -> Associated), plus each relationship row.
        Set<Id> bundleLineIds = new Set<Id>{ rootLineId };
        Map<Id, List<Id>> relIdsByAssociated = new Map<Id, List<Id>>();
        Map<Id, Integer> depthByLine = new Map<Id, Integer>{ rootLineId => 0 };
        Set<Id> frontier = new Set<Id>{ rootLineId };
        for (Integer depth = 1; depth <= 5 && !frontier.isEmpty(); depth++) {
            Set<Id> next = new Set<Id>();
            for (SObject rel : Database.query(
                'SELECT Id, ' + s.relAssociatedField + ' FROM ' + s.relationshipObject
                    + ' WHERE ' + s.relMainField + ' IN :frontier WITH USER_MODE'
            )) {
                Id assoc = (Id) rel.get(s.relAssociatedField);
                if (assoc == null) {
                    continue;
                }
                if (!relIdsByAssociated.containsKey(assoc)) {
                    relIdsByAssociated.put(assoc, new List<Id>());
                }
                relIdsByAssociated.get(assoc).add(rel.Id);
                if (bundleLineIds.add(assoc)) {
                    next.add(assoc);
                    depthByLine.put(assoc, depth);
                }
            }
            frontier = next;
        }
        Map<Id, SObject> persistedLines = new Map<Id, SObject>(Database.query(
            'SELECT Id, Quantity, ' + s.lineGroupField + ' FROM ' + s.lineObject
                + ' WHERE Id IN :bundleLineIds WITH USER_MODE'
        ));
        if (!persistedLines.containsKey(rootLineId)) {
            throw new GraphException('That bundle line is no longer on this ' + header.objectApiName.toLowerCase() + '.');
        }
        Map<Id, Map<String, SObject>> attrsByLine = new Map<Id, Map<String, SObject>>();
        Map<Id, SObject> attrsById = new Map<Id, SObject>();
        for (SObject a : Database.query(
            'SELECT Id, ' + s.attributeLineField + ', AttributeDefinitionId, AttributeValue, AttributePicklistValueId FROM '
                + s.attributeObject + ' WHERE ' + s.attributeLineField + ' IN :bundleLineIds WITH USER_MODE'
        )) {
            Id lid = (Id) a.get(s.attributeLineField);
            if (!attrsByLine.containsKey(lid)) {
                attrsByLine.put(lid, new Map<String, SObject>());
            }
            attrsByLine.get(lid).put(String.valueOf(a.get('AttributeDefinitionId')), a);
            attrsById.put(a.Id, a);
        }

        Id rootGroupId = (Id) persistedLines.get(rootLineId).get(s.lineGroupField);
        GroupInfo grp = null;
        if (rootGroupId != null) {
            GroupTarget t = new GroupTarget();
            t.groupId = rootGroupId;
            List<GroupInfo> segs = resolveSegments(header, t);
            grp = segs.isEmpty() ? null : segs[0];
        }

        Built b = new Built();
        b.graphName = 'WorkspaceReconfigure';
        b.records.add(headerPatch(header));

        // Item id -> value used in graph fields: persisted line id, or a token for a new line.
        Map<String, String> valueByItemId = new Map<String, String>();
        Map<String, String> newRefByItemId = new Map<String, String>();
        Set<Id> keptLineIds = new Set<Id>();
        Integer idx = 0;
        for (Object o : items) {
            String itemId = asString(((Map<String, Object>) o).get('id'));
            if (String.isBlank(itemId) || valueByItemId.containsKey(itemId)) {
                continue;
            }
            Id asId = optionalId(itemId);
            if (asId != null && persistedLines.containsKey(asId)) {
                valueByItemId.put(itemId, String.valueOf(asId));
                keptLineIds.add(asId);
            } else {
                String ref = 'refLine' + idx;
                idx++;
                newRefByItemId.put(itemId, ref);
                valueByItemId.put(itemId, RLM_PlaceSalesTransaction.referenceToken(ref));
            }
        }
        if (!keptLineIds.contains(rootLineId)) {
            // The tree must describe the bundle being reconfigured; never delete the root implicitly.
            throw new GraphException('The configurator did not return this bundle. Nothing was changed.');
        }

        Integer patchIdx = 0;
        Integer attrIdx = 0;
        Integer relIdx = 0;
        Integer changes = 0;
        for (Object o : items) {
            Map<String, Object> item = (Map<String, Object>) o;
            String itemId = asString(item.get('id'));
            if (String.isBlank(itemId)) {
                continue;
            }
            if (newRefByItemId.containsKey(itemId)) {
                String lineRef = newRefByItemId.get(itemId);
                b.records.add(RLM_PlaceSalesTransaction.post(
                    lineRef, schemaType(s.lineObject), configuredLineFields(header, item, grp)));
                changes++;
                for (Object ao : asList(item.get('SalesTransactionItemAttribute'))) {
                    b.records.add(RLM_PlaceSalesTransaction.post(
                        'refAttr' + attrIdx, schemaType(s.attributeObject),
                        attributeFields(header, (Map<String, Object>) ao, lineRef)));
                    attrIdx++;
                }
                for (Object ro : asList(item.get('SalesTrxnItemRelationship'))) {
                    Map<String, Object> relFields = resolvedRelationshipFields(header, (Map<String, Object>) ro, valueByItemId);
                    if (relFields != null) {
                        b.records.add(RLM_PlaceSalesTransaction.post('refRel' + relIdx, schemaType(s.relationshipObject), relFields));
                        relIdx++;
                    }
                }
                continue;
            }
            // Persisted line: update quantity when it changed.
            Id lineId = Id.valueOf(valueByItemId.get(itemId));
            SObject persisted = persistedLines.get(lineId);
            Decimal qty = asDecimal(item.get('Quantity'));
            Decimal current = (Decimal) persisted.get('Quantity');
            if (qty != null && qty > 0 && qty != current) {
                b.records.add(RLM_PlaceSalesTransaction.patch(
                    'refPatch' + patchIdx, schemaType(s.lineObject), lineId, new Map<String, Object>{ 'Quantity' => qty }));
                patchIdx++;
                changes++;
            }
            // Attributes on a persisted line: PATCH changed values, POST new ones.
            Map<String, SObject> existingAttrs = attrsByLine.containsKey(lineId)
                ? attrsByLine.get(lineId) : new Map<String, SObject>();
            for (Object ao : asList(item.get('SalesTransactionItemAttribute'))) {
                Map<String, Object> attr = (Map<String, Object>) ao;
                Id attrId = optionalId(attr.get('id'));
                SObject match = (attrId != null && attrsById.containsKey(attrId)) ? attrsById.get(attrId)
                    : existingAttrs.get(asString(attr.get('AttributeKey')));
                if (match == null) {
                    b.records.add(RLM_PlaceSalesTransaction.post(
                        'refAttr' + attrIdx, schemaType(s.attributeObject),
                        attributeFields(header, attr, null, lineId)));
                    attrIdx++;
                    changes++;
                    continue;
                }
                Map<String, Object> diff = new Map<String, Object>();
                if (attr.containsKey('AttributeValue')
                    && asString(attr.get('AttributeValue')) != asString(match.get('AttributeValue'))) {
                    diff.put('AttributeValue', attr.get('AttributeValue'));
                }
                if (attr.containsKey('AttributePicklistValue')
                    && optionalId(attr.get('AttributePicklistValue')) != (Id) match.get('AttributePicklistValueId')) {
                    diff.put('AttributePicklistValueId', attr.get('AttributePicklistValue'));
                }
                if (!diff.isEmpty()) {
                    b.records.add(RLM_PlaceSalesTransaction.patch(
                        'refAttrPatch' + attrIdx, schemaType(s.attributeObject), match.Id, diff));
                    attrIdx++;
                    changes++;
                }
            }
        }

        // Removed components: relationships first, then lines, deepest first.
        List<Id> removed = new List<Id>();
        for (Id lid : persistedLines.keySet()) {
            if (!keptLineIds.contains(lid)) {
                removed.add(lid);
            }
        }
        Integer delIdx = 0;
        for (Id lid : removed) {
            if (relIdsByAssociated.containsKey(lid)) {
                for (Id relId : relIdsByAssociated.get(lid)) {
                    b.records.add(RLM_PlaceSalesTransaction.del('refDelRel' + delIdx, schemaType(s.relationshipObject), relId));
                    delIdx++;
                }
            }
        }
        for (Integer depth = 5; depth >= 1; depth--) {
            for (Id lid : removed) {
                if (depthByLine.get(lid) == depth) {
                    b.records.add(RLM_PlaceSalesTransaction.del('refDelLine' + delIdx, schemaType(s.lineObject), lid));
                    delIdx++;
                    changes++;
                }
            }
        }
        b.lineCount = changes;
        return b;
    }

    /** Relationship fields where each end is either a persisted line id or a token for a new line. */
    private static Map<String, Object> resolvedRelationshipFields(
        RLM_SalesTransactionHeader header, Map<String, Object> rel, Map<String, String> valueByItemId
    ) {
        String mainVal = valueByItemId.get(asString(rel.get('MainItem')));
        String assocVal = valueByItemId.get(asString(rel.get('AssociatedItem')));
        if (mainVal == null || assocVal == null) {
            return null;
        }
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        Map<String, Object> f = new Map<String, Object>{ s.relMainField => mainVal, s.relAssociatedField => assocVal };
        String rootVal = valueByItemId.get(asString(rel.get('RootItem')));
        if (rootVal != null) { f.put(s.relRootField, rootVal); }
        Id runtimePrt = RLM_DiscoveryPbeService.translateRuntimeRelationshipTypeId(optionalId(rel.get('ProductRelationshipType')));
        if (runtimePrt != null) { f.put(s.relTypeField, runtimePrt); }
        putIfPresent(f, s.relComponentField, rel.get('ProductRelatedComponent'));
        putIfPresent(f, s.relPricingField, rel.get('AssociatedItemPricing'));
        return f;
    }

    // ---------- PBE resolution ----------

    /** Revalidate every requested line; returns the resolved PBE keyed by line index. */
    @TestVisible
    private static Map<Integer, PricebookEntry> resolvePbes(RLM_SalesTransactionHeader header, List<LineRequest> lines) {
        Set<Id> pbeIds = new Set<Id>();
        Set<Id> needFallback = new Set<Id>();
        for (LineRequest l : lines) {
            if (l.pbeId != null) {
                pbeIds.add(l.pbeId);
            } else if (l.productId != null) {
                needFallback.add(l.productId);
            } else {
                throw new GraphException('Each line requires a pbeId or productId.');
            }
        }
        Map<Id, PricebookEntry> valid = RLM_DiscoveryPbeService.queryValidPbes(pbeIds, header.pricebook2Id);
        Map<Id, PricebookEntry> fallback = needFallback.isEmpty()
            ? new Map<Id, PricebookEntry>()
            : RLM_DiscoveryPbeService.preferredPbeByProduct(needFallback, header.pricebook2Id);
        Map<Integer, PricebookEntry> out = new Map<Integer, PricebookEntry>();
        for (Integer i = 0; i < lines.size(); i++) {
            LineRequest l = lines[i];
            PricebookEntry pbe;
            if (l.pbeId != null) {
                pbe = valid.get(l.pbeId);
                if (pbe == null) {
                    throw new GraphException('Price book entry ' + l.pbeId + ' is not valid for this price book.');
                }
                if (l.productId != null && l.productId != pbe.Product2Id) {
                    throw new GraphException('Product does not match the selected price book entry.');
                }
                if (l.productSellingModelId != null && l.productSellingModelId != pbe.ProductSellingModelId) {
                    throw new GraphException('Selling model does not match the selected price book entry.');
                }
            } else {
                pbe = fallback.get(l.productId);
                if (pbe == null) {
                    throw new GraphException('No active price book entry for product ' + l.productId + ' on this price book.');
                }
            }
            out.put(i, pbe);
        }
        return out;
    }

    // ---------- groups / ramp segments ----------

    /** Segments to add into: empty (ungrouped), [group] (plain group or ramp target only), or the ramp scope. */
    @TestVisible
    private static List<GroupInfo> resolveSegments(RLM_SalesTransactionHeader header, GroupTarget target) {
        List<GroupInfo> out = new List<GroupInfo>();
        if (target == null || target.groupId == null) {
            return out;
        }
        List<GroupInfo> all = loadGroups(header);
        GroupInfo chosen = null;
        for (GroupInfo g : all) {
            if (g.id == target.groupId) {
                chosen = g;
            }
        }
        if (chosen == null) {
            throw new GraphException('Group ' + target.groupId + ' does not belong to this ' + header.objectApiName.toLowerCase() + '.');
        }
        return segmentsFor(chosen, all, target.rampAddScopeToAll == true);
    }

    @TestVisible
    private static List<GroupInfo> segmentsFor(GroupInfo chosen, List<GroupInfo> all, Boolean scopeAll) {
        List<GroupInfo> out = new List<GroupInfo>();
        if (chosen.isRamped != true || !scopeAll) {
            out.add(chosen);
            return out;
        }
        List<GroupInfo> siblings = new List<GroupInfo>();
        for (GroupInfo g : all) {
            if (g.isRamped == true && (chosen.parentId == null || g.parentId == chosen.parentId)) {
                siblings.add(g);
            }
        }
        // `all` is already StartDate-ordered; keep the target and everything after it.
        Boolean seen = false;
        for (GroupInfo g : siblings) {
            if (g.id == chosen.id) {
                seen = true;
            }
            if (seen) {
                out.add(g);
            }
        }
        return out;
    }

    private static List<GroupInfo> loadGroups(RLM_SalesTransactionHeader header) {
        Id hid = header.recordId;
        String soql = 'SELECT Id, IsRamped, StartDate, EndDate, ' + header.schema.groupParentField
            + ' FROM ' + header.schema.groupObject
            + ' WHERE ' + header.schema.lineHeaderField + ' = :hid WITH USER_MODE ORDER BY StartDate NULLS LAST, Id';
        List<GroupInfo> out = new List<GroupInfo>();
        for (SObject g : Database.query(soql)) {
            GroupInfo gi = new GroupInfo();
            gi.id = g.Id;
            gi.parentId = (Id) g.get(header.schema.groupParentField);
            gi.isRamped = (Boolean) g.get('IsRamped');
            gi.startDate = (Date) g.get('StartDate');
            gi.endDate = (Date) g.get('EndDate');
            out.add(gi);
        }
        return out;
    }

    // ---------- field maps ----------

    private static RevSalesTrxn.RecordWithReferenceRequest headerPatch(RLM_SalesTransactionHeader header) {
        Map<String, Object> f = new Map<String, Object>();
        if (header.pricebookDefaulted == true && header.pricebook2Id != null) {
            f.put('Pricebook2Id', header.pricebook2Id);
        }
        return RLM_PlaceSalesTransaction.patch('refHeader', schemaType(header.objectApiName), header.recordId, f);
    }

    /** Selling-model-aware line fields: TermDefined start/end/boundary/billing, Evergreen start/boundary/billing, OneTime none. */
    @TestVisible
    private static Map<String, Object> lineFields(RLM_SalesTransactionHeader header, PricebookEntry pbe, Decimal quantity, GroupInfo grp) {
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        Map<String, Object> f = new Map<String, Object>{
            s.lineHeaderField => String.valueOf(header.recordId),
            'Product2Id' => pbe.Product2Id,
            'PricebookEntryId' => pbe.Id,
            'Quantity' => (quantity != null && quantity > 0) ? quantity : 1,
            'UnitPrice' => (pbe.UnitPrice != null) ? pbe.UnitPrice : 0
        };
        if (grp != null) {
            f.put(s.lineGroupField, String.valueOf(grp.id));
        }
        String type = (pbe.ProductSellingModel != null) ? String.valueOf(pbe.ProductSellingModel.SellingModelType) : null;
        String unit = (pbe.ProductSellingModel != null) ? String.valueOf(pbe.ProductSellingModel.PricingTermUnit) : null;
        String billing = (unit != null && PRICING_TERM_TO_BILLING_FREQUENCY.containsKey(unit))
            ? PRICING_TERM_TO_BILLING_FREQUENCY.get(unit) : null;
        Date start = (grp != null && grp.startDate != null) ? grp.startDate
            : (header.defaultStartDate != null ? header.defaultStartDate : Date.today());
        if ('TermDefined'.equals(type) && billing != null) {
            Date endDate = (grp != null && grp.endDate != null) ? grp.endDate : termEnd(start, pbe);
            f.put(s.lineStartField, dateValue(header, start));
            f.put('EndDate', dateValue(header, endDate));
            f.put('PeriodBoundary', 'Anniversary');
            f.put(s.lineBillingFrequencyField, billing);
        } else if ('Evergreen'.equals(type) && billing != null) {
            f.put(s.lineStartField, dateValue(header, start));
            f.put('PeriodBoundary', 'Anniversary');
            f.put(s.lineBillingFrequencyField, billing);
        }
        return f;
    }

    /** Start + the selling model's term (PricingTerm x PricingTermUnit); +1 year when the term is unknown. */
    @TestVisible
    private static Date termEnd(Date start, PricebookEntry pbe) {
        ProductSellingModel psm = pbe.ProductSellingModel;
        Integer term = (psm != null && psm.PricingTerm != null) ? Integer.valueOf(psm.PricingTerm) : null;
        String unit = (psm != null) ? String.valueOf(psm.PricingTermUnit) : null;
        if (term == null || term < 1 || unit == null) {
            return start.addYears(1);
        }
        if ('Annual'.equals(unit)) { return start.addYears(term); }
        if ('Months'.equals(unit)) { return start.addMonths(term); }
        if ('Quarterly'.equals(unit)) { return start.addMonths(3 * term); }
        if ('Semi-Annual'.equals(unit)) { return start.addMonths(6 * term); }
        if ('Days'.equals(unit)) { return start.addDays(term); }
        return start.addYears(1);
    }

    private static Map<String, Object> configuredLineFields(RLM_SalesTransactionHeader header, Map<String, Object> item, GroupInfo grp) {
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        Map<String, Object> f = new Map<String, Object>{ s.lineHeaderField => String.valueOf(header.recordId) };
        putIfPresent(f, 'Product2Id', item.get('Product'));
        putIfPresent(f, 'PricebookEntryId', item.get('PricebookEntry'));
        Decimal qty = asDecimal(item.get('Quantity'));
        f.put('Quantity', (qty != null && qty > 0) ? qty : 1);
        putIfPresent(f, 'UnitPrice', item.get('UnitPrice'));
        if (grp != null) {
            f.put(s.lineGroupField, String.valueOf(grp.id));
        }
        String type = asString(item.get('SellingModelType'));
        if ('TermDefined'.equals(type) || 'Evergreen'.equals(type)) {
            Date fallbackStart = (grp != null && grp.startDate != null) ? grp.startDate
                : (header.defaultStartDate != null ? header.defaultStartDate : Date.today());
            Object start = item.get('StartDate') != null ? item.get('StartDate') : item.get('ServiceDate');
            f.put(s.lineStartField, start != null ? passDate(header, start) : dateValue(header, fallbackStart));
            putIfPresent(f, s.lineBillingFrequencyField, item.get('BillingFrequency'));
            String boundary = asString(item.get('PeriodBoundary'));
            f.put('PeriodBoundary', String.isNotBlank(boundary) ? boundary : 'Anniversary');
            if ('TermDefined'.equals(type)) {
                Object endObj = item.get('EndDate');
                Date fallbackEnd = (grp != null && grp.endDate != null) ? grp.endDate : fallbackStart.addYears(1);
                f.put('EndDate', endObj != null ? passDate(header, endObj) : dateValue(header, fallbackEnd));
                putIfPresent(f, 'SubscriptionTerm', item.get('SubscriptionTerm'));
            }
        }
        return f;
    }

    private static Map<String, Object> attributeFields(RLM_SalesTransactionHeader header, Map<String, Object> attr, String lineRef) {
        Map<String, Object> f = new Map<String, Object>{
            header.schema.attributeLineField => RLM_PlaceSalesTransaction.referenceToken(lineRef)
        };
        putIfPresent(f, 'AttributeDefinitionId', attr.get('AttributeKey'));
        putIfPresent(f, 'AttributePicklistValueId', attr.get('AttributePicklistValue'));
        putIfPresent(f, 'AttributeValue', attr.get('AttributeValue'));
        return f;
    }

    /** Attribute POST for a persisted line (real id instead of a graph token). */
    private static Map<String, Object> attributeFields(RLM_SalesTransactionHeader header, Map<String, Object> attr, String lineRef, Id lineId) {
        Map<String, Object> f = attributeFields(header, attr, lineRef == null ? 'unused' : lineRef);
        if (lineId != null) {
            f.put(header.schema.attributeLineField, String.valueOf(lineId));
        }
        return f;
    }

    private static Map<String, Object> relationshipFields(RLM_SalesTransactionHeader header, Map<String, Object> rel, Map<String, String> refByItemId) {
        String mainRef = graphRefFor(rel.get('MainItem'), refByItemId);
        String assocRef = graphRefFor(rel.get('AssociatedItem'), refByItemId);
        String rootRef = graphRefFor(rel.get('RootItem'), refByItemId);
        if (mainRef == null && assocRef == null) {
            return null;
        }
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        Map<String, Object> f = new Map<String, Object>();
        if (mainRef != null) { f.put(s.relMainField, mainRef); }
        if (assocRef != null) { f.put(s.relAssociatedField, assocRef); }
        if (rootRef != null) { f.put(s.relRootField, rootRef); }
        Id runtimePrt = RLM_DiscoveryPbeService.translateRuntimeRelationshipTypeId(optionalId(rel.get('ProductRelationshipType')));
        if (runtimePrt != null) { f.put(s.relTypeField, runtimePrt); }
        putIfPresent(f, s.relComponentField, rel.get('ProductRelatedComponent'));
        putIfPresent(f, s.relPricingField, rel.get('AssociatedItemPricing'));
        return f;
    }

    private static String graphRefFor(Object rawItemId, Map<String, String> refByItemId) {
        String itemId = asString(rawItemId);
        if (String.isBlank(itemId)) {
            return null;
        }
        String ref = refByItemId.get(itemId);
        return (ref != null) ? RLM_PlaceSalesTransaction.referenceToken(ref) : null;
    }

    // ---------- helpers ----------

    /** Quote dates ride as midnight-UTC timestamps (proven on QuoteLineItem); Order dates are plain Date strings. */
    private static String dateValue(RLM_SalesTransactionHeader header, Date d) {
        String ymd = DateTime.newInstanceGmt(d, Time.newInstance(0, 0, 0, 0)).formatGmt('yyyy-MM-dd');
        return 'Order'.equals(header.objectApiName) ? ymd : ymd + 'T00:00:00.000Z';
    }

    /** Pass a configurator-supplied date through, trimming to a plain date for Order. */
    private static String passDate(RLM_SalesTransactionHeader header, Object raw) {
        String v = String.valueOf(raw);
        return ('Order'.equals(header.objectApiName) && v.length() > 10) ? v.substring(0, 10) : v;
    }

    private static Schema.SObjectType schemaType(String apiName) {
        Schema.SObjectType t = Schema.getGlobalDescribe().get(apiName);
        if (t == null) {
            throw new GraphException('Unknown object ' + apiName + '.');
        }
        return t;
    }

    private static void putIfPresent(Map<String, Object> target, String key, Object value) {
        if (value != null && String.isNotBlank(String.valueOf(value))) {
            target.put(key, value);
        }
    }

    private static List<Object> asList(Object o) {
        return (o instanceof List<Object>) ? (List<Object>) o : new List<Object>();
    }

    private static String asString(Object o) {
        return (o == null) ? null : String.valueOf(o);
    }

    private static Id optionalId(Object raw) {
        if (raw == null || String.isBlank(String.valueOf(raw))) {
            return null;
        }
        try {
            return Id.valueOf(String.valueOf(raw).trim());
        } catch (Exception e) {
            return null;
        }
    }

    private static Decimal asDecimal(Object o) {
        if (o == null) { return null; }
        try {
            if (o instanceof Decimal) { return (Decimal) o; }
            if (o instanceof Integer) { return (Decimal) ((Integer) o); }
            if (o instanceof Long) { return (Decimal) ((Long) o); }
            if (o instanceof Double) { return Decimal.valueOf((Double) o); }
            return Decimal.valueOf(String.valueOf(o));
        } catch (Exception e) {
            return null;
        }
    }
}