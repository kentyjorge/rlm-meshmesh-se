/**
 * Replay: on amendment / renewal quotes, rebuild the customer's original groups from
 * Asset_Group__c and place each line back into the group its source asset belongs to.
 * Net-new lines go to a "New This Amendment" / "New This Renewal" group.
 *
 * Rules
 *  - Only lines with no QuoteLineGroupId are touched (never overrides RLM ramp groups or user choices).
 *  - Ramp-schedule lines (RampIdentifier set) are left for Revenue Cloud. SegmentType is NOT a ramp
 *    signal: Revenue Cloud defaults it to 'Yearly' on ordinary lines.
 *  - The default group is only used once the quote uses rebuilt groups, because a grouped quote
 *    needs every line in a group; ungrouped quotes stay ungrouped.
 *  - Groups are matched on Group_Key__c, so re-running never duplicates a group.
 */
public without sharing class AssetGroupReplayService implements Queueable {

    private static final Set<String> ASSET_ACTION_TYPES = new Set<String>{ 'Amend', 'Renew', 'No Change', 'Cancel' };
    @TestVisible private static Boolean forceSync = false;

    private final Set<Id> quoteIds;
    public AssetGroupReplayService(Set<Id> quoteIds) { this.quoteIds = quoteIds; }
    public void execute(QueueableContext ctx) { replayEachSafely(quoteIds); }

    /** After-insert trigger entry point: queue a replay for quotes that received ungrouped lines. */
    public static void onLinesInserted(List<QuoteLineItem> lines) {
        Set<Id> ids = new Set<Id>();
        for (QuoteLineItem l : lines) {
            if (l.QuoteLineGroupId == null && l.QuoteId != null) { ids.add(l.QuoteId); }
        }
        if (ids.isEmpty()) { return; }
        if (forceSync || System.isQueueable() || System.isBatch() || System.isFuture()
                || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            replayEachSafely(ids);
        } else {
            System.enqueueJob(new AssetGroupReplayService(ids));
        }
    }

    @InvocableMethod(label='Rebuild Asset Groups on Quote'
                     description='Recreates the original quote line groups on an amendment or renewal quote and places its lines in them.'
                     category='Asset Groups')
    public static List<Integer> replayFromFlow(List<Id> quoteIdList) {
        Integer n = replayEachSafely(new Set<Id>(quoteIdList));
        List<Integer> out = new List<Integer>();
        for (Id i : quoteIdList) { out.add(n); }
        return out;
    }

    /** Returns the number of lines placed into a group. */
    public static Integer replay(Set<Id> ids) {
        if (ids == null || ids.isEmpty()) { return 0; }
        // Serialise concurrent replays for the same quote (lines can arrive in several batches).
        Map<Id, Quote> quotes = new Map<Id, Quote>(
            [SELECT Id, OriginalActionType FROM Quote WHERE Id IN :ids FOR UPDATE]);
        if (quotes.isEmpty()) { return 0; }

        List<QuoteLineItem> lines = [
            SELECT Id, QuoteId, QuoteLineGroupId, RampIdentifier,
                   QuoteActionId, QuoteAction.Type, QuoteAction.SourceAssetId
            FROM QuoteLineItem WHERE QuoteId IN :quotes.keySet()];

        // Which quotes are amendments / renewals?
        Set<Id> lifecycleQuotes = new Set<Id>();
        Set<Id> renewalQuotes = new Set<Id>();
        for (Quote q : quotes.values()) {
            if (q.OriginalActionType == 'Amend' || q.OriginalActionType == 'Renew') { lifecycleQuotes.add(q.Id); }
            if (q.OriginalActionType == 'Renew') { renewalQuotes.add(q.Id); }
        }
        Set<Id> assetIds = new Set<Id>();
        for (QuoteLineItem l : lines) {
            if (l.QuoteActionId != null && l.QuoteAction.SourceAssetId != null
                    && ASSET_ACTION_TYPES.contains(l.QuoteAction.Type)) {
                lifecycleQuotes.add(l.QuoteId);
                assetIds.add(l.QuoteAction.SourceAssetId);
                if (l.QuoteAction.Type == 'Renew' && quotes.get(l.QuoteId).OriginalActionType == null) {
                    renewalQuotes.add(l.QuoteId);
                }
            }
        }
        if (lifecycleQuotes.isEmpty()) { return 0; }

        // Asset -> Asset Group (with up to three ancestor levels for nested groups).
        Map<Id, Id> agByAsset = new Map<Id, Id>();
        Map<Id, Asset_Group__c> ags = new Map<Id, Asset_Group__c>();
        if (!assetIds.isEmpty()) {
            Set<Id> agIds = new Set<Id>();
            for (Asset a : [SELECT Id, Asset_Group__c FROM Asset WHERE Id IN :assetIds AND Asset_Group__c != null]) {
                agByAsset.put(a.Id, a.Asset_Group__c);
                agIds.add(a.Asset_Group__c);
            }
            for (Integer level = 0; level < 4 && !agIds.isEmpty(); level++) {
                Set<Id> next = new Set<Id>();
                for (Asset_Group__c g : [
                        SELECT Id, Name, Group_Key__c, Description__c, Sort_Order__c, Group_Type__c, Discount__c,
                               Discount_Amount__c, Unit_Price_Uplift__c, Start_Date__c, End_Date__c,
                               Parent_Asset_Group__c, Is_Default_New_Lines_Group__c
                        FROM Asset_Group__c WHERE Id IN :agIds]) {
                    ags.put(g.Id, g);
                    if (g.Parent_Asset_Group__c != null && !ags.containsKey(g.Parent_Asset_Group__c)) {
                        next.add(g.Parent_Asset_Group__c);
                    }
                }
                agIds = next;
            }
        }

        // Existing groups on each quote, by key.
        Map<Id, Map<String, QuoteLineGroup>> qlgByQuote = new Map<Id, Map<String, QuoteLineGroup>>();
        for (Id qid : lifecycleQuotes) { qlgByQuote.put(qid, new Map<String, QuoteLineGroup>()); }
        for (QuoteLineGroup g : [SELECT Id, QuoteId, Group_Key__c, SortOrder FROM QuoteLineGroup
                                 WHERE QuoteId IN :lifecycleQuotes AND Group_Key__c != null]) {
            qlgByQuote.get(g.QuoteId).put(g.Group_Key__c, g);
        }

        // Asset groups each quote needs, including ancestors.
        Map<Id, Set<Id>> neededByQuote = new Map<Id, Set<Id>>();
        for (QuoteLineItem l : lines) {
            if (!lifecycleQuotes.contains(l.QuoteId) || l.QuoteActionId == null || l.QuoteLineGroupId != null
                    || String.isNotBlank(l.RampIdentifier)) { continue; }
            Id agId = agByAsset.get(l.QuoteAction.SourceAssetId);
            Integer guard = 0;
            while (agId != null && ags.containsKey(agId) && guard++ < 5) {
                if (!neededByQuote.containsKey(l.QuoteId)) { neededByQuote.put(l.QuoteId, new Set<Id>()); }
                neededByQuote.get(l.QuoteId).add(agId);
                agId = ags.get(agId).Parent_Asset_Group__c;
            }
        }

        // Create missing groups, shallowest level first so parents exist before children.
        for (Integer depth = 0; depth < 5; depth++) {
            List<QuoteLineGroup> toInsert = new List<QuoteLineGroup>();
            for (Id qid : neededByQuote.keySet()) {
                Map<String, QuoteLineGroup> existing = qlgByQuote.get(qid);
                for (Id agId : neededByQuote.get(qid)) {
                    Asset_Group__c ag = ags.get(agId);
                    if (depthOf(ag, ags) != depth || existing.containsKey(ag.Group_Key__c)) { continue; }
                    QuoteLineGroup g = new QuoteLineGroup(
                        QuoteId = qid, Name = ag.Name, Group_Key__c = ag.Group_Key__c,
                        Description = ag.Description__c,
                        SortOrder = ag.Sort_Order__c == null ? null : ag.Sort_Order__c.intValue(),
                        Discount = ag.Discount__c, DiscountAmount = ag.Discount_Amount__c,
                        UnitPriceUplift = ag.Unit_Price_Uplift__c,
                        StartDate = ag.Start_Date__c, EndDate = ag.End_Date__c);
                    g.Type = quoteGroupType(ag.Group_Type__c);
                    if (ag.Parent_Asset_Group__c != null) {
                        QuoteLineGroup parent = existing.get(ags.get(ag.Parent_Asset_Group__c).Group_Key__c);
                        if (parent != null) { g.ParentQuoteLineGroupId = parent.Id; }
                    }
                    toInsert.add(g);
                }
            }
            if (toInsert.isEmpty()) { continue; }
            List<Database.SaveResult> srs = Database.insert(toInsert, false);
            for (Integer i = 0; i < srs.size(); i++) {
                QuoteLineGroup g = toInsert[i];
                if (srs[i].isSuccess()) {
                    qlgByQuote.get(g.QuoteId).put(g.Group_Key__c, g);
                } else {
                    // Lines for this group fall through to the default group below.
                    System.debug(LoggingLevel.ERROR, 'Asset Group replay: could not create group "' + g.Name
                        + '" on quote ' + g.QuoteId + ': ' + srs[i].getErrors()[0].getMessage());
                }
            }
        }

        // Which quotes now use rebuilt groups (needed before the default group may be used)?
        Set<String> agKeys = new Set<String>();
        for (Asset_Group__c ag : ags.values()) { agKeys.add(ag.Group_Key__c); }
        Set<String> existingKeys = new Set<String>();
        for (Map<String, QuoteLineGroup> m : qlgByQuote.values()) { existingKeys.addAll(m.keySet()); }
        for (Asset_Group__c ag : [SELECT Group_Key__c FROM Asset_Group__c WHERE Group_Key__c IN :existingKeys]) {
            agKeys.add(ag.Group_Key__c);
        }

        // Place lines.
        List<QuoteLineItem> updates = new List<QuoteLineItem>();
        List<QuoteLineItem> needDefault = new List<QuoteLineItem>();
        for (QuoteLineItem l : lines) {
            if (!lifecycleQuotes.contains(l.QuoteId) || l.QuoteLineGroupId != null) { continue; }
            if (String.isNotBlank(l.RampIdentifier)) { continue; }  // ramp schedules belong to Revenue Cloud
            Id agId = l.QuoteActionId == null ? null : agByAsset.get(l.QuoteAction.SourceAssetId);
            QuoteLineGroup target = agId == null ? null : qlgByQuote.get(l.QuoteId).get(ags.get(agId).Group_Key__c);
            if (target != null) {
                updates.add(new QuoteLineItem(Id = l.Id, QuoteLineGroupId = target.Id));
            } else {
                needDefault.add(l);
            }
        }

        // Default group for net-new / ungrouped lines, only on quotes that use rebuilt groups.
        Map<Id, QuoteLineGroup> defaultByQuote = new Map<Id, QuoteLineGroup>();
        List<QuoteLineGroup> newDefaults = new List<QuoteLineGroup>();
        for (QuoteLineItem l : needDefault) {
            if (defaultByQuote.containsKey(l.QuoteId)) { continue; }
            Map<String, QuoteLineGroup> existing = qlgByQuote.get(l.QuoteId);
            Boolean usesRebuilt = false;
            QuoteLineGroup def = null;
            Integer maxSort = 0;
            for (String k : existing.keySet()) {
                if (agKeys.contains(k)) { usesRebuilt = true; }
                if (k.startsWith(AssetGroupKeys.DEFAULT_PREFIX)) { def = existing.get(k); }
                Integer so = existing.get(k).SortOrder;
                if (so != null && so > maxSort) { maxSort = so; }
            }
            if (!usesRebuilt) { continue; }
            if (def == null) {
                def = new QuoteLineGroup(QuoteId = l.QuoteId, SortOrder = maxSort + 1,
                    Group_Key__c = AssetGroupKeys.DEFAULT_PREFIX + l.QuoteId, Type = STANDARD_QUOTE_GROUP_TYPE,
                    Name = renewalQuotes.contains(l.QuoteId) ? 'New This Renewal' : 'New This Amendment',
                    Description = 'Products added on this ' +
                        (renewalQuotes.contains(l.QuoteId) ? 'renewal' : 'amendment') + '.');
                newDefaults.add(def);
            }
            defaultByQuote.put(l.QuoteId, def);
        }
        if (!newDefaults.isEmpty()) {
            List<Database.SaveResult> srs = Database.insert(newDefaults, false);
            for (Integer i = 0; i < srs.size(); i++) {
                if (!srs[i].isSuccess()) {
                    System.debug(LoggingLevel.ERROR, 'Asset Group replay: could not create default group on quote '
                        + newDefaults[i].QuoteId + ': ' + srs[i].getErrors()[0].getMessage());
                }
            }
        }
        for (QuoteLineItem l : needDefault) {
            QuoteLineGroup def = defaultByQuote.get(l.QuoteId);
            if (def != null && def.Id != null) { updates.add(new QuoteLineItem(Id = l.Id, QuoteLineGroupId = def.Id)); }
        }

        if (!updates.isEmpty()) { update updates; }
        return updates.size();
    }

    /** Runs the replay one quote at a time so a failure on one quote never blocks the others. */
    public static Integer replayEachSafely(Set<Id> ids) {
        Integer placed = 0;
        if (ids == null) { return placed; }
        for (Id qid : ids) {
            Savepoint sp = Database.setSavepoint();
            try {
                placed += replay(new Set<Id>{ qid });
            } catch (Exception e) {
                Database.rollback(sp);
                System.debug(LoggingLevel.ERROR, 'Asset Group replay failed for quote ' + qid + ': ' + e.getMessage());
            }
        }
        return placed;
    }

    public static final String STANDARD_QUOTE_GROUP_TYPE = 'CPQQuoteGroup';
    private static Set<String> validQuoteGroupTypes;

    /**
     * Quote and order groups use different values in their restricted Type picklists
     * (CPQQuoteGroup vs CPQOrderGroup). Translate order-side values and fall back to the
     * standard quote group type for anything the QuoteLineGroup picklist doesn't accept.
     */
    @TestVisible
    private static String quoteGroupType(String assetGroupType) {
        if (validQuoteGroupTypes == null) {
            validQuoteGroupTypes = new Set<String>();
            for (Schema.PicklistEntry pe : QuoteLineGroup.Type.getDescribe().getPicklistValues()) {
                if (pe.isActive()) { validQuoteGroupTypes.add(pe.getValue()); }
            }
        }
        if (assetGroupType == 'CPQOrderGroup') { return STANDARD_QUOTE_GROUP_TYPE; }
        if (String.isNotBlank(assetGroupType) && validQuoteGroupTypes.contains(assetGroupType)) { return assetGroupType; }
        return STANDARD_QUOTE_GROUP_TYPE;
    }

    private static Integer depthOf(Asset_Group__c ag, Map<Id, Asset_Group__c> ags) {
        Integer d = 0;
        Id p = ag.Parent_Asset_Group__c;
        while (p != null && ags.containsKey(p) && d < 5) { d++; p = ags.get(p).Parent_Asset_Group__c; }
        return d;
    }
}