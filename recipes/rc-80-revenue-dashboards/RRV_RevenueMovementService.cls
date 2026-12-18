/**
 * Revenue Insights: classifies Asset Actions into ARR movements (New Logo, Upsell, Downsell,
 * Renewal Uplift/Decrease/Flat, Churn), links each action to its deal (Order > Quote > Opportunity),
 * stamps ramp context on Asset State Periods and the line motion on Quote Lines.
 * Idempotent: only rows whose values change are updated.
 */
public with sharing class RRV_RevenueMovementService implements Database.Batchable<SObject>, Schedulable {

    public static final Set<String> NEW_BIZ_TYPES = new Set<String>{ 'New Business', 'New Customer' };
    public static final Set<String> EXISTING_BIZ_TYPES = new Set<String>{ 'Add-On Business', 'Existing Business' };

    // ---------- entry points ----------
    @InvocableMethod(label='Recalculate Revenue Insights' description='Recalculates ARR movement classification for all accounts')
    public static void runInvocable(List<String> ignored) { runAll(); }

    public static Id runAll() { return Database.executeBatch(new RRV_RevenueMovementService(), 20); }

    public void execute(SchedulableContext sc) { runAll(); }

    public static String scheduleNightly() {
        return System.schedule('RRV Revenue Insights Nightly' + (Test.isRunningTest() ? ' (test)' : ''), '0 0 2 * * ?', new RRV_RevenueMovementService());
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id FROM Account
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Account> scope) {
        Set<Id> ids = new Map<Id, Account>(scope).keySet();
        recalculate(ids);
    }

    public void finish(Database.BatchableContext bc) {}

    // ---------- pure classification rules ----------
    public class Classification {
        @AuraEnabled public String motion;
        @AuraEnabled public String newLogoSource;
        @AuraEnabled public String customerType;
    }

    /**
     * @param category       AssetAction.CategoryEnum
     * @param mrrChange      AssetAction.MrrChange (delta)
     * @param oppType        deal Opportunity.Type (may be null)
     * @param amendOrRenew   true when the source quote is an amendment/renewal (has QuoteAction rows)
     * @param lineAction     QuoteAction.Type of the source quote line (may be null)
     * @param isFirstPurchase action is on the account's first purchase date
     */
    public static Classification classify(String category, Decimal mrrChange, String oppType,
                                          Boolean amendOrRenew, String lineAction, Boolean isFirstPurchase) {
        Classification c = new Classification();
        Decimal d = mrrChange == null ? 0 : mrrChange;
        if (category == 'Initial Sale') {
            c.motion = 'New Logo';
            if (amendOrRenew == true || lineAction == 'Add' || EXISTING_BIZ_TYPES.contains(oppType)) {
                c.newLogoSource = 'Added Product';
            } else if (NEW_BIZ_TYPES.contains(oppType)) {
                c.newLogoSource = 'New Business Opp';
            } else {
                // blank / other opportunity type or unresolvable deal: first purchase = new business
                c.newLogoSource = isFirstPurchase == true ? 'New Business Opp' : 'Added Product';
            }
        } else if (category == 'Renewals') {
            c.motion = d > 0 ? 'Renewal Uplift' : (d < 0 ? 'Renewal Decrease' : 'Renewal Flat');
        } else if (category == 'Cancellations') {
            c.motion = 'Churn';
        } else if (category == 'Downsells' || category == 'Downgrades') {
            c.motion = d == 0 ? 'No Change' : 'Downsell';
        } else {
            // Upsells, Cross-Sells, Upgrades, Swaps, Other: sign of the delta decides
            c.motion = d > 0 ? 'Upsell' : (d < 0 ? 'Downsell' : 'No Change');
        }
        c.customerType = c.motion == 'New Logo' ? 'New Logo' : 'Existing Customer';
        return c;
    }

    /** Quote line motion used for forecasting. */
    public static String lineMotion(String lineAction) {
        if (lineAction == null || lineAction == 'Add') return 'New Logo';
        if (lineAction == 'Amend') return 'Expansion';
        if (lineAction == 'Renew') return 'Renewal';
        if (lineAction == 'Cancel') return 'Churn';
        if (lineAction == 'No Change') return 'No Change';
        return 'Other';
    }

    /** Contract year from a ramp segment name such as "Year 2". */
    public static Integer yearFromSegment(String segmentName) {
        if (String.isBlank(segmentName)) return null;
        String digits = segmentName.replaceAll('[^0-9]', '');
        return String.isBlank(digits) ? null : Integer.valueOf(digits);
    }

    // ---------- recalculation ----------
    public static void recalculate(Set<Id> accountIds) {
        List<SObject> toUpdate = new List<SObject>();

        // Asset actions
        List<AssetAction> actions = [
            SELECT Id, AssetId, Asset.AccountId, CategoryEnum, MrrChange, ActionDate,
                   RRV_Motion__c, RRV_New_Logo_Source__c, RRV_Customer_Type__c,
                   RRV_Opportunity__c, RRV_Order__c, RRV_Quote__c
            FROM AssetAction WHERE Asset.AccountId IN :accountIds
        ];
        Map<Id, Date> firstPurchase = new Map<Id, Date>();
        for (AssetAction a : actions) {
            if (a.CategoryEnum != 'Initial Sale' || a.ActionDate == null) continue;
            Date dt = a.ActionDate.dateGmt();
            Date cur = firstPurchase.get(a.Asset.AccountId);
            if (cur == null || dt < cur) firstPurchase.put(a.Asset.AccountId, dt);
        }

        // Resolve source order line for each action
        Map<Id, Id> actionToRef = new Map<Id, Id>();
        if (!actions.isEmpty()) {
            for (AssetActionSource s : [SELECT AssetActionId, ReferenceEntityItemId FROM AssetActionSource
                                        WHERE AssetActionId IN :new Map<Id, AssetAction>(actions).keySet()
                                        AND ReferenceEntityItemId != null ORDER BY CreatedDate]) {
                if (!actionToRef.containsKey(s.AssetActionId)) actionToRef.put(s.AssetActionId, s.ReferenceEntityItemId);
            }
        }
        Set<Id> detailIds = new Set<Id>();
        Set<Id> orderItemIds = new Set<Id>();
        for (Id r : actionToRef.values()) {
            String t = r.getSObjectType().getDescribe().getName();
            if (t == 'OrderItem') orderItemIds.add(r); else if (t == 'OrderItemDetail') detailIds.add(r);
        }
        Map<Id, Id> detailToItem = new Map<Id, Id>();
        if (!detailIds.isEmpty()) {
            for (OrderItemDetail d : [SELECT Id, OrderItemId FROM OrderItemDetail WHERE Id IN :detailIds]) {
                detailToItem.put(d.Id, d.OrderItemId); orderItemIds.add(d.OrderItemId);
            }
        }
        Map<Id, OrderItem> items = new Map<Id, OrderItem>();
        Set<Id> quoteIds = new Set<Id>();
        if (!orderItemIds.isEmpty()) {
            items = new Map<Id, OrderItem>([
                SELECT Id, OrderId, Order.QuoteId, Order.Quote.OpportunityId, Order.Quote.Opportunity.Type,
                       QuoteLineItem.QuoteAction.Type
                FROM OrderItem WHERE Id IN :orderItemIds]);
            for (OrderItem oi : items.values()) if (oi.Order.QuoteId != null) quoteIds.add(oi.Order.QuoteId);
        }

        // Quote lines for accounts in scope (forecast motion), and which quotes are amend/renew
        List<QuoteLineItem> qlis = [SELECT Id, QuoteId, QuoteAction.Type, RRV_Line_Motion__c
                                    FROM QuoteLineItem WHERE Quote.AccountId IN :accountIds
                                       OR Quote.Opportunity.AccountId IN :accountIds];
        for (QuoteLineItem q : qlis) quoteIds.add(q.QuoteId);
        Set<Id> amendRenewQuotes = new Set<Id>();
        if (!quoteIds.isEmpty()) {
            for (AggregateResult ar : [SELECT QuoteId q FROM QuoteAction WHERE QuoteId IN :quoteIds
                                       AND Type IN ('Amend', 'Renew', 'Cancel', 'No Change') GROUP BY QuoteId]) {
                amendRenewQuotes.add((Id) ar.get('q'));
            }
        }

        Map<Id, Id> assetOpp = new Map<Id, Id>();
        for (AssetAction a : actions) {
            Id ref = actionToRef.get(a.Id);
            Id itemId = ref == null ? null : (detailToItem.containsKey(ref) ? detailToItem.get(ref) : ref);
            OrderItem oi = itemId == null ? null : items.get(itemId);
            Id orderId = oi == null ? null : oi.OrderId;
            Id quoteId = oi == null ? null : oi.Order.QuoteId;
            Id oppId = oi == null ? null : oi.Order.Quote.OpportunityId;
            String oppType = oi == null ? null : oi.Order.Quote.Opportunity.Type;
            String lineAction = oi == null ? null : oi.QuoteLineItem.QuoteAction.Type;
            Boolean isFirst = a.ActionDate != null && a.ActionDate.dateGmt() == firstPurchase.get(a.Asset.AccountId);

            Classification c = classify(a.CategoryEnum, a.MrrChange, oppType,
                                        quoteId != null && amendRenewQuotes.contains(quoteId), lineAction, isFirst);
            if (a.CategoryEnum == 'Initial Sale' && oppId != null) assetOpp.put(a.AssetId, oppId);

            if (a.RRV_Motion__c != c.motion || a.RRV_New_Logo_Source__c != c.newLogoSource
                || a.RRV_Customer_Type__c != c.customerType || a.RRV_Opportunity__c != oppId
                || a.RRV_Order__c != orderId || a.RRV_Quote__c != quoteId) {
                toUpdate.add(new AssetAction(Id = a.Id, RRV_Motion__c = c.motion,
                    RRV_New_Logo_Source__c = c.newLogoSource, RRV_Customer_Type__c = c.customerType,
                    RRV_Opportunity__c = oppId, RRV_Order__c = orderId, RRV_Quote__c = quoteId));
            }
        }

        // Accounts
        for (Account acc : [SELECT Id, RRV_First_Purchase_Date__c FROM Account WHERE Id IN :accountIds]) {
            Date fp = firstPurchase.get(acc.Id);
            if (acc.RRV_First_Purchase_Date__c != fp) toUpdate.add(new Account(Id = acc.Id, RRV_First_Purchase_Date__c = fp));
        }

        // Asset state periods: contract year + prior period ARR within the same ramp
        Map<Id, List<AssetStatePeriod>> byAsset = new Map<Id, List<AssetStatePeriod>>();
        for (AssetStatePeriod p : [SELECT Id, AssetId, StartDate, Mrr, SegmentName,
                                          RRV_Prior_Period_ARR__c, RRV_Contract_Year__c, RRV_Opportunity__c
                                   FROM AssetStatePeriod WHERE Asset.AccountId IN :accountIds
                                   ORDER BY AssetId, StartDate]) {
            if (!byAsset.containsKey(p.AssetId)) byAsset.put(p.AssetId, new List<AssetStatePeriod>());
            byAsset.get(p.AssetId).add(p);
        }
        for (Id assetId : byAsset.keySet()) {
            List<AssetStatePeriod> ps = byAsset.get(assetId);
            Date first = ps[0].StartDate == null ? null : ps[0].StartDate.dateGmt();
            AssetStatePeriod prev = null;
            for (AssetStatePeriod p : ps) {
                Integer seg = yearFromSegment(p.SegmentName);
                Integer year = seg != null ? seg
                    : (first == null || p.StartDate == null ? 1 : first.monthsBetween(p.StartDate.dateGmt()) / 12 + 1);
                Decimal prior = null;
                // Ramp step only between consecutive ramp segments (Year N-1 -> Year N); amend/renew changes are
                // already counted on Asset Actions, so they are not double counted here.
                if (seg != null && seg > 1 && prev != null && yearFromSegment(prev.SegmentName) == seg - 1) {
                    prior = (prev.Mrr == null ? 0 : prev.Mrr) * 12;
                }
                Id opp = assetOpp.get(assetId);
                if (p.RRV_Prior_Period_ARR__c != prior || p.RRV_Contract_Year__c != year || p.RRV_Opportunity__c != opp) {
                    toUpdate.add(new AssetStatePeriod(Id = p.Id, RRV_Prior_Period_ARR__c = prior,
                                                      RRV_Contract_Year__c = year, RRV_Opportunity__c = opp));
                }
                prev = p;
            }
        }

        // Quote lines
        for (QuoteLineItem q : qlis) {
            String m = lineMotion(q.QuoteAction.Type);
            if (q.QuoteAction.Type == null && !amendRenewQuotes.contains(q.QuoteId)) m = 'New Logo';
            if (q.RRV_Line_Motion__c != m) toUpdate.add(new QuoteLineItem(Id = q.Id, RRV_Line_Motion__c = m));
        }

        // one DML per object type (mixed-type lists are limited to 10 chunks)
        for (List<SObject> rows : groupByType(toUpdate).values()) {
            for (Database.SaveResult r : Database.update(rows, false)) {
                if (!r.isSuccess()) System.debug(LoggingLevel.WARN, 'RRV update failed: ' + r.getErrors());
            }
        }
    }

    private static Map<String, List<SObject>> groupByType(List<SObject> rows) {
        Map<String, List<SObject>> m = new Map<String, List<SObject>>();
        for (SObject r : rows) {
            String t = String.valueOf(r.getSObjectType());
            if (!m.containsKey(t)) m.put(t, new List<SObject>());
            m.get(t).add(r);
        }
        return m;
    }
}
