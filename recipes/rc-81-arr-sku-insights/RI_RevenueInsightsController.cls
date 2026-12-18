/**
 * Revenue Insights dashboard (LWC riRevenueInsights). Recipe: RC-81 Analytics · ARR & SKU Insights.
 *  - Recurring revenue comes from AssetStatePeriod (point-in-time MRR per asset). ARR = MRR x 12.
 *    Services-family products (professional services, concierge) are excluded: they are not software ARR.
 *  - Month-over-month change per asset is classified like the platform's asset actions:
 *    New business (first revenue for the account), New product (new asset for an existing customer),
 *    More seats (existing asset grows), Contraction (shrinks), Churn (drops to zero or ends).
 *  - The asset action feed (AssetAction) shows the platform's own record of each change.
 *  - Pipeline = open opportunity Amount. By product = quote lines (latest quote with lines)
 *    or opportunity products; the remainder of each opportunity's Amount is "No products yet".
 */
public with sharing class RI_RevenueInsightsController {

    static final String EXCLUDED_FAMILY = 'Services';   // product family excluded from ARR (one-time services). Change for your catalog.
    static final String NO_PRODUCTS = 'No products yet';

    // ------------------------------------------------------------------ DTOs
    public class Option {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
        Option(String l, String v) { label = l; value = v; }
    }
    public class FilterOptions {
        @AuraEnabled public List<Option> products = new List<Option>();
        @AuraEnabled public List<Option> families = new List<Option>();
    }
    public class MonthPoint {
        @AuraEnabled public String label;
        @AuraEnabled public Date monthEnd;
        @AuraEnabled public Decimal mrr = 0;
        @AuraEnabled public Decimal arr = 0;
        @AuraEnabled public Decimal newBusiness = 0;
        @AuraEnabled public Decimal newProduct = 0;
        @AuraEnabled public Decimal expansion = 0;
        @AuraEnabled public Decimal contraction = 0;
        @AuraEnabled public Decimal churn = 0;
        @AuraEnabled public Decimal net = 0;
    }
    public class ProductGrowth {
        @AuraEnabled public String productName;
        @AuraEnabled public String productCode;
        @AuraEnabled public Decimal startArr = 0;
        @AuraEnabled public Decimal endArr = 0;
        @AuraEnabled public Decimal changeArr = 0;
        @AuraEnabled public Decimal growthPct;
    }
    public class ActionRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String accountName;
        @AuraEnabled public String productName;
        @AuraEnabled public String category;
        @AuraEnabled public String motion;
        @AuraEnabled public Decimal quantityChange;
        @AuraEnabled public Decimal arrChange;
        @AuraEnabled public Datetime actionDate;
    }
    public class Revenue {
        @AuraEnabled public Decimal arrNow = 0;
        @AuraEnabled public Decimal mrrNow = 0;
        @AuraEnabled public Decimal arrYearAgo = 0;
        @AuraEnabled public Decimal yoyPct;
        @AuraEnabled public Decimal arrWindowStart = 0;
        @AuraEnabled public Decimal netNewArr = 0;
        @AuraEnabled public Integer customers = 0;
        @AuraEnabled public Decimal bridgeNewBusiness = 0;
        @AuraEnabled public Decimal bridgeNewProduct = 0;
        @AuraEnabled public Decimal bridgeExpansion = 0;
        @AuraEnabled public Decimal bridgeContraction = 0;
        @AuraEnabled public Decimal bridgeChurn = 0;
        @AuraEnabled public List<MonthPoint> series = new List<MonthPoint>();
        @AuraEnabled public List<ProductGrowth> topProducts = new List<ProductGrowth>();
        @AuraEnabled public List<ActionRow> actions = new List<ActionRow>();
        @AuraEnabled public Map<String, Decimal> actionArrByCategory = new Map<String, Decimal>();
        @AuraEnabled public Date asOf;
    }
    public class Bucket {
        @AuraEnabled public String label;
        @AuraEnabled public Decimal amount = 0;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Integer sortOrder = 0;
    }
    public class OppRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String accountName;
        @AuraEnabled public String stage;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Date closeDate;
    }
    public class Pipeline {
        @AuraEnabled public Integer openCount = 0;
        @AuraEnabled public Decimal total = 0;
        @AuraEnabled public Decimal weighted = 0;
        @AuraEnabled public List<Bucket> byStage = new List<Bucket>();
        @AuraEnabled public List<Bucket> byProduct = new List<Bucket>();
        @AuraEnabled public List<OppRow> topOpps = new List<OppRow>();
    }

    // ------------------------------------------------------------------ filters
    @AuraEnabled(cacheable=true)
    public static FilterOptions getFilterOptions() {
        FilterOptions f = new FilterOptions();
        Map<String, String> products = new Map<String, String>();
        Set<String> families = new Set<String>();
        for (AssetStatePeriod p : [SELECT Asset.Product2.Name, Asset.Product2.ProductCode, Asset.Product2.Family
                                   FROM AssetStatePeriod WHERE Mrr != null AND Mrr != 0 LIMIT 5000]) {
            Product2 pr = p.Asset.Product2;
            if (pr == null || pr.Family == EXCLUDED_FAMILY) continue;
            products.put(pr.ProductCode, pr.Name);
            if (pr.Family != null) families.add(pr.Family);
        }
        for (QuoteLineItem l : [SELECT Product2.Name, Product2.ProductCode, Product2.Family FROM QuoteLineItem
                                WHERE Quote.Opportunity.IsClosed = false AND TotalPrice > 0 LIMIT 5000]) {
            if (l.Product2 == null) continue;
            products.put(l.Product2.ProductCode, l.Product2.Name);
            if (l.Product2.Family != null) families.add(l.Product2.Family);
        }
        List<String> names = new List<String>();
        Map<String, String> codeByName = new Map<String, String>();
        for (String code : products.keySet()) { names.add(products.get(code)); codeByName.put(products.get(code), code); }
        names.sort();
        for (String n : names) f.products.add(new Option(n, codeByName.get(n)));
        List<String> fam = new List<String>(families); fam.sort();
        for (String x : fam) f.families.add(new Option(x, x));
        return f;
    }

    static Boolean matches(Product2 pr, String productCode, String family) {
        if (pr == null) return false;
        if (String.isNotBlank(productCode) && pr.ProductCode != productCode) return false;
        if (String.isNotBlank(family) && pr.Family != family) return false;
        return true;
    }

    // ------------------------------------------------------------------ recurring revenue
    @AuraEnabled(cacheable=true)
    public static Revenue getRevenue(String productCode, String family, Integer months) {
        Integer m = (months == null || months < 3) ? 12 : Math.min(months, 36);
        Date today = Date.today();
        Revenue r = new Revenue();
        r.asOf = today;

        Date endMonth = today.toStartOfMonth().addMonths(1).addDays(-1);
        List<Date> points = new List<Date>();
        for (Integer i = m; i >= 0; i--) points.add(endMonth.toStartOfMonth().addMonths(-i).addMonths(1).addDays(-1));
        if (today < points[points.size() - 1]) points[points.size() - 1] = today;   // trend ends today, not at a future month end
        Date windowStart = points[0];
        Date yearAgo = today.addMonths(-12);

        // Periods (AssetStatePeriod dates are datetimes; use their GMT date).
        List<PeriodRow> periods = new List<PeriodRow>();
        Map<Id, ProductInfo> productByAsset = new Map<Id, ProductInfo>();
        Date earliestD = windowStart < yearAgo ? windowStart : yearAgo;
        Datetime earliest = Datetime.newInstanceGmt(earliestD, Time.newInstance(0, 0, 0, 0));
        for (AssetStatePeriod p : [SELECT AssetId, Asset.AccountId, Asset.Product2.Name, Asset.Product2.ProductCode,
                                          Asset.Product2.Family, StartDate, EndDate, Mrr, Quantity
                                   FROM AssetStatePeriod
                                   WHERE Mrr != null AND Mrr != 0 AND (EndDate = null OR EndDate >= :earliest)
                                   LIMIT 20000]) {
            Product2 pr = p.Asset.Product2;
            if (pr == null || pr.Family == EXCLUDED_FAMILY || !matches(pr, productCode, family)) continue;
            PeriodRow row = new PeriodRow();
            row.assetId = p.AssetId;
            row.accountId = p.Asset.AccountId;
            row.startD = p.StartDate == null ? null : p.StartDate.dateGmt();
            row.endD = p.EndDate == null ? null : p.EndDate.dateGmt();
            row.mrr = p.Mrr;
            row.qty = p.Quantity;
            periods.add(row);
            if (!productByAsset.containsKey(p.AssetId)) productByAsset.put(p.AssetId, new ProductInfo(pr.Name, pr.ProductCode));
        }

        correctDownsells(periods);

        // Point-in-time MRR per asset for each month-end, plus today and a year ago.
        List<Map<Id, Decimal>> snapshots = new List<Map<Id, Decimal>>();
        for (Date d : points) snapshots.add(mrrByAsset(periods, d));
        Map<Id, Decimal> nowMap = mrrByAsset(periods, today);
        Map<Id, Decimal> yearAgoMap = mrrByAsset(periods, yearAgo);
        Map<Id, Id> accountByAsset = new Map<Id, Id>();
        for (PeriodRow p : periods) accountByAsset.put(p.assetId, p.accountId);

        r.mrrNow = sum(nowMap);
        r.arrNow = r.mrrNow * 12;
        r.arrYearAgo = sum(yearAgoMap) * 12;
        r.yoyPct = r.arrYearAgo == 0 ? null : ((r.arrNow - r.arrYearAgo) / r.arrYearAgo * 100).setScale(1);
        Set<Id> activeAccounts = new Set<Id>();
        for (Id a : nowMap.keySet()) if (nowMap.get(a) > 0) activeAccounts.add(accountByAsset.get(a));
        r.customers = activeAccounts.size();

        for (Integer i = 0; i < points.size(); i++) {
            MonthPoint mp = new MonthPoint();
            mp.monthEnd = points[i];
            mp.label = Datetime.newInstance(points[i].year(), points[i].month(), 1).format('MMM yy');
            mp.mrr = sum(snapshots[i]);
            mp.arr = mp.mrr * 12;
            if (i > 0) classify(snapshots[i - 1], snapshots[i], accountByAsset, mp);
            r.series.add(mp);
            if (i > 0) {
                r.bridgeNewBusiness += mp.newBusiness * 12;
                r.bridgeNewProduct += mp.newProduct * 12;
                r.bridgeExpansion += mp.expansion * 12;
                r.bridgeContraction += mp.contraction * 12;
                r.bridgeChurn += mp.churn * 12;
            }
        }
        r.arrWindowStart = r.series[0].arr;
        r.netNewArr = r.series[r.series.size() - 1].arr - r.arrWindowStart;

        // Products with the most growth across the window.
        Map<String, ProductGrowth> byProduct = new Map<String, ProductGrowth>();
        Map<Id, Decimal> first = snapshots[0], last = snapshots[snapshots.size() - 1];
        Set<Id> assets = new Set<Id>(first.keySet()); assets.addAll(last.keySet());
        for (Id a : assets) {
            ProductInfo pi = productByAsset.get(a);
            if (pi == null) continue;
            if (!byProduct.containsKey(pi.code)) {
                ProductGrowth g = new ProductGrowth(); g.productName = pi.name; g.productCode = pi.code; byProduct.put(pi.code, g);
            }
            ProductGrowth g = byProduct.get(pi.code);
            g.startArr += nz(first.get(a)) * 12;
            g.endArr += nz(last.get(a)) * 12;
        }
        List<ProductGrowth> growth = byProduct.values();
        for (ProductGrowth g : growth) {
            g.changeArr = g.endArr - g.startArr;
            g.growthPct = g.startArr == 0 ? null : (g.changeArr / g.startArr * 100).setScale(1);
        }
        // sort by change desc (simple selection sort; product count is small)
        for (Integer i = 0; i < growth.size(); i++) {
            for (Integer j = i + 1; j < growth.size(); j++) {
                if (growth[j].changeArr > growth[i].changeArr) { ProductGrowth t = growth[i]; growth[i] = growth[j]; growth[j] = t; }
            }
        }
        for (Integer i = 0; i < growth.size() && r.topProducts.size() < 8; i++) {
            if (growth[i].changeArr != 0) r.topProducts.add(growth[i]);
        }

        // Asset action feed (platform record of each change).
        for (AssetAction a : [SELECT Id, Asset.Account.Name, Asset.Product2.Name, Asset.Product2.ProductCode, Asset.Product2.Family,
                                     CategoryEnum, RI_Motion__c, QuantityChange, MrrChange, TotalMrr, TotalQuantity, ActionDate
                              FROM AssetAction WHERE (MrrChange != null AND MrrChange != 0) OR CategoryEnum IN ('Downsells', 'Cancellations')
                              ORDER BY ActionDate DESC, CreatedDate DESC LIMIT 2000]) {
            Product2 pr = a.Asset.Product2;
            if (pr == null || pr.Family == EXCLUDED_FAMILY || !matches(pr, productCode, family)) continue;
            String cat = String.valueOf(a.CategoryEnum);
            Decimal mrrChange = actionMrrChange(a);
            if (mrrChange == 0) continue;
            r.actionArrByCategory.put(cat, nz(r.actionArrByCategory.get(cat)) + mrrChange * 12);
            if (r.actions.size() < 15) {
                ActionRow ar = new ActionRow();
                ar.id = a.Id; ar.accountName = a.Asset.Account.Name; ar.productName = pr.Name;
                ar.category = cat; ar.motion = a.RI_Motion__c; ar.quantityChange = a.QuantityChange;
                ar.arrChange = (mrrChange * 12).setScale(0); ar.actionDate = a.ActionDate;
                r.actions.add(ar);
            }
        }
        return r;
    }

    class PeriodRow { Id assetId; Id accountId; Date startD; Date endD; Decimal mrr; Decimal qty; }
    class ProductInfo { String name; String code; ProductInfo(String n, String c) { name = n; code = c; } }

    /**
     * Platform quirk: a negative-quantity amendment (downsell) keeps the old MRR on the new state period.
     * When an asset's quantity drops but its MRR does not, re-price the period at the previous unit MRR.
     */
    static void correctDownsells(List<PeriodRow> periods) {
        Map<Id, List<PeriodRow>> byAsset = new Map<Id, List<PeriodRow>>();
        for (PeriodRow p : periods) {
            if (!byAsset.containsKey(p.assetId)) byAsset.put(p.assetId, new List<PeriodRow>());
            byAsset.get(p.assetId).add(p);
        }
        for (List<PeriodRow> rows : byAsset.values()) {
            if (rows.size() < 2) continue;
            for (Integer i = 0; i < rows.size(); i++) for (Integer j = i + 1; j < rows.size(); j++) {
                if (rows[j].startD != null && (rows[i].startD == null || rows[j].startD < rows[i].startD)) { PeriodRow t = rows[i]; rows[i] = rows[j]; rows[j] = t; }
            }
            for (Integer i = 1; i < rows.size(); i++) {
                PeriodRow prev = rows[i - 1], cur = rows[i];
                if (prev.qty != null && cur.qty != null && prev.qty > 0 && cur.qty < prev.qty && cur.mrr >= prev.mrr) {
                    cur.mrr = (cur.qty * (prev.mrr / prev.qty)).setScale(2);
                }
            }
        }
    }

    /** MRR change for an asset action; derives it for downsells the platform recorded with zero MRR change. */
    static Decimal actionMrrChange(AssetAction a) {
        Decimal m = nz(a.MrrChange);
        if (m != 0) return m;
        Decimal qc = nz(a.QuantityChange), total = nz(a.TotalQuantity);
        Decimal before = total - qc;
        if (qc < 0 && before > 0 && a.TotalMrr != null) return qc * (a.TotalMrr / before);
        return 0;
    }

    static Map<Id, Decimal> mrrByAsset(List<PeriodRow> periods, Date d) {
        Map<Id, Decimal> out = new Map<Id, Decimal>();
        for (PeriodRow p : periods) {
            if ((p.startD == null || p.startD <= d) && (p.endD == null || p.endD >= d)) {
                out.put(p.assetId, nz(out.get(p.assetId)) + p.mrr);
            }
        }
        return out;
    }

    static void classify(Map<Id, Decimal> prev, Map<Id, Decimal> cur, Map<Id, Id> accountByAsset, MonthPoint mp) {
        Map<Id, Decimal> prevByAccount = new Map<Id, Decimal>();
        for (Id a : prev.keySet()) {
            Id acc = accountByAsset.get(a);
            prevByAccount.put(acc, nz(prevByAccount.get(acc)) + prev.get(a));
        }
        Set<Id> assets = new Set<Id>(prev.keySet()); assets.addAll(cur.keySet());
        for (Id a : assets) {
            Decimal pv = nz(prev.get(a)), cv = nz(cur.get(a));
            if (pv == cv) continue;
            if (pv == 0 && cv > 0) {
                if (nz(prevByAccount.get(accountByAsset.get(a))) > 0) mp.newProduct += cv; else mp.newBusiness += cv;
            } else if (pv > 0 && cv == 0) {
                mp.churn -= pv;
            } else if (cv > pv) {
                mp.expansion += cv - pv;
            } else {
                mp.contraction -= pv - cv;
            }
        }
        mp.net = mp.newBusiness + mp.newProduct + mp.expansion + mp.contraction + mp.churn;
    }

    static Decimal sum(Map<Id, Decimal> m) { Decimal t = 0; for (Decimal v : m.values()) t += nz(v); return t; }
    static Decimal nz(Decimal v) { return v == null ? 0 : v; }

    // ------------------------------------------------------------------ pipeline
    @AuraEnabled(cacheable=true)
    public static Pipeline getPipeline(String productCode, String family) {
        Pipeline pl = new Pipeline();
        Boolean filtered = String.isNotBlank(productCode) || String.isNotBlank(family);

        Map<String, Integer> stageOrder = new Map<String, Integer>();
        for (OpportunityStage s : [SELECT MasterLabel, SortOrder FROM OpportunityStage WHERE IsActive = true]) stageOrder.put(s.MasterLabel, s.SortOrder);

        Map<Id, Opportunity> opps = new Map<Id, Opportunity>([
            SELECT Id, Name, Amount, Probability, StageName, CloseDate, Account.Name
            FROM Opportunity WHERE IsClosed = false LIMIT 5000]);

        // Lines: latest quote with priced lines per opp; otherwise opportunity products.
        Map<Id, Id> latestQuote = new Map<Id, Id>();
        for (Quote q : [SELECT Id, OpportunityId FROM Quote WHERE OpportunityId IN :opps.keySet()
                        AND Id IN (SELECT QuoteId FROM QuoteLineItem WHERE TotalPrice > 0)
                        ORDER BY CreatedDate ASC]) {
            latestQuote.put(q.OpportunityId, q.Id);   // ascending, so the last one wins
        }
        Map<Id, List<LineAmt>> linesByOpp = new Map<Id, List<LineAmt>>();
        Set<Id> quoteIds = new Set<Id>(latestQuote.values());
        for (QuoteLineItem l : [SELECT Quote.OpportunityId, Product2.Name, Product2.ProductCode, Product2.Family, TotalPrice
                                FROM QuoteLineItem WHERE QuoteId IN :quoteIds AND TotalPrice > 0]) {
            addLine(linesByOpp, l.Quote.OpportunityId, l.Product2, l.TotalPrice);
        }
        for (OpportunityLineItem l : [SELECT OpportunityId, Product2.Name, Product2.ProductCode, Product2.Family, TotalPrice
                                      FROM OpportunityLineItem WHERE OpportunityId IN :opps.keySet() AND TotalPrice > 0]) {
            if (latestQuote.containsKey(l.OpportunityId)) continue;
            addLine(linesByOpp, l.OpportunityId, l.Product2, l.TotalPrice);
        }

        Map<String, Bucket> stages = new Map<String, Bucket>();
        Map<String, Bucket> products = new Map<String, Bucket>();
        List<OppRow> rows = new List<OppRow>();
        for (Opportunity o : opps.values()) {
            Decimal amount = o.Amount == null ? 0 : o.Amount;
            Decimal oppValue = amount;
            List<LineAmt> lines = linesByOpp.containsKey(o.Id) ? linesByOpp.get(o.Id) : new List<LineAmt>();
            if (filtered) {
                oppValue = 0;
                for (LineAmt l : lines) if (matches(l.product, productCode, family)) {
                    oppValue += l.amount;
                    bump(products, l.product.Name, l.amount, 0);
                }
                if (oppValue == 0) continue;
            } else {
                Decimal lineTotal = 0;
                for (LineAmt l : lines) { lineTotal += l.amount; bump(products, l.product.Name, l.amount, 0); }
                Decimal rest = amount - lineTotal;
                if (rest > 0) bump(products, NO_PRODUCTS, rest, 999);
                // Value the opportunity at the larger of its Amount and its quoted product lines.
                oppValue = Math.max(amount, lineTotal);
            }
            pl.openCount++;
            pl.total += oppValue;
            pl.weighted += oppValue * (o.Probability == null ? 0 : o.Probability) / 100;
            Integer so = stageOrder.containsKey(o.StageName) ? stageOrder.get(o.StageName) : 99;
            bump(stages, o.StageName, oppValue, so);
            stages.get(o.StageName).count++;
            OppRow row = new OppRow();
            row.id = o.Id; row.name = o.Name; row.accountName = o.Account == null ? null : o.Account.Name;
            row.stage = o.StageName; row.amount = oppValue; row.closeDate = o.CloseDate;
            rows.add(row);
        }
        pl.byStage = sortBuckets(stages.values(), true);
        pl.byProduct = sortBuckets(products.values(), false);
        for (Integer i = 0; i < rows.size(); i++) for (Integer j = i + 1; j < rows.size(); j++) {
            if (rows[j].amount > rows[i].amount) { OppRow t = rows[i]; rows[i] = rows[j]; rows[j] = t; }
        }
        for (Integer i = 0; i < rows.size() && i < 6; i++) pl.topOpps.add(rows[i]);
        pl.weighted = pl.weighted.setScale(0);
        return pl;
    }

    class LineAmt { Product2 product; Decimal amount; }

    static void addLine(Map<Id, List<LineAmt>> m, Id oppId, Product2 p, Decimal amt) {
        if (p == null || amt == null) return;
        if (!m.containsKey(oppId)) m.put(oppId, new List<LineAmt>());
        LineAmt l = new LineAmt(); l.product = p; l.amount = amt; m.get(oppId).add(l);
    }

    static void bump(Map<String, Bucket> m, String label, Decimal amount, Integer sortOrder) {
        String key = label == null ? '(none)' : label;
        if (!m.containsKey(key)) { Bucket b = new Bucket(); b.label = key; b.sortOrder = sortOrder; m.put(key, b); }
        m.get(key).amount += amount;
    }

    static List<Bucket> sortBuckets(List<Bucket> items, Boolean bySortOrder) {
        List<Bucket> out = new List<Bucket>(items);
        for (Integer i = 0; i < out.size(); i++) for (Integer j = i + 1; j < out.size(); j++) {
            Boolean swap = bySortOrder ? out[j].sortOrder < out[i].sortOrder
                : (out[j].sortOrder < out[i].sortOrder || (out[j].sortOrder == out[i].sortOrder && out[j].amount > out[i].amount));
            if (swap) { Bucket t = out[i]; out[i] = out[j]; out[j] = t; }
        }
        return out;
    }
}
