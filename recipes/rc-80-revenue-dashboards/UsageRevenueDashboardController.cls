/**
 * Data provider for the usageRevenueDashboard LWC.
 * Usage actuals vs included allowance (UsageSummary + TransactionUsageEntitlement)
 * and monthly recurring revenue for lifecycle-managed subscription assets.
 */
public with sharing class UsageRevenueDashboardController {

    public class Option {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
        public Option(String label, String value) { this.label = label; this.value = value; }
    }

    public class UsageRow {
        @AuraEnabled public String key;
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public String resource;
        @AuraEnabled public String month;
        @AuraEnabled public String uom;
        @AuraEnabled public Decimal included = 0;
        @AuraEnabled public Decimal consumed = 0;
        @AuraEnabled public Decimal debited = 0;
        @AuraEnabled public Decimal overage = 0;
        @AuraEnabled public Decimal utilization; // fraction (1 = 100%); null when no allowance
        @AuraEnabled public Boolean overLimit = false;
        public Set<Id> entitlementIds = new Set<Id>();
    }

    public class MrrRow {
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public Decimal mrr = 0;
        @AuraEnabled public Integer subscriptions = 0;
    }

    public class MrrSummary {
        @AuraEnabled public Decimal totalMrr = 0;
        @AuraEnabled public Decimal arr = 0;
        @AuraEnabled public Integer activeSubscriptions = 0;
        @AuraEnabled public List<MrrRow> byAccount = new List<MrrRow>();
    }

    public class TrendPoint {
        @AuraEnabled public String month;
        @AuraEnabled public Decimal mrr = 0;
        public TrendPoint(String month, Decimal mrr) { this.month = month; this.mrr = mrr; }
    }

    // ---------- Public API ----------

    @AuraEnabled(cacheable=true)
    public static List<Option> getAccountOptions() {
        Map<Id, String> accts = new Map<Id, String>();
        for (Asset a : [SELECT AccountId, Account.Name FROM Asset
                        WHERE HasLifecycleManagement = true AND AccountId != null
                        WITH USER_MODE LIMIT 2000]) {
            accts.put(a.AccountId, a.Account.Name);
        }
        for (UsageSummary s : [SELECT AccountId, Account.Name FROM UsageSummary
                               WHERE AccountId != null WITH USER_MODE LIMIT 5000]) {
            accts.put(s.AccountId, s.Account.Name);
        }
        List<Option> opts = new List<Option>();
        for (Id id : accts.keySet()) opts.add(new Option(accts.get(id), id));
        opts = sortOptions(opts);
        opts.add(0, new Option('All accounts', ''));
        return opts;
    }

    @AuraEnabled(cacheable=true)
    public static List<UsageRow> getUsageRows(String accountId, Integer months) {
        Datetime windowStart = Datetime.newInstanceGmt(windowStartDate(months), Time.newInstance(0, 0, 0, 0));
        Id acct = toId(accountId);
        List<UsageSummary> summaries = acct == null
            ? [SELECT AccountId, Account.Name, StartDateTime, ConsumptionUnits, DebitedUnits, OverageUnits,
                      Uom.Name, UsageEntitlementBucket.UsageResource.Name,
                      UsageEntitlementBucket.TransactionUsageEntitlementId
               FROM UsageSummary WHERE StartDateTime >= :windowStart WITH USER_MODE LIMIT 10000]
            : [SELECT AccountId, Account.Name, StartDateTime, ConsumptionUnits, DebitedUnits, OverageUnits,
                      Uom.Name, UsageEntitlementBucket.UsageResource.Name,
                      UsageEntitlementBucket.TransactionUsageEntitlementId
               FROM UsageSummary WHERE StartDateTime >= :windowStart AND AccountId = :acct
               WITH USER_MODE LIMIT 10000];

        Set<Id> tueIds = new Set<Id>();
        for (UsageSummary s : summaries) {
            if (s.UsageEntitlementBucket != null && s.UsageEntitlementBucket.TransactionUsageEntitlementId != null) {
                tueIds.add(s.UsageEntitlementBucket.TransactionUsageEntitlementId);
            }
        }
        Map<Id, Decimal> allowance = new Map<Id, Decimal>();
        for (TransactionUsageEntitlement t : [SELECT Id, EntitlementQuantity FROM TransactionUsageEntitlement
                                              WHERE Id IN :tueIds WITH USER_MODE]) {
            allowance.put(t.Id, t.EntitlementQuantity);
        }

        Map<String, UsageRow> rows = new Map<String, UsageRow>();
        for (UsageSummary s : summaries) {
            String resource = (s.UsageEntitlementBucket != null && s.UsageEntitlementBucket.UsageResource != null)
                ? s.UsageEntitlementBucket.UsageResource.Name : 'Unknown resource';
            String month = monthKey(s.StartDateTime);
            String key = s.AccountId + '|' + resource + '|' + month;
            UsageRow r = rows.get(key);
            if (r == null) {
                r = new UsageRow();
                r.key = key;
                r.accountId = s.AccountId;
                r.accountName = s.Account != null ? s.Account.Name : '';
                r.resource = resource;
                r.month = month;
                r.uom = s.Uom != null ? s.Uom.Name : '';
                rows.put(key, r);
            }
            r.consumed += nz(s.ConsumptionUnits);
            r.debited += nz(s.DebitedUnits);
            r.overage += nz(s.OverageUnits);
            Id tue = s.UsageEntitlementBucket != null ? s.UsageEntitlementBucket.TransactionUsageEntitlementId : null;
            if (tue != null && !r.entitlementIds.contains(tue)) {
                r.entitlementIds.add(tue);
                r.included += nz(allowance.get(tue));
            }
        }
        List<UsageRow> result = rows.values();
        for (UsageRow r : result) finalizeRow(r);
        return sortUsage(result);
    }

    @AuraEnabled(cacheable=true)
    public static MrrSummary getMrrSummary(String accountId) {
        Id acct = toId(accountId);
        List<Asset> assets = acct == null
            ? [SELECT AccountId, Account.Name, CurrentMrr FROM Asset
               WHERE HasLifecycleManagement = true WITH USER_MODE LIMIT 5000]
            : [SELECT AccountId, Account.Name, CurrentMrr FROM Asset
               WHERE HasLifecycleManagement = true AND AccountId = :acct WITH USER_MODE LIMIT 5000];
        return summarizeMrr(assets);
    }

    @AuraEnabled(cacheable=true)
    public static List<TrendPoint> getMrrTrend(String accountId, Integer months) {
        Id acct = toId(accountId);
        List<AssetStatePeriod> periods = acct == null
            ? [SELECT StartDate, EndDate, Mrr FROM AssetStatePeriod
               WHERE Asset.HasLifecycleManagement = true WITH USER_MODE LIMIT 10000]
            : [SELECT StartDate, EndDate, Mrr FROM AssetStatePeriod
               WHERE Asset.HasLifecycleManagement = true AND Asset.AccountId = :acct WITH USER_MODE LIMIT 10000];
        return buildTrend(periods, windowStartDate(months), monthsOrDefault(months));
    }

    // ---------- Pure helpers (unit tested with in-memory data) ----------

    @TestVisible
    static void finalizeRow(UsageRow r) {
        if (r.included > 0) {
            r.utilization = (r.consumed / r.included).setScale(4);
            r.overLimit = r.consumed > r.included;
        } else {
            r.utilization = null;
            r.overLimit = r.consumed > 0;
        }
    }

    @TestVisible
    static MrrSummary summarizeMrr(List<Asset> assets) {
        MrrSummary s = new MrrSummary();
        Map<Id, MrrRow> byAcct = new Map<Id, MrrRow>();
        for (Asset a : assets) {
            Decimal mrr = nz(a.CurrentMrr);
            s.totalMrr += mrr;
            if (mrr > 0) s.activeSubscriptions++;
            MrrRow r = byAcct.get(a.AccountId);
            if (r == null) {
                r = new MrrRow();
                r.accountId = a.AccountId;
                r.accountName = a.Account != null ? a.Account.Name : '';
                byAcct.put(a.AccountId, r);
            }
            r.mrr += mrr;
            if (mrr > 0) r.subscriptions++;
        }
        s.arr = s.totalMrr * 12;
        List<MrrRow> rows = byAcct.values();
        // sort descending by MRR
        for (Integer i = 0; i < rows.size(); i++) {
            for (Integer j = i + 1; j < rows.size(); j++) {
                if (rows[j].mrr > rows[i].mrr) { MrrRow t = rows[i]; rows[i] = rows[j]; rows[j] = t; }
            }
        }
        s.byAccount = rows;
        return s;
    }

    @TestVisible
    static List<TrendPoint> buildTrend(List<AssetStatePeriod> periods, Date firstMonth, Integer months) {
        List<TrendPoint> points = new List<TrendPoint>();
        for (Integer i = 0; i < months; i++) {
            Date mStart = firstMonth.addMonths(i);
            Date mEnd = mStart.addMonths(1).addDays(-1);
            Decimal total = 0;
            for (AssetStatePeriod p : periods) {
                Date ps = p.StartDate == null ? null : p.StartDate.dateGmt();
                Date pe = p.EndDate == null ? null : p.EndDate.dateGmt();
                if (overlaps(ps, pe, mStart, mEnd)) total += nz(p.Mrr);
            }
            points.add(new TrendPoint(monthKey(mStart), total));
        }
        return points;
    }

    @TestVisible
    static Boolean overlaps(Date ps, Date pe, Date mStart, Date mEnd) {
        if (ps == null || ps > mEnd) return false;
        return pe == null || pe >= mStart;
    }

    @TestVisible
    static Integer monthsOrDefault(Integer months) {
        return (months == null || months < 1 || months > 24) ? 6 : months;
    }

    @TestVisible
    static Date windowStartDate(Integer months) {
        Date first = Date.today().toStartOfMonth();
        return first.addMonths(-(monthsOrDefault(months) - 1));
    }

    @TestVisible
    static String monthKey(Datetime dt) {
        return dt == null ? '' : dt.formatGmt('yyyy-MM');
    }

    @TestVisible
    static String monthKey(Date d) {
        return d == null ? '' : String.valueOf(d.year()) + '-' + String.valueOf(d.month()).leftPad(2, '0');
    }

    @TestVisible
    static Decimal nz(Decimal d) { return d == null ? 0 : d; }

    @TestVisible
    static Id toId(String s) {
        if (String.isBlank(s)) return null;
        try { return Id.valueOf(s); } catch (Exception e) { return null; }
    }

    static List<Option> sortOptions(List<Option> opts) {
        Map<String, Option> byLabel = new Map<String, Option>();
        for (Option o : opts) byLabel.put((o.label == null ? '' : o.label.toLowerCase()) + '|' + o.value, o);
        List<String> keys = new List<String>(byLabel.keySet());
        keys.sort();
        List<Option> out = new List<Option>();
        for (String k : keys) out.add(byLabel.get(k));
        return out;
    }

    static List<UsageRow> sortUsage(List<UsageRow> rows) {
        Map<String, UsageRow> byKey = new Map<String, UsageRow>();
        for (UsageRow r : rows) byKey.put(r.accountName + '|' + r.resource + '|' + r.month + '|' + r.accountId, r);
        List<String> keys = new List<String>(byKey.keySet());
        keys.sort();
        List<UsageRow> out = new List<UsageRow>();
        for (String k : keys) out.add(byKey.get(k));
        return out;
    }
}