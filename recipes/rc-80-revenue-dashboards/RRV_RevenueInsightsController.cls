/**
 * Revenue Insights LWC controller (rrvRevenueInsights). Read-only aggregations over Asset Actions,
 * Asset State Periods, Quote Lines and Opportunities, plus a refresh that re-runs RRV_RevenueMovementService.
 */
public with sharing class RRV_RevenueInsightsController {

    public static final List<String> MOTIONS = new List<String>{
        'New Logo', 'Upsell', 'Ramp Upsell', 'Renewal Uplift', 'Downsell', 'Ramp Downsell', 'Renewal Decrease', 'Churn' };

    // ---------- period helpers ----------
    @TestVisible
    static Date[] range(String period) {
        Date t = Date.today();
        Integer fy = t.year(); // fiscal year starts January
        if (period == 'THIS_FY') return new Date[]{ Date.newInstance(fy, 1, 1), Date.newInstance(fy, 12, 31) };
        if (period == 'LAST_FY') return new Date[]{ Date.newInstance(fy - 1, 1, 1), Date.newInstance(fy - 1, 12, 31) };
        if (period == 'NEXT_FY') return new Date[]{ Date.newInstance(fy + 1, 1, 1), Date.newInstance(fy + 1, 12, 31) };
        if (period == 'LAST_12') return new Date[]{ t.addMonths(-12).addDays(1), t };
        return new Date[]{ Date.newInstance(1900, 1, 1), Date.newInstance(2999, 12, 31) };
    }

    static Decimal nz(Object o) { return o == null ? 0 : (Decimal) o; }

    // ---------- summary: KPIs, bridge, by month, deals ----------
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getSummary(String period, Id accountId) {
        Date[] r = range(period);
        Datetime fromDt = Datetime.newInstanceGmt(r[0], Time.newInstance(0, 0, 0, 0));
        Datetime toDt = Datetime.newInstanceGmt(r[1].addDays(1), Time.newInstance(0, 0, 0, 0));

        Map<String, Decimal> byMotion = new Map<String, Decimal>();
        for (String m : MOTIONS) byMotion.put(m, 0);
        Decimal newLogoOpp = 0, newLogoAdded = 0, renewalFlatCount = 0;
        Map<String, Map<String, Decimal>> byMonth = new Map<String, Map<String, Decimal>>();
        Map<Id, Map<String, Object>> deals = new Map<Id, Map<String, Object>>();

        String aq = 'SELECT RRV_Motion__c motion, RRV_New_Logo_Source__c src, RRV_Opportunity__c opp, '
                  + 'CALENDAR_YEAR(ActionDate) y, CALENDAR_MONTH(ActionDate) mo, SUM(RRV_ARR_Change__c) arr, COUNT(Id) n '
                  + 'FROM AssetAction WHERE RRV_Motion__c != null AND RRV_Motion__c != \'No Change\' '
                  + 'AND ActionDate >= :fromDt AND ActionDate < :toDt '
                  + (accountId != null ? 'AND Asset.AccountId = :accountId ' : '')
                  + 'GROUP BY RRV_Motion__c, RRV_New_Logo_Source__c, RRV_Opportunity__c, CALENDAR_YEAR(ActionDate), CALENDAR_MONTH(ActionDate)';
        for (AggregateResult ar : Database.query(aq)) {
            String m = (String) ar.get('motion');
            Decimal arr = nz(ar.get('arr'));
            if (m == 'Renewal Flat') { renewalFlatCount += (Integer) ar.get('n'); }
            if (byMotion.containsKey(m)) byMotion.put(m, byMotion.get(m) + arr);
            if (m == 'New Logo') {
                if ((String) ar.get('src') == 'Added Product') newLogoAdded += arr; else newLogoOpp += arr;
            }
            String key = String.valueOf(ar.get('y')) + '-' + String.valueOf(ar.get('mo')).leftPad(2, '0');
            addMonth(byMonth, key, m == 'New Logo' ? 'newLogo' : 'existing', arr);
            addDeal(deals, (Id) ar.get('opp'), m, arr);
        }

        // Ramp steps (Years 2+) count as upsell/downsell, attributed to the ramp period start date
        String rq = 'SELECT RRV_Opportunity__c opp, CALENDAR_YEAR(StartDate) y, CALENDAR_MONTH(StartDate) mo, '
                  + 'SUM(RRV_Ramp_Step_ARR__c) step FROM AssetStatePeriod '
                  + 'WHERE RRV_Contract_Year__c >= 2 AND RRV_Prior_Period_ARR__c != null '
                  + 'AND StartDate >= :fromDt AND StartDate < :toDt '
                  + (accountId != null ? 'AND Asset.AccountId = :accountId ' : '')
                  + 'GROUP BY RRV_Opportunity__c, CALENDAR_YEAR(StartDate), CALENDAR_MONTH(StartDate)';
        for (AggregateResult ar : Database.query(rq)) {
            Decimal step = nz(ar.get('step'));
            if (step == 0) continue;
            String m = step > 0 ? 'Ramp Upsell' : 'Ramp Downsell';
            byMotion.put(m, byMotion.get(m) + step);
            String key = String.valueOf(ar.get('y')) + '-' + String.valueOf(ar.get('mo')).leftPad(2, '0');
            addMonth(byMonth, key, 'existing', step);
            addDeal(deals, (Id) ar.get('opp'), m, step);
        }

        Decimal expansion = byMotion.get('Upsell') + byMotion.get('Ramp Upsell') + byMotion.get('Renewal Uplift');
        Decimal contraction = byMotion.get('Downsell') + byMotion.get('Ramp Downsell') + byMotion.get('Renewal Decrease');
        Decimal churn = byMotion.get('Churn');
        Decimal newLogo = byMotion.get('New Logo');

        // Bridge
        List<Map<String, Object>> bridge = new List<Map<String, Object>>{
            step('New Logo: New Business', newLogoOpp), step('New Logo: Added Product', newLogoAdded),
            step('Upsell', byMotion.get('Upsell')), step('Ramp Upsell (Yr 2-3)', byMotion.get('Ramp Upsell')),
            step('Renewal Uplift', byMotion.get('Renewal Uplift')), step('Downsell', byMotion.get('Downsell') + byMotion.get('Ramp Downsell')),
            step('Renewal Decrease', byMotion.get('Renewal Decrease')), step('Churn', churn) };

        // Months sorted
        List<String> keys = new List<String>(byMonth.keySet());
        keys.sort();
        List<Map<String, Object>> months = new List<Map<String, Object>>();
        for (String k : keys) {
            Map<String, Decimal> v = byMonth.get(k);
            months.add(new Map<String, Object>{ 'month' => k, 'newLogo' => nz(v.get('newLogo')), 'existing' => nz(v.get('existing')) });
        }

        // Deals enriched with opportunity details
        Map<Id, Opportunity> opps = new Map<Id, Opportunity>([
            SELECT Id, Name, Type, CloseDate, StageName, Account.Name, AccountId FROM Opportunity WHERE Id IN :deals.keySet()]);
        List<DealRow> rows = new List<DealRow>();
        for (Id oid : deals.keySet()) {
            Map<String, Object> d = deals.get(oid);
            Opportunity o = oid == null ? null : opps.get(oid);
            DealRow x = new DealRow();
            x.oppId = oid; x.oppName = o == null ? '(No linked deal)' : o.Name;
            if (o == null) x.accountName = 'Asset actions with no source order';
            x.oppUrl = o == null ? null : '/' + oid;
            if (o != null) x.accountName = o.Account.Name;
            x.oppType = o == null ? '' : o.Type;
            x.closeDate = o == null ? null : o.CloseDate;
            x.newLogo = nz(d.get('New Logo'));
            x.upsell = nz(d.get('Upsell')) + nz(d.get('Ramp Upsell'));
            x.downsell = nz(d.get('Downsell')) + nz(d.get('Ramp Downsell'));
            x.renewalDelta = nz(d.get('Renewal Uplift')) + nz(d.get('Renewal Decrease'));
            x.churn = nz(d.get('Churn'));
            x.net = x.newLogo + x.upsell + x.downsell + x.renewalDelta + x.churn;
            x.primaryMotion = (String) d.get('_primary');
            rows.add(x);
        }
        rows.sort();

        return new Map<String, Object>{
            'kpis' => new Map<String, Object>{
                'netNew' => newLogo + expansion + contraction + churn, 'newLogo' => newLogo,
                'newLogoOpp' => newLogoOpp, 'newLogoAdded' => newLogoAdded,
                'expansion' => expansion, 'contraction' => contraction, 'churn' => churn,
                'renewalFlatCount' => renewalFlatCount },
            'byMotion' => byMotion, 'bridge' => bridge, 'months' => months, 'deals' => rows,
            'lastRun' => lastRun() };
    }

    static Map<String, Object> step(String label, Decimal v) { return new Map<String, Object>{ 'label' => label, 'value' => v }; }

    static void addMonth(Map<String, Map<String, Decimal>> m, String key, String bucket, Decimal v) {
        if (!m.containsKey(key)) m.put(key, new Map<String, Decimal>());
        m.get(key).put(bucket, nz(m.get(key).get(bucket)) + v);
    }

    static void addDeal(Map<Id, Map<String, Object>> deals, Id opp, String motion, Decimal v) {
        if (!deals.containsKey(opp)) deals.put(opp, new Map<String, Object>());
        Map<String, Object> d = deals.get(opp);
        d.put(motion, nz(d.get(motion)) + v);
        Decimal best = d.containsKey('_primaryVal') ? (Decimal) d.get('_primaryVal') : -1;
        if (motion != 'Renewal Flat' && Math.abs(nz(d.get(motion))) > best) {
            d.put('_primaryVal', Math.abs(nz(d.get(motion)))); d.put('_primary', motion);
        }
    }

    public class DealRow implements Comparable {
        @AuraEnabled public Id oppId;
        @AuraEnabled public String oppName;
        @AuraEnabled public String oppUrl;
        @AuraEnabled public String accountName;
        @AuraEnabled public String oppType;
        @AuraEnabled public Date closeDate;
        @AuraEnabled public String primaryMotion;
        @AuraEnabled public Decimal newLogo;
        @AuraEnabled public Decimal upsell;
        @AuraEnabled public Decimal downsell;
        @AuraEnabled public Decimal renewalDelta;
        @AuraEnabled public Decimal churn;
        @AuraEnabled public Decimal net;
        public Integer compareTo(Object o) {
            Decimal a = Math.abs(net), b = Math.abs(((DealRow) o).net);
            return a == b ? 0 : (a > b ? -1 : 1);
        }
    }

    // ---------- year-by-year ACV & commission ----------
    @AuraEnabled(cacheable=true)
    public static List<Quote> getQuotes(Id accountId) {
        String q = 'SELECT Id, Name, QuoteNumber, Account.Name, Opportunity.Name, StartDate, RLM_TermMonths__c, RRV_Total_ARR__c '
                 + 'FROM Quote WHERE Id IN (SELECT QuoteId FROM QuoteLineItem WHERE NetTotalPrice != null) '
                 + (accountId != null ? 'AND AccountId = :accountId ' : '')
                 + 'ORDER BY LastModifiedDate DESC LIMIT 100';
        return Database.query(q);
    }

    @AuraEnabled(cacheable=true)
    public static List<QuoteLineItem> getYearByYear(Id quoteId) {
        return [SELECT Id, Product2.Name, Product2.Family, SegmentName, StartDate, EndDate, Quantity, ListPrice, NetUnitPrice,
                       Discount, TotalLineAmount, NetTotalPrice, ParentQuoteLineItemId, QuoteAction.Type,
                       RRV_Contract_Year__c, RRV_Term_Months__c, RRV_Is_Partial_Year__c, RRV_List_Annual_Value__c,
                       RRV_Discount_Impact__c, RRV_Annual_Discount__c, RRV_Annualized_Net_ACV__c,
                       RRV_Prorated_Booked_Amount__c, RRV_Line_Motion__c, RRV_Commission_Basis__c
                FROM QuoteLineItem WHERE QuoteId = :quoteId
                ORDER BY SortOrder, LineNumber, StartDate LIMIT 2000];
    }

    // ---------- forecast ----------
    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getForecast(Id accountId) {
        String q = 'SELECT StageName stage, CALENDAR_YEAR(CloseDate) y, CALENDAR_QUARTER(CloseDate) qt, COUNT(Id) n, '
                 + 'SUM(RRV_Net_New_ARR__c) netNew, SUM(RRV_New_ARR__c) newArr, SUM(RRV_Uplift_ARR__c) uplift, '
                 + 'SUM(RRV_Renewed_ARR__c) renewed, SUM(RRV_Year1_ARR__c) y1, SUM(RRV_Year2_ARR__c) y2, '
                 + 'SUM(RRV_Year3_ARR__c) y3, SUM(Amount) amt, SUM(ExpectedRevenue) expected '
                 + 'FROM Opportunity WHERE IsClosed = false '
                 + (accountId != null ? 'AND AccountId = :accountId ' : '')
                 + 'GROUP BY StageName, CALENDAR_YEAR(CloseDate), CALENDAR_QUARTER(CloseDate) '
                 + 'ORDER BY CALENDAR_YEAR(CloseDate), CALENDAR_QUARTER(CloseDate), StageName';
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (AggregateResult ar : Database.query(q)) {
            out.add(new Map<String, Object>{
                'stage' => ar.get('stage'), 'quarter' => 'Q' + ar.get('qt') + ' ' + ar.get('y'), 'count' => ar.get('n'),
                'netNew' => nz(ar.get('netNew')), 'newArr' => nz(ar.get('newArr')), 'uplift' => nz(ar.get('uplift')),
                'renewed' => nz(ar.get('renewed')), 'y1' => nz(ar.get('y1')), 'y2' => nz(ar.get('y2')), 'y3' => nz(ar.get('y3')),
                'amount' => nz(ar.get('amt')), 'expected' => nz(ar.get('expected')) });
        }
        return out;
    }

    // ---------- refresh ----------
    @AuraEnabled
    public static String refresh() {
        return String.valueOf(RRV_RevenueMovementService.runAll());
    }

    @AuraEnabled
    public static String jobStatus(Id jobId) {
        return [SELECT Status FROM AsyncApexJob WHERE Id = :jobId].Status;
    }

    static Datetime lastRun() {
        List<AsyncApexJob> j = [SELECT CompletedDate FROM AsyncApexJob
                                WHERE ApexClass.Name = 'RRV_RevenueMovementService' AND JobType = 'BatchApex'
                                AND Status = 'Completed' ORDER BY CompletedDate DESC LIMIT 1];
        return j.isEmpty() ? null : j[0].CompletedDate;
    }
}
