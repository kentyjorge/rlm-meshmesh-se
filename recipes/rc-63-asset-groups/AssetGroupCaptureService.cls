/**
 * Capture: after an order is assetized, mirror its commercial OrderItemGroups into
 * Asset_Group__c (upserted on Group_Key__c) and stamp each resulting Asset.
 *
 * Ramp-segment groups (IsRamped) and their ramp-schedule containers are skipped:
 * Revenue Cloud regenerates those itself on amendment.
 *
 * Idempotent - safe to run any number of times for the same order.
 */
public without sharing class AssetGroupCaptureService {

    public class CaptureResult {
        public Integer groupsUpserted = 0;
        public Integer assetsStamped = 0;
    }

    @InvocableMethod(label='Capture Asset Groups for Orders'
                     description='Mirrors order item groups onto Asset Groups and stamps the assets created from the order.'
                     category='Asset Groups')
    public static void captureFromFlow(List<String> orderIds) {
        Set<Id> ids = new Set<Id>();
        for (String s : orderIds) {
            if (String.isNotBlank(s)) { ids.add(Id.valueOf(s)); }
        }
        capture(ids);
    }

    public static CaptureResult capture(Set<Id> orderIds) {
        CaptureResult res = new CaptureResult();
        if (orderIds == null || orderIds.isEmpty()) { return res; }

        Map<Id, Order> orders = new Map<Id, Order>(
            [SELECT Id, AccountId, ContractId FROM Order WHERE Id IN :orderIds]);

        Map<Id, OrderItemGroup> oigs = new Map<Id, OrderItemGroup>([
            SELECT Id, OrderId, Name, Description, SortOrder, Type, Discount, DiscountAmount,
                   UnitPriceUplift, StartDate, EndDate, IsRamped, ParentOrderItemGroupId, Group_Key__c
            FROM OrderItemGroup WHERE OrderId IN :orderIds]);

        List<OrderItem> items = [
            SELECT Id, OrderId, OrderItemGroupId, ParentOrderItemId,
                   QuoteLineItem.QuoteLineGroupId, QuoteLineItem.QuoteLineGroup.Group_Key__c, QuoteLineItem.QuoteLineGroup.Type
            FROM OrderItem WHERE OrderId IN :orderIds];

        // 1. Ramp exclusion: ramped groups plus any container that holds a ramped child.
        Set<Id> rampIds = new Set<Id>();
        for (OrderItemGroup g : oigs.values()) {
            if (g.IsRamped) {
                rampIds.add(g.Id);
                if (g.ParentOrderItemGroupId != null) { rampIds.add(g.ParentOrderItemGroupId); }
            }
        }

        // 2. Resolve a key per order group: its own key, else the source quote group's key,
        //    else the source quote group Id, else a key derived from the order group Id.
        Map<Id, String> keyByOig = new Map<Id, String>();
        Map<Id, String> quoteTypeByOig = new Map<Id, String>();
        for (OrderItem oi : items) {
            Id gid = oi.OrderItemGroupId;
            if (gid != null && oi.QuoteLineItemId != null && oi.QuoteLineItem.QuoteLineGroupId != null
                    && String.isNotBlank(oi.QuoteLineItem.QuoteLineGroup.Type)) {
                quoteTypeByOig.put(gid, oi.QuoteLineItem.QuoteLineGroup.Type);
            }
            if (gid == null || keyByOig.containsKey(gid) || !oigs.containsKey(gid)) { continue; }
            if (String.isNotBlank(oigs.get(gid).Group_Key__c)) {
                keyByOig.put(gid, oigs.get(gid).Group_Key__c);
            } else if (oi.QuoteLineItemId != null && oi.QuoteLineItem.QuoteLineGroupId != null) {
                String qk = oi.QuoteLineItem.QuoteLineGroup.Group_Key__c;
                keyByOig.put(gid, String.isNotBlank(qk) ? qk : 'QLG-' + oi.QuoteLineItem.QuoteLineGroupId);
            }
        }
        for (OrderItemGroup g : oigs.values()) {
            if (!keyByOig.containsKey(g.Id)) {
                keyByOig.put(g.Id, String.isNotBlank(g.Group_Key__c) ? g.Group_Key__c : 'OIG-' + g.Id);
            }
        }

        // 3. Upsert Asset Groups (non-ramp only).
        Map<String, Asset_Group__c> agByKey = new Map<String, Asset_Group__c>();
        List<OrderItemGroup> oigKeyUpdates = new List<OrderItemGroup>();
        for (OrderItemGroup g : oigs.values()) {
            if (rampIds.contains(g.Id)) { continue; }
            String key = keyByOig.get(g.Id);
            Order o = orders.get(g.OrderId);
            agByKey.put(key, new Asset_Group__c(
                Name = g.Name.left(80),
                Group_Key__c = key,
                Account__c = o?.AccountId,
                Contract__c = o?.ContractId,
                Source_Order__c = g.OrderId,
                Source_Order_Item_Group_Id__c = g.Id,
                Description__c = g.Description,
                Sort_Order__c = g.SortOrder,
                Group_Type__c = quoteTypeByOig.containsKey(g.Id) ? quoteTypeByOig.get(g.Id) : g.Type,
                Discount__c = g.Discount,
                Discount_Amount__c = g.DiscountAmount,
                Unit_Price_Uplift__c = g.UnitPriceUplift,
                Start_Date__c = g.StartDate,
                End_Date__c = g.EndDate,
                Is_Default_New_Lines_Group__c = key.startsWith(AssetGroupKeys.DEFAULT_PREFIX),
                Status__c = 'Active'));
            if (g.Group_Key__c != key) {
                oigKeyUpdates.add(new OrderItemGroup(Id = g.Id, Group_Key__c = key));
            }
        }
        if (!agByKey.isEmpty()) {
            upsert agByKey.values() Asset_Group__c.Group_Key__c;
            res.groupsUpserted = agByKey.size();

            // Second pass: parent hierarchy.
            List<Asset_Group__c> parentUpdates = new List<Asset_Group__c>();
            for (OrderItemGroup g : oigs.values()) {
                if (rampIds.contains(g.Id) || g.ParentOrderItemGroupId == null) { continue; }
                Asset_Group__c child = agByKey.get(keyByOig.get(g.Id));
                Asset_Group__c parent = agByKey.get(keyByOig.get(g.ParentOrderItemGroupId));
                if (child != null && parent != null) {
                    parentUpdates.add(new Asset_Group__c(Id = child.Id, Parent_Asset_Group__c = parent.Id));
                }
            }
            if (!parentUpdates.isEmpty()) { update parentUpdates; }
        }
        // Order groups on activated orders may be locked; the key on them is a convenience only.
        if (!oigKeyUpdates.isEmpty()) { Database.update(oigKeyUpdates, false); }

        // 4. Order item -> asset group (bundle components inherit from their parent line).
        Map<Id, OrderItem> itemById = new Map<Id, OrderItem>(items);
        Map<Id, Id> agByItem = new Map<Id, Id>();
        for (OrderItem oi : items) {
            Id agId = resolveGroup(oi, itemById, oigs.keySet(), rampIds, keyByOig, agByKey, 0);
            if (agId != null) { agByItem.put(oi.Id, agId); }
        }
        if (agByItem.isEmpty()) { return res; }

        // 5. Order item -> asset, via the asset action source lineage.
        Map<Id, Id> agByAsset = new Map<Id, Id>();
        for (AssetActionSource src : [
                SELECT ReferenceEntityItemId, AssetAction.AssetId
                FROM AssetActionSource WHERE ReferenceEntityItemId IN :agByItem.keySet()]) {
            if (src.AssetAction?.AssetId != null) {
                agByAsset.put(src.AssetAction.AssetId, agByItem.get(src.ReferenceEntityItemId));
            }
        }
        if (agByAsset.isEmpty()) { return res; }

        List<Asset> assetUpdates = new List<Asset>();
        for (Asset a : [SELECT Id, Asset_Group__c FROM Asset WHERE Id IN :agByAsset.keySet()]) {
            Id target = agByAsset.get(a.Id);
            if (a.Asset_Group__c != target) {
                assetUpdates.add(new Asset(Id = a.Id, Asset_Group__c = target));
            }
        }
        if (!assetUpdates.isEmpty()) { update assetUpdates; }
        res.assetsStamped = assetUpdates.size();

        recount(new Set<Id>(agByAsset.values()));
        return res;
    }

    private static Id resolveGroup(OrderItem oi, Map<Id, OrderItem> itemById, Set<Id> oigIds,
                                   Set<Id> rampIds, Map<Id, String> keyByOig,
                                   Map<String, Asset_Group__c> agByKey, Integer depth) {
        if (oi == null || depth > 10) { return null; }
        Id gid = oi.OrderItemGroupId;
        if (gid != null && oigIds.contains(gid)) {
            if (rampIds.contains(gid)) { return null; }
            Asset_Group__c ag = agByKey.get(keyByOig.get(gid));
            if (ag != null) { return ag.Id; }
        }
        if (oi.ParentOrderItemId != null) {
            return resolveGroup(itemById.get(oi.ParentOrderItemId), itemById, oigIds, rampIds,
                                keyByOig, agByKey, depth + 1);
        }
        return null;
    }

    public static void recount(Set<Id> groupIds) {
        if (groupIds == null || groupIds.isEmpty()) { return; }
        Map<Id, Integer> counts = new Map<Id, Integer>();
        for (Id gid : groupIds) { counts.put(gid, 0); }
        for (AggregateResult ar : [SELECT Asset_Group__c g, COUNT(Id) n FROM Asset
                                   WHERE Asset_Group__c IN :groupIds GROUP BY Asset_Group__c]) {
            counts.put((Id) ar.get('g'), (Integer) ar.get('n'));
        }
        List<Asset_Group__c> ups = new List<Asset_Group__c>();
        for (Id gid : counts.keySet()) {
            ups.add(new Asset_Group__c(Id = gid, Current_Asset_Count__c = counts.get(gid)));
        }
        update ups;
    }
}