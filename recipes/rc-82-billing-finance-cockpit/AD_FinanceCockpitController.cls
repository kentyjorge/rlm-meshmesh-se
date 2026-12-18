/**
 * Finance Cockpit and Account Billing Summary data (Revenue Cloud billing + quote-to-cash objects + mock ERP GL).
 * Read-only, with sharing. Volumes in a demo org are small, so rows are aggregated in Apex.
 * Scope: accounts with a sales channel (AD_Sales_Channel__c), optionally filtered to one channel.
 */
public with sharing class AD_FinanceCockpitController {

    public class Kpi {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public Decimal value;
        @AuraEnabled public String format;   // currency | number | days
        @AuraEnabled public String note;
        @AuraEnabled public Integer count;
        @AuraEnabled public String period;       // the window the value covers, e.g. "Dec 8, 2025 - Dec 7, 2026" or "As of Dec 7, 2026"
        @AuraEnabled public Decimal priorValue;  // same window a year earlier (company-wide only)
        @AuraEnabled public String priorLabel;
        @AuraEnabled public Decimal yoyPct;
        Kpi withPeriod(String p) { this.period = p; return this; }
        Kpi withPrior(Decimal prior, String lbl) {
            if (prior == null) return this;
            this.priorValue = prior.setScale(2); this.priorLabel = lbl;
            this.yoyPct = prior == 0 ? null : ((value - prior) / prior.abs() * 100).setScale(1);
            return this;
        }
        Kpi(String key, String label, Decimal value, String format, String note, Integer count) {
            this.key = key; this.label = label; this.value = value == null ? 0 : value.setScale(2); this.format = format; this.note = note; this.count = count;
        }
    }

    public class Row {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public String sublabel;
        @AuraEnabled public Id recordId;
        @AuraEnabled public Id accountId;
        @AuraEnabled public Decimal value = 0;
        @AuraEnabled public Decimal value2 = 0;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public String status;
        @AuraEnabled public Date dt;
        @AuraEnabled public Date dt2;
        @AuraEnabled public Integer days;
        @AuraEnabled public String type;    // order type: New business | Amendment | Renewal | Reduction / cancellation
        @AuraEnabled public String po;      // purchase order number
    }

    public class AccountSummary {
        @AuraEnabled public Id accountId;
        @AuraEnabled public String name;
        @AuraEnabled public String channel;
        @AuraEnabled public String partnerName;
        @AuraEnabled public Id partnerId;
        @AuraEnabled public List<Kpi> kpis = new List<Kpi>();
        @AuraEnabled public List<Row> invoices = new List<Row>();
        @AuraEnabled public List<Row> payments = new List<Row>();
        @AuraEnabled public List<Row> credits = new List<Row>();
        @AuraEnabled public List<Row> aging = new List<Row>();
        @AuraEnabled public List<Row> usage = new List<Row>();
        @AuraEnabled public List<Row> erp = new List<Row>();
        @AuraEnabled public List<Row> customers = new List<Row>();   // partner/MSP: end customers rolled up
    }

    static final List<String> BUCKETS = new List<String>{ 'Current', '1-30 days', '31-60 days', '61-90 days', '90+ days' };

    // ---------- scope ----------
    public static Map<Id, Account> scopeAccounts(String channel) {
        if (String.isBlank(channel)) {
            return new Map<Id, Account>([SELECT Id, Name, AD_Sales_Channel__c, AD_Partner_Account__c, AD_Partner_Account__r.Name, ParentId
                                         FROM Account WHERE AD_Sales_Channel__c != null AND (NOT Name LIKE 'zz%') LIMIT 2000]);
        }
        return new Map<Id, Account>([SELECT Id, Name, AD_Sales_Channel__c, AD_Partner_Account__c, AD_Partner_Account__r.Name, ParentId
                                     FROM Account WHERE AD_Sales_Channel__c = :channel AND (NOT Name LIKE 'zz%') LIMIT 2000]);
    }

    static String bucketOf(Decimal daysOverdue) {
        Decimal d = daysOverdue == null ? 0 : daysOverdue;
        if (d <= 0) return BUCKETS[0];
        if (d <= 30) return BUCKETS[1];
        if (d <= 60) return BUCKETS[2];
        if (d <= 90) return BUCKETS[3];
        return BUCKETS[4];
    }

    static Decimal nz(Decimal d) { return d == null ? 0 : d; }

    // ---------- KPIs ----------
    @AuraEnabled(cacheable=true)
    public static List<Kpi> getKpis(String channel) {
        Map<Id, Account> accts = scopeAccounts(channel);
        Set<Id> ids = accts.keySet();
        Decimal mrr = 0, billings = 0, billed90 = 0, openAr = 0, overdue = 0, cash = 0, credits = 0, writeOffs = 0, unbilled = 0, drafts = 0, erpVar = 0;
        Integer openCount = 0, overdueCount = 0, draftCount = 0, unbilledCount = 0, erpCount = 0;
        for (Asset a : [SELECT CurrentMrr FROM Asset WHERE AccountId IN :ids AND CurrentMrr > 0]) mrr += nz(a.CurrentMrr);
        Date d90 = Date.today().addDays(-90);
        for (Invoice i : [SELECT Status, TotalAmount, TotalAmountWithTax, Balance, DaysInvoiceOverdue, InvoiceDate FROM Invoice WHERE BillingAccountId IN :ids AND Status IN ('Posted','Draft')]) {
            if (i.Status == 'Draft') { drafts += nz(i.TotalAmountWithTax); draftCount++; continue; }
            billings += nz(i.TotalAmount);
            if (i.InvoiceDate >= d90) billed90 += nz(i.TotalAmountWithTax);
            if (nz(i.Balance) > 0) {
                openAr += i.Balance; openCount++;
                if (nz(i.DaysInvoiceOverdue) > 0) { overdue += i.Balance; overdueCount++; }
            }
        }
        for (Payment p : [SELECT Amount FROM Payment WHERE AccountId IN :ids AND Status = 'Processed']) cash += nz(p.Amount);
        for (CreditMemo c : [SELECT TotalAmountWithTax, Category FROM CreditMemo WHERE BillingAccountId IN :ids AND Status = 'Posted']) {
            if (c.Category == 'InvoiceWriteOff') writeOffs += nz(c.TotalAmountWithTax); else credits += nz(c.TotalAmountWithTax);
        }
        for (BillingSchedule b : [SELECT PendingAmount FROM BillingSchedule WHERE BillingAccountId IN :ids AND Status = 'ReadyForInvoicing'
                                  AND PendingAmount > 0 AND NextBillingDate < TODAY AND NextBillingDate >= :d90]) {
            unbilled += nz(b.PendingAmount); unbilledCount++;
        }
        for (AD_ERP_GL_Entry__c e : [SELECT Variance__c, Sync_Status__c FROM AD_ERP_GL_Entry__c WHERE Sync_Status__c != 'Synced' AND (Account__c IN :ids OR Account__c = null)]) {
            erpVar += nz(e.Variance__c);
        }
        List<AggregateResult> ec = [SELECT COUNT_DISTINCT(SF_Document_Number__c) c FROM AD_ERP_GL_Entry__c WHERE Sync_Status__c != 'Synced' AND (Account__c IN :ids OR Account__c = null)];
        erpCount = ec.isEmpty() ? 0 : Integer.valueOf(ec[0].get('c'));
        Decimal dso = billed90 == 0 ? 0 : (openAr / billed90 * 90);
        Decimal bookings = 0, backlog = 0, billings12 = 0, cash12 = 0; Integer orderCount = 0;
        Date today = Date.today(), yearAgo = today.addMonths(-12).addDays(1);
        Datetime yearAgoDt = Datetime.newInstanceGmt(yearAgo, Time.newInstance(0, 0, 0, 0));
        for (Order o : [SELECT TotalAmount FROM Order WHERE AccountId IN :ids AND Status = 'Activated' AND EffectiveDate >= :yearAgo AND EffectiveDate <= :today]) { bookings += nz(o.TotalAmount); orderCount++; }
        for (Invoice i : [SELECT TotalAmount FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Posted' AND InvoiceDate >= :yearAgo AND InvoiceDate <= :today]) billings12 += nz(i.TotalAmount);
        for (Payment p : [SELECT Amount FROM Payment WHERE AccountId IN :ids AND Status = 'Processed' AND EffectiveDate >= :yearAgoDt]) cash12 += nz(p.Amount);
        for (BillingSchedule b : [SELECT PendingAmount FROM BillingSchedule WHERE BillingAccountId IN :ids AND PendingAmount > 0 AND Status = 'ReadyForInvoicing']) backlog += nz(b.PendingAmount);
        String l12 = fmtDate(yearAgo) + ' - ' + fmtDate(today), asNow = 'As of ' + fmtDate(today), d90s = fmtDate(d90) + ' - ' + fmtDate(today);
        // company-wide: 12-month flows and their year-over-year come from the monthly series (trailing 12 complete months,
        // which spans the legacy ERP history and Revenue Cloud); a channel view uses live Revenue Cloud records only.
        Boolean yoy = String.isBlank(channel);
        Date m = today.toStartOfMonth();
        Decimal pyAr = null; Map<String, Decimal> py = new Map<String, Decimal>();
        String pyLbl = fmtMonth(m.addMonths(-24)) + ' - ' + fmtMonth(m.addMonths(-13));
        if (yoy) {
            Map<String, Decimal> cy = seriesSum(m.addMonths(-12), m.addMonths(-1));
            if (cy.containsKey('Billings')) {
                l12 = fmtMonth(m.addMonths(-12)) + ' - ' + fmtMonth(m.addMonths(-1));
                bookings = cy.get('Bookings'); billings12 = cy.get('Billings'); cash12 = cy.get('Cash collected'); orderCount = null;
                py = seriesSum(m.addMonths(-24), m.addMonths(-13));
            }
            pyAr = seriesAt('AR month-end', m.addMonths(-12));
        }
        return new List<Kpi>{
            new Kpi('bookings', 'Bookings (12 mo)', bookings, 'currency', 'Activated orders by start date', orderCount).withPeriod(l12).withPrior(py.get('Bookings'), pyLbl),
            new Kpi('backlog', 'Backlog', backlog, 'currency', 'Booked, not yet billed', null).withPeriod(asNow),
            new Kpi('creditsPending', 'Credits to process', pendingCredits(ids), 'currency', 'Negative billing from amendments and cancellations', null).withPeriod(asNow),
            new Kpi('arr', 'ARR', mrr * 12, 'currency', 'Current MRR x 12 on active assets', null).withPeriod(asNow),
            new Kpi('mrr', 'MRR', mrr, 'currency', 'Monthly recurring revenue', null).withPeriod(asNow),
            new Kpi('billings', 'Billings (12 mo)', billings12, 'currency', 'Posted invoices, net of tax', null).withPeriod(l12).withPrior(py.get('Billings'), pyLbl),
            new Kpi('cash', 'Cash collected (12 mo)', cash12, 'currency', 'Processed payments', null).withPeriod(l12).withPrior(py.get('Cash collected'), pyLbl),
            new Kpi('openAr', 'Open AR', openAr, 'currency', 'Posted invoices with a balance', openCount).withPeriod(asNow).withPrior(pyAr, fmtMonth(m.addMonths(-12)) + ' month-end'),
            new Kpi('overdue', 'Overdue AR', overdue, 'currency', 'Past due date', overdueCount).withPeriod(asNow),
            new Kpi('dso', 'DSO', dso, 'days', 'Open AR / last 90 days billings x 90', null).withPeriod(d90s),
            new Kpi('unbilled', 'Overdue to bill', unbilled, 'currency', 'Ready to invoice, past next billing date (90 days)', unbilledCount).withPeriod(d90s),
            new Kpi('prebill', 'Pre-bill (drafts)', drafts, 'currency', 'Draft invoices awaiting posting', draftCount).withPeriod(asNow),
            new Kpi('credits', 'Credits', credits, 'currency', 'Posted credit memos', null).withPeriod('All posted to ' + fmtDate(today)),
            new Kpi('writeoffs', 'Write-offs', writeOffs, 'currency', 'Bad debt written off', null).withPeriod('All posted to ' + fmtDate(today)),
            new Kpi('erp', 'ERP variance', erpVar, 'currency', 'Salesforce vs NetSuite exceptions', erpCount).withPeriod('Open exceptions, ' + fmtDate(today))
        };
    }

    // ---------- dates and the monthly series ----------
    static final List<String> MON = new List<String>{ 'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec' };
    static String fmtDate(Date d) { return d == null ? '' : MON[d.month() - 1] + ' ' + d.day() + ', ' + d.year(); }
    static String fmtMonth(Date d) { return d == null ? '' : MON[d.month() - 1] + ' ' + d.year(); }

    /** Actuals summed per metric over whole months [fromMonth, toMonth]. */
    static Map<String, Decimal> seriesSum(Date fromMonth, Date toMonth) {
        Map<String, Decimal> out = new Map<String, Decimal>();
        for (AggregateResult r : [SELECT Metric__c m, SUM(Amount__c) s FROM AD_Finance_Monthly__c WHERE Scenario__c = 'Actual'
                                  AND Month__c >= :fromMonth AND Month__c <= :toMonth GROUP BY Metric__c]) {
            out.put((String) r.get('m'), (Decimal) r.get('s'));
        }
        return out;
    }
    static Decimal seriesAt(String metric, Date month) {
        Decimal t = null;
        for (AD_Finance_Monthly__c r : [SELECT Amount__c FROM AD_Finance_Monthly__c WHERE Scenario__c = 'Actual' AND Metric__c = :metric AND Month__c = :month]) t = (t == null ? 0 : t) + r.Amount__c;
        return t;
    }

    // ---------- breakdown: channel -> partner -> account ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getBreakdown(String metric, String groupBy, String channel, Id partnerId) {
        Map<Id, Account> accts = scopeAccounts(channel);
        if (partnerId != null) {
            Map<Id, Account> f = new Map<Id, Account>();
            for (Account a : accts.values()) if (a.AD_Partner_Account__c == partnerId) f.put(a.Id, a);
            accts = f;
        }
        Map<Id, Decimal> byAcct = valueByAccount(metric, accts.keySet());
        Map<String, Row> out = new Map<String, Row>();
        for (Id aid : byAcct.keySet()) {
            Account a = accts.get(aid);
            if (a == null) continue;
            String key; String label; Id rid;
            if (groupBy == 'channel') { key = a.AD_Sales_Channel__c; label = key; }
            else if (groupBy == 'partner') { key = a.AD_Partner_Account__c == null ? 'none' : a.AD_Partner_Account__c; label = a.AD_Partner_Account__c == null ? 'No partner (direct)' : a.AD_Partner_Account__r.Name; rid = a.AD_Partner_Account__c; }
            else { key = a.Id; label = a.Name; rid = a.Id; }
            Row r = out.get(key);
            if (r == null) { r = new Row(); r.key = key; r.label = label; r.recordId = rid; r.sublabel = a.AD_Sales_Channel__c; out.put(key, r); }
            r.value += byAcct.get(aid); r.count++;
        }
        List<Row> rows = out.values();
        sortDesc(rows);
        return rows;
    }

    static Map<Id, Decimal> valueByAccount(String metric, Set<Id> ids) {
        Map<Id, Decimal> m = new Map<Id, Decimal>();
        if (metric == 'bookings') {
            Date yearAgo = Date.today().addMonths(-12);
            for (Order o : [SELECT AccountId, TotalAmount FROM Order WHERE AccountId IN :ids AND Status = 'Activated' AND EffectiveDate >= :yearAgo]) add(m, o.AccountId, o.TotalAmount);
        } else if (metric == 'backlog') {
            for (BillingSchedule b : [SELECT BillingAccountId, PendingAmount FROM BillingSchedule WHERE BillingAccountId IN :ids AND PendingAmount > 0 AND Status = 'ReadyForInvoicing']) add(m, b.BillingAccountId, b.PendingAmount);
        } else if (metric == 'arr' || metric == 'mrr') {
            for (Asset a : [SELECT AccountId, CurrentMrr FROM Asset WHERE AccountId IN :ids AND CurrentMrr > 0]) add(m, a.AccountId, nz(a.CurrentMrr) * (metric == 'arr' ? 12 : 1));
        } else if (metric == 'cash') {
            for (Payment p : [SELECT AccountId, Amount FROM Payment WHERE AccountId IN :ids AND Status = 'Processed']) add(m, p.AccountId, p.Amount);
        } else if (metric == 'credits' || metric == 'writeoffs') {
            for (CreditMemo c : [SELECT BillingAccountId, TotalAmountWithTax, Category FROM CreditMemo WHERE BillingAccountId IN :ids AND Status = 'Posted']) {
                if ((metric == 'writeoffs') == (c.Category == 'InvoiceWriteOff')) add(m, c.BillingAccountId, c.TotalAmountWithTax);
            }
        } else if (metric == 'unbilled') {
            Date d90 = Date.today().addDays(-90);
            for (BillingSchedule b : [SELECT BillingAccountId, PendingAmount FROM BillingSchedule WHERE BillingAccountId IN :ids AND Status = 'ReadyForInvoicing' AND PendingAmount > 0 AND NextBillingDate < TODAY AND NextBillingDate >= :d90]) add(m, b.BillingAccountId, b.PendingAmount);
        } else if (metric == 'erp') {
            for (AD_ERP_GL_Entry__c e : [SELECT Account__c, Variance__c FROM AD_ERP_GL_Entry__c WHERE Sync_Status__c != 'Synced' AND Account__c IN :ids]) add(m, e.Account__c, nz(e.Variance__c));
        } else {
            for (Invoice i : [SELECT BillingAccountId, Status, TotalAmount, TotalAmountWithTax, Balance, DaysInvoiceOverdue FROM Invoice WHERE BillingAccountId IN :ids AND Status IN ('Posted','Draft')]) {
                if (metric == 'prebill') { if (i.Status == 'Draft') add(m, i.BillingAccountId, i.TotalAmountWithTax); continue; }
                if (i.Status != 'Posted') continue;
                if (metric == 'billings') add(m, i.BillingAccountId, i.TotalAmount);
                else if ((metric == 'openAr' || metric == 'dso') && nz(i.Balance) > 0) add(m, i.BillingAccountId, i.Balance);
                else if (metric == 'overdue' && nz(i.Balance) > 0 && nz(i.DaysInvoiceOverdue) > 0) add(m, i.BillingAccountId, i.Balance);
            }
        }
        return m;
    }

    static void add(Map<Id, Decimal> m, Id k, Decimal v) { if (k != null) m.put(k, (m.containsKey(k) ? m.get(k) : 0) + nz(v)); }

    static void sortDesc(List<Row> rows) {
        for (Integer i = 1; i < rows.size(); i++) {
            Row x = rows[i]; Integer j = i - 1;
            while (j >= 0 && rows[j].value < x.value) { rows[j + 1] = rows[j]; j--; }
            rows[j + 1] = x;
        }
    }

    // ---------- AR aging ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getAging(String channel) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Map<String, Row> b = new Map<String, Row>();
        for (String s : BUCKETS) { Row r = new Row(); r.key = s; r.label = s; b.put(s, r); }
        for (Invoice i : [SELECT Balance, DaysInvoiceOverdue FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Posted' AND Balance > 0]) {
            Row r = b.get(bucketOf(i.DaysInvoiceOverdue)); r.value += i.Balance; r.count++;
        }
        return b.values();
    }

    @AuraEnabled(cacheable=true)
    public static List<Row> getAgingInvoices(String channel, String bucket) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        List<Row> rows = new List<Row>();
        for (Invoice i : [SELECT Id, DocumentNumber, InvoiceNumber, BillingAccountId, BillingAccount.Name, DueDate, Balance, DaysInvoiceOverdue FROM Invoice
                          WHERE BillingAccountId IN :ids AND Status = 'Posted' AND Balance > 0 ORDER BY DaysInvoiceOverdue DESC]) {
            if (String.isNotBlank(bucket) && bucketOf(i.DaysInvoiceOverdue) != bucket) continue;
            Row r = new Row(); r.recordId = i.Id; r.accountId = i.BillingAccountId; r.label = i.InvoiceNumber != null ? i.InvoiceNumber : i.DocumentNumber; r.sublabel = i.BillingAccount.Name;
            r.value = i.Balance; r.dt = i.DueDate; r.days = i.DaysInvoiceOverdue == null ? 0 : Integer.valueOf(i.DaysInvoiceOverdue); r.status = bucketOf(i.DaysInvoiceOverdue);
            rows.add(r);
        }
        return rows;
    }

    // ---------- ARR movement ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getArrMovement(String channel) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Map<String, Row> m = new Map<String, Row>();
        for (AssetAction a : [SELECT CategoryEnum, MrrChange FROM AssetAction WHERE Asset.AccountId IN :ids]) {
            String k = a.CategoryEnum == null ? 'Other' : a.CategoryEnum;
            Row r = m.get(k); if (r == null) { r = new Row(); r.key = k; r.label = k; m.put(k, r); }
            r.value += nz(a.MrrChange) * 12; r.count++;
        }
        List<Row> rows = m.values(); sortDesc(rows); return rows;
    }

    // ---------- unbilled / missing billing ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getUnbilled(String channel) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Date d90 = Date.today().addDays(-90);
        List<Row> rows = new List<Row>();
        for (BillingSchedule b : [SELECT Id, BillingScheduleNumber, BillingAccountId, BillingAccount.Name, Category, NextBillingDate, PendingAmount, Status FROM BillingSchedule
                                  WHERE BillingAccountId IN :ids AND Status = 'ReadyForInvoicing' AND PendingAmount > 0 AND NextBillingDate < TODAY AND NextBillingDate >= :d90
                                  ORDER BY PendingAmount DESC LIMIT 200]) {
            Row r = new Row(); r.recordId = b.Id; r.accountId = b.BillingAccountId; r.label = b.BillingAccount.Name; r.sublabel = b.BillingScheduleNumber + ' · ' + b.Category;
            r.value = b.PendingAmount; r.dt = b.NextBillingDate; r.status = 'Overdue to bill'; rows.add(r);
        }
        for (Invoice i : [SELECT Id, DocumentNumber, BillingAccountId, BillingAccount.Name, InvoiceDate, TotalAmountWithTax FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Draft' ORDER BY TotalAmountWithTax DESC LIMIT 100]) {
            Row r = new Row(); r.recordId = i.Id; r.accountId = i.BillingAccountId; r.label = i.BillingAccount.Name; r.sublabel = i.DocumentNumber + ' · draft invoice';
            r.value = i.TotalAmountWithTax; r.dt = i.InvoiceDate; r.status = 'Pre-bill (draft)'; rows.add(r);
        }
        return rows;
    }

    // ---------- ERP reconciliation ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getErpExceptions() {
        List<Row> rows = new List<Row>();
        Set<String> seen = new Set<String>();
        for (AD_ERP_GL_Entry__c e : [SELECT SF_Document_Id__c, SF_Document_Number__c, ERP_Document_Number__c, Account__r.Name, Period__c, Source_Type__c, Sync_Status__c,
                                     SF_Amount__c, Variance__c, Memo__c FROM AD_ERP_GL_Entry__c WHERE Sync_Status__c != 'Synced' ORDER BY SF_Amount__c DESC NULLS LAST]) {
            if (seen.contains(e.SF_Document_Number__c)) continue;
            seen.add(e.SF_Document_Number__c);
            Row r = new Row();
            r.recordId = String.isBlank(e.SF_Document_Id__c) ? null : Id.valueOf(e.SF_Document_Id__c);
            r.label = e.SF_Document_Number__c; r.sublabel = (e.Account__r == null ? '' : e.Account__r.Name) + ' · ' + e.Source_Type__c + ' · ERP ' + (e.ERP_Document_Number__c == null ? 'none' : e.ERP_Document_Number__c) + ' · ' + e.Period__c;
            r.status = e.Sync_Status__c; r.value = nz(e.SF_Amount__c); r.value2 = nz(e.Variance__c); r.key = e.Memo__c;
            rows.add(r);
        }
        return rows;
    }

    @AuraEnabled(cacheable=true)
    public static List<Row> getErpByPeriod() {
        Map<String, Row> m = new Map<String, Row>();
        for (AD_ERP_GL_Entry__c e : [SELECT Period__c, GL_Account_Code__c, Debit__c, Credit__c, SF_Amount__c, Source_Type__c FROM AD_ERP_GL_Entry__c ORDER BY Period__c]) {
            Row r = m.get(e.Period__c); if (r == null) { r = new Row(); r.key = e.Period__c; r.label = e.Period__c; m.put(e.Period__c, r); }
            if (e.Source_Type__c == 'Invoice' && e.GL_Account_Code__c == '1200') { r.value += nz(e.SF_Amount__c); r.value2 += nz(e.Debit__c); r.count++; }
        }
        return m.values();   // value = Salesforce invoiced, value2 = ERP AR debits
    }

    // ---------- account detail ----------
    @AuraEnabled(cacheable=true)
    public static AccountSummary getAccountSummary(Id accountId) {
        AccountSummary s = new AccountSummary();
        Account a = [SELECT Id, Name, AD_Sales_Channel__c, AD_Partner_Account__c, AD_Partner_Account__r.Name FROM Account WHERE Id = :accountId];
        s.accountId = a.Id; s.name = a.Name; s.channel = a.AD_Sales_Channel__c; s.partnerId = a.AD_Partner_Account__c;
        s.partnerName = a.AD_Partner_Account__r == null ? null : a.AD_Partner_Account__r.Name;
        // partner / MSP / parent: roll up end customers and child accounts
        Set<Id> ids = new Set<Id>{ a.Id };
        for (Account c : [SELECT Id, Name, AD_Sales_Channel__c FROM Account WHERE (AD_Partner_Account__c = :a.Id OR ParentId = :a.Id) AND Id != :a.Id ORDER BY Name LIMIT 200]) {
            ids.add(c.Id);
            Row r = new Row(); r.recordId = c.Id; r.label = c.Name; r.sublabel = c.AD_Sales_Channel__c; s.customers.add(r);
        }
        Map<Id, Decimal> arrByAcct = new Map<Id, Decimal>();
        Decimal mrr = 0;
        for (Asset x : [SELECT AccountId, CurrentMrr FROM Asset WHERE AccountId IN :ids AND CurrentMrr > 0]) { mrr += nz(x.CurrentMrr); add(arrByAcct, x.AccountId, nz(x.CurrentMrr) * 12); }
        Decimal openAr = 0, overdue = 0, billed = 0, unbilled = 0;
        Map<String, Row> aging = new Map<String, Row>();
        for (String b : BUCKETS) { Row r = new Row(); r.key = b; r.label = b; aging.put(b, r); }
        Date lastInvoice;
        Map<Id, Decimal> arByAcct = new Map<Id, Decimal>();
        for (Invoice i : [SELECT Id, DocumentNumber, InvoiceNumber, BillingAccountId, BillingAccount.Name, Status, InvoiceDate, DueDate, TotalAmountWithTax, TotalAmount, Balance, DaysInvoiceOverdue
                          FROM Invoice WHERE BillingAccountId IN :ids AND Status IN ('Posted','Draft','Voided') ORDER BY InvoiceDate DESC LIMIT 200]) {
            Row r = new Row(); r.recordId = i.Id; r.label = i.InvoiceNumber != null ? i.InvoiceNumber : i.DocumentNumber;
            r.sublabel = i.BillingAccountId == a.Id ? null : i.BillingAccount.Name;
            r.status = i.Status; r.dt = i.InvoiceDate; r.dt2 = i.DueDate; r.value = nz(i.TotalAmountWithTax); r.value2 = nz(i.Balance);
            r.days = i.DaysInvoiceOverdue == null ? 0 : Integer.valueOf(i.DaysInvoiceOverdue);
            s.invoices.add(r);
            if (i.Status == 'Posted') {
                billed += nz(i.TotalAmount);
                if (lastInvoice == null) lastInvoice = i.InvoiceDate;
                if (nz(i.Balance) > 0) {
                    openAr += i.Balance; add(arByAcct, i.BillingAccountId, i.Balance);
                    if (nz(i.DaysInvoiceOverdue) > 0) overdue += i.Balance;
                    Row ag = aging.get(bucketOf(i.DaysInvoiceOverdue)); ag.value += i.Balance; ag.count++;
                }
            }
        }
        for (Row c : s.customers) { c.value = arrByAcct.containsKey(c.recordId) ? arrByAcct.get(c.recordId) : 0; c.value2 = arByAcct.containsKey(c.recordId) ? arByAcct.get(c.recordId) : 0; }
        for (Payment p : [SELECT Id, PaymentNumber, Amount, Status, EffectiveDate, TotalApplied, TotalUnapplied FROM Payment WHERE AccountId IN :ids ORDER BY EffectiveDate DESC LIMIT 100]) {
            Row r = new Row(); r.recordId = p.Id; r.label = p.PaymentNumber; r.status = p.Status; r.dt = p.EffectiveDate == null ? null : p.EffectiveDate.date();
            r.value = nz(p.Amount); r.value2 = nz(p.TotalUnapplied); r.sublabel = 'Payment'; s.payments.add(r);
        }
        for (CreditMemo c : [SELECT Id, DocumentNumber, CreditMemoNumber, Status, Category, ReasonCode, EffectiveDate, CreditDate, TotalAmountWithTax FROM CreditMemo WHERE BillingAccountId IN :ids ORDER BY CreatedDate DESC LIMIT 100]) {
            Row r = new Row(); r.recordId = c.Id; r.label = c.CreditMemoNumber != null ? c.CreditMemoNumber : c.DocumentNumber; r.status = c.Status;
            r.sublabel = c.Category == 'InvoiceWriteOff' ? 'Write-off' : 'Credit memo' + (c.ReasonCode == null ? '' : ' · ' + c.ReasonCode);
            r.dt = c.EffectiveDate != null ? c.EffectiveDate : c.CreditDate; r.value = nz(c.TotalAmountWithTax); s.credits.add(r);
        }
        for (UsageBillingPeriodItem u : [SELECT Id, UsageBillingPeriodItemNum, UsageResource.Name, StartDateTime, TotalUsedQuantity, OverageQuantity, OverageAmount, Status FROM UsageBillingPeriodItem
                                         WHERE AccountId IN :ids ORDER BY StartDateTime DESC LIMIT 60]) {
            Row r = new Row(); r.recordId = u.Id; r.label = u.UsageResource == null ? u.UsageBillingPeriodItemNum : u.UsageResource.Name; r.status = u.Status;
            r.dt = u.StartDateTime == null ? null : u.StartDateTime.date(); r.value = nz(u.TotalUsedQuantity); r.value2 = nz(u.OverageAmount); s.usage.add(r);
            if (u.Status == 'ReadyForInvoicing') unbilled += nz(u.OverageAmount);
        }
        Decimal erpVar = 0;
        for (AD_ERP_GL_Entry__c e : [SELECT SF_Document_Id__c, SF_Document_Number__c, ERP_Document_Number__c, Period__c, GL_Account_Code__c, GL_Account_Name__c, Debit__c, Credit__c, Sync_Status__c, Variance__c, Memo__c
                                     FROM AD_ERP_GL_Entry__c WHERE Account__c IN :ids ORDER BY Period__c DESC, SF_Document_Number__c LIMIT 300]) {
            Row r = new Row(); r.label = e.SF_Document_Number__c; r.sublabel = e.GL_Account_Code__c + ' ' + e.GL_Account_Name__c + ' · ' + e.Period__c + ' · ERP ' + (e.ERP_Document_Number__c == null ? 'none' : e.ERP_Document_Number__c);
            r.recordId = String.isBlank(e.SF_Document_Id__c) ? null : Id.valueOf(e.SF_Document_Id__c);
            r.value = nz(e.Debit__c); r.value2 = nz(e.Credit__c); r.status = e.Sync_Status__c; r.key = e.Memo__c; s.erp.add(r);
            if (e.Sync_Status__c != 'Synced') erpVar += nz(e.Variance__c);
        }
        s.aging = aging.values();
        s.kpis.add(new Kpi('arr', 'ARR', mrr * 12, 'currency', s.customers.isEmpty() ? 'Active assets' : 'Including ' + s.customers.size() + ' end customers', null));
        s.kpis.add(new Kpi('billings', 'Billed to date', billed, 'currency', 'Posted invoices, net of tax', null));
        s.kpis.add(new Kpi('openAr', 'Open AR', openAr, 'currency', 'Unpaid balance', null));
        s.kpis.add(new Kpi('overdue', 'Overdue', overdue, 'currency', 'Past due date', null));
        s.kpis.add(new Kpi('unbilled', 'Usage to bill', unbilled, 'currency', 'Rated overage not yet invoiced', null));
        s.kpis.add(new Kpi('erp', 'ERP variance', erpVar, 'currency', lastInvoice == null ? 'No posted invoices' : 'Last invoice ' + lastInvoice.format(), null));
        return s;
    }

    @AuraEnabled(cacheable=true)
    public static List<Row> getInvoiceLines(Id invoiceId) {
        List<Row> rows = new List<Row>();
        for (InvoiceLine l : [SELECT Id, Name, Product2.Name, Quantity, UnitPrice, ChargeAmount, TaxAmount, InvoiceLineStartDate, InvoiceLineEndDate, IsUsageBasedInvoiceLine
                              FROM InvoiceLine WHERE InvoiceId = :invoiceId ORDER BY ChargeAmount DESC LIMIT 200]) {
            Row r = new Row(); r.recordId = l.Id; r.label = l.Product2 == null ? l.Name : l.Product2.Name;
            r.sublabel = (l.IsUsageBasedInvoiceLine ? 'Usage · ' : '') + 'Qty ' + (l.Quantity == null ? 0 : l.Quantity.setScale(0)) + ' x ' + (l.UnitPrice == null ? 0 : l.UnitPrice.setScale(2));
            r.value = nz(l.ChargeAmount); r.value2 = nz(l.TaxAmount); r.dt = l.InvoiceLineStartDate; r.dt2 = l.InvoiceLineEndDate; rows.add(r);
        }
        return rows;
    }

    // ---------- trends (monthly) ----------
    public class MonthPoint {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public Decimal subscription = 0;
        @AuraEnabled public Decimal usage = 0;
        @AuraEnabled public Decimal services = 0;
        @AuraEnabled public Decimal trueup = 0;
        @AuraEnabled public Decimal billed = 0;
        @AuraEnabled public Decimal cash = 0;
        @AuraEnabled public Decimal bookings = 0;
        @AuraEnabled public Decimal arr = 0;
        @AuraEnabled public Integer invoices = 0;
    }

    static String mkey(Date d) { return d.year() + '-' + String.valueOf(d.month()).leftPad(2, '0'); }

    @AuraEnabled(cacheable=true)
    public static List<MonthPoint> getTrends(String channel, Integer months) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Integer n = months == null || months < 3 ? 7 : Math.min(months, 24);
        Date first = Date.today().toStartOfMonth().addMonths(-(n - 1));
        List<String> names = new List<String>{ 'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec' };
        Map<String, MonthPoint> m = new Map<String, MonthPoint>();
        List<MonthPoint> out = new List<MonthPoint>();
        for (Integer i = 0; i < n; i++) {
            Date d = first.addMonths(i);
            MonthPoint p = new MonthPoint(); p.key = mkey(d); p.label = names[d.month() - 1] + (d.month() == 1 || i == 0 ? ' ' + String.valueOf(d.year()).right(2) : '');
            m.put(p.key, p); out.add(p);
        }
        for (InvoiceLine l : [SELECT Invoice.InvoiceDate, ChargeAmount, IsUsageBasedInvoiceLine, Product2.Family, Product2.Name FROM InvoiceLine
                              WHERE Invoice.BillingAccountId IN :ids AND Invoice.Status = 'Posted' AND Invoice.InvoiceDate >= :first LIMIT 5000]) {
            MonthPoint p = m.get(mkey(l.Invoice.InvoiceDate)); if (p == null) continue;
            Decimal v = nz(l.ChargeAmount);
            String pname = l.Product2 == null ? '' : l.Product2.Name;
            if (pname.contains('Commit')) p.trueup += v;
            else if (l.IsUsageBasedInvoiceLine) p.usage += v;
            else if (l.Product2 != null && l.Product2.Family == 'Services') p.services += v;
            else p.subscription += v;
            p.billed += v;
        }
        for (Invoice i : [SELECT InvoiceDate FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Posted' AND InvoiceDate >= :first]) {
            MonthPoint p = m.get(mkey(i.InvoiceDate)); if (p != null) p.invoices++;
        }
        for (Payment p : [SELECT EffectiveDate, Amount FROM Payment WHERE AccountId IN :ids AND Status = 'Processed' AND EffectiveDate != null]) {
            MonthPoint x = m.get(mkey(p.EffectiveDate.date())); if (x != null) x.cash += nz(p.Amount);
        }
        for (Order o : [SELECT EffectiveDate, TotalAmount FROM Order WHERE AccountId IN :ids AND Status = 'Activated' AND EffectiveDate >= :first]) {
            MonthPoint x = m.get(mkey(o.EffectiveDate)); if (x != null) x.bookings += nz(o.TotalAmount);
        }
        List<AssetStatePeriod> asp = [SELECT StartDate, EndDate, Mrr FROM AssetStatePeriod WHERE Asset.AccountId IN :ids AND Mrr > 0 LIMIT 5000];
        for (Integer i = 0; i < n; i++) {
            Datetime monthEnd = Datetime.newInstanceGmt(first.addMonths(i + 1).addDays(-1), Time.newInstance(12, 0, 0, 0));
            Decimal mrr = 0;
            for (AssetStatePeriod a : asp) if (a.StartDate <= monthEnd && (a.EndDate == null || a.EndDate >= monthEnd)) mrr += nz(a.Mrr);
            out[i].arr = mrr * 12;
        }
        return out;
    }

    // ---------- rates for ring gauges ----------
    @AuraEnabled(cacheable=true)
    public static Map<String, Decimal> getRates(String channel) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Decimal billedTax = 0, applied = 0, openAr = 0, current = 0;
        for (Invoice i : [SELECT TotalAmountWithTax, NetPaymentsApplied, Balance, DaysInvoiceOverdue FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Posted']) {
            billedTax += nz(i.TotalAmountWithTax); applied += nz(i.NetPaymentsApplied);
            if (nz(i.Balance) > 0) { openAr += i.Balance; if (nz(i.DaysInvoiceOverdue) <= 0) current += i.Balance; }
        }
        Set<String> docs = new Set<String>(), bad = new Set<String>();
        for (AD_ERP_GL_Entry__c e : [SELECT SF_Document_Number__c, Sync_Status__c FROM AD_ERP_GL_Entry__c WHERE Account__c IN :ids OR Account__c = null]) {
            docs.add(e.SF_Document_Number__c); if (e.Sync_Status__c != 'Synced') bad.add(e.SF_Document_Number__c);
        }
        Decimal used = 0, over = 0;
        for (UsageBillingPeriodItem u : [SELECT TotalUsedQuantity, OverageQuantity FROM UsageBillingPeriodItem WHERE AccountId IN :ids]) { used += nz(u.TotalUsedQuantity); over += nz(u.OverageQuantity); }
        return new Map<String, Decimal>{
            'collection' => billedTax == 0 ? 0 : (applied / billedTax * 100).setScale(1),
            'current' => openAr == 0 ? 100 : (current / openAr * 100).setScale(1),
            'erpMatch' => docs.isEmpty() ? 100 : ((docs.size() - bad.size()) * 100.0 / docs.size()).setScale(1),
            'overage' => used == 0 ? 0 : (over / used * 100).setScale(1)
        };
    }

    // ---------- bookings to billing ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getBookings(String channel) {
        Set<Id> ids = scopeAccounts(channel).keySet();
        Map<Id, Order> orders = new Map<Id, Order>([SELECT Id, OrderNumber, AccountId, Account.Name, EffectiveDate, ActivatedDate, TotalAmount, PoNumber, OriginalActionType, OriginalOrderId FROM Order
                                                    WHERE AccountId IN :ids AND Status = 'Activated' ORDER BY EffectiveDate DESC LIMIT 300]);
        Map<Id, Decimal> billed = new Map<Id, Decimal>(), pending = new Map<Id, Decimal>();
        Map<Id, Id> schedToOrder = new Map<Id, Id>();
        for (BillingSchedule b : [SELECT Id, ReferenceEntityId, BilledAmount, PendingAmount FROM BillingSchedule WHERE ReferenceEntityId IN :orders.keySet()]) {
            add(billed, b.ReferenceEntityId, b.BilledAmount); add(pending, b.ReferenceEntityId, b.PendingAmount); schedToOrder.put(b.Id, b.ReferenceEntityId);
        }
        Map<Id, Date> firstInv = new Map<Id, Date>();
        for (InvoiceLine l : [SELECT BillingScheduleId, Invoice.InvoiceDate FROM InvoiceLine WHERE BillingScheduleId IN :schedToOrder.keySet() AND Invoice.Status IN ('Posted','Draft') ORDER BY Invoice.InvoiceDate LIMIT 5000]) {
            Id oid = schedToOrder.get(l.BillingScheduleId);
            if (!firstInv.containsKey(oid)) firstInv.put(oid, l.Invoice.InvoiceDate);
        }
        List<Row> rows = new List<Row>();
        for (Order o : orders.values()) {
            Row r = new Row(); r.recordId = o.Id; r.accountId = o.AccountId; r.label = o.OrderNumber; r.sublabel = o.Account.Name;
            r.value = nz(o.TotalAmount); r.value2 = billed.containsKey(o.Id) ? billed.get(o.Id) : 0;
            Decimal p = pending.containsKey(o.Id) ? pending.get(o.Id) : 0;
            r.dt = o.EffectiveDate; r.dt2 = firstInv.get(o.Id);
            r.days = r.dt2 == null ? null : o.EffectiveDate.daysBetween(r.dt2);
            // a first invoice with nothing billed yet means the invoice is still a draft
            r.status = r.value2 <= 0 ? (r.dt2 != null ? 'Draft invoice' : (p > 0 ? 'Not invoiced' : 'No billing')) : (p > 0 ? 'Partially invoiced' : 'Fully invoiced');
            r.key = String.valueOf(p);
            r.type = AD_InvoiceAnalytics.orderType(o); r.po = o.PoNumber;
            rows.add(r);
        }
        return rows;
    }

    // ---------- links to the reports and dashboards ----------
    @AuraEnabled(cacheable=true)
    public static List<Row> getLinks() {
        List<Row> rows = new List<Row>();
        for (Dashboard d : [SELECT Id, Title, Description, FolderName FROM Dashboard
                            WHERE DeveloperName IN ('FA_Finance_Overview','FA_Accounting_Close','FA_Channel_Business','FA_Cash_Planning','BD_Billing_Collections','BD_Revenue_Product_Mix') ORDER BY Title]) {
            Row r = new Row(); r.recordId = d.Id; r.label = d.Title; r.sublabel = d.Description; r.status = 'Dashboard'; rows.add(r);
        }
        for (Folder f : [SELECT Id, Name, DeveloperName FROM Folder WHERE Type = 'Report' AND DeveloperName IN ('BD_Accounting_Reports','BD_Finance_Reports','BD_Channel_Reports','Revenue_Billing_Analytics') ORDER BY Name]) {
            Row r = new Row(); r.recordId = f.Id; r.label = f.Name; r.key = f.DeveloperName; r.status = 'Report folder';
            r.count = [SELECT COUNT() FROM Report WHERE OwnerId = :f.Id];
            rows.add(r);
        }
        return rows;
    }

    // ---------- report ids for drill-through from the cockpit ----------
    @AuraEnabled(cacheable=true)
    public static Map<String, Id> getReportIds() {
        Map<String, Id> m = new Map<String, Id>();
        for (Report r : [SELECT Id, Name FROM Report WHERE Name LIKE 'FA %' OR Name LIKE 'BD %' LIMIT 500]) m.put(r.Name, r.Id);
        return m;
    }

    // ---------- credits waiting to be processed (amendments, reductions, cancellations) ----------
    // key = 'credit'  -> work for the billing team: draft credit invoices to approve/post, posted credit memos not yet applied,
    //                    and negative billing for a period that was already invoiced (becomes a credit on the next run)
    // key = 'future'  -> negative billing for periods never invoiced: no credit, it just lowers future invoices
    static Decimal pendingCredits(Set<Id> ids) {
        Decimal t = 0;
        for (Row r : creditRows(ids)) { if (r.key == 'credit') t += nz(r.value); }
        return t;
    }

    @AuraEnabled(cacheable=true)
    public static List<Row> getPendingCredits(String channel) {
        return creditRows(scopeAccounts(channel).keySet());
    }

    static List<Row> creditRows(Set<Id> ids) {
        List<Row> rows = new List<Row>();
        // 1. draft credit invoices (need approval, then post -> credit memo applied to the open invoice)
        Set<Id> draftIds = new Set<Id>();
        for (Invoice i : [SELECT Id, DocumentNumber, BillingAccountId, BillingAccount.Name, InvoiceDate, TotalAmountWithTax, AD_Approval_Status__c,
                          (SELECT Product2.Name FROM InvoiceLines LIMIT 1)
                          FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Draft' AND TotalAmountWithTax < 0 ORDER BY InvoiceDate LIMIT 100]) {
            draftIds.add(i.Id);
            Row r = new Row(); r.key = 'credit'; r.recordId = i.Id; r.accountId = i.BillingAccountId; r.label = i.BillingAccount.Name;
            String prod = i.InvoiceLines.isEmpty() || i.InvoiceLines[0].Product2 == null ? '' : ' · ' + i.InvoiceLines[0].Product2.Name;
            r.sublabel = 'Draft credit ' + i.DocumentNumber + prod;
            r.type = 'Credit invoice';
            r.status = i.AD_Approval_Status__c == 'Approved' ? 'Approved · post it' : i.AD_Approval_Status__c == 'Pending Approval' ? 'Pending approval' : 'Needs approval';
            r.value = nz(i.TotalAmountWithTax); r.dt = i.InvoiceDate; r.dt2 = i.InvoiceDate;
            rows.add(r);
        }
        // 2. posted credit memos with credit left to apply
        for (CreditMemo c : [SELECT Id, DocumentNumber, CreditMemoNumber, BillingAccountId, BillingAccount.Name, Balance, CreditDate, EffectiveDate
                             FROM CreditMemo WHERE BillingAccountId IN :ids AND Status = 'Posted' AND Balance > 0 ORDER BY CreatedDate LIMIT 100]) {
            Row r = new Row(); r.key = 'credit'; r.recordId = c.Id; r.accountId = c.BillingAccountId; r.label = c.BillingAccount.Name;
            r.sublabel = 'Credit memo ' + (c.CreditMemoNumber != null ? c.CreditMemoNumber : c.DocumentNumber) + ' · not yet applied';
            r.type = 'Credit memo'; r.status = 'Apply to invoice';
            r.value = -nz(c.Balance); r.dt = c.EffectiveDate != null ? c.EffectiveDate : c.CreditDate; r.dt2 = r.dt;
            rows.add(r);
        }
        // 3. negative billing schedules not yet invoiced: credit if the original schedule already billed that period, otherwise a future reduction
        List<BillingSchedule> sched = [SELECT Id, BillingScheduleNumber, BillingAccountId, BillingAccount.Name, ReferenceEntityId, BillingScheduleGroup.ProductName,
                                       OriginalBillingSchedule.BilledAmount, OriginalBillingSchedule.BillingScheduleStartDate, OriginalBillingSchedule.BillingScheduleEndDate,
                                       BillingScheduleStartDate, BillingScheduleEndDate, NextBillingDate, PendingAmount FROM BillingSchedule
                                       WHERE BillingAccountId IN :ids AND Status = 'ReadyForInvoicing' AND PendingAmount < 0 ORDER BY BillingScheduleStartDate LIMIT 200];
        Set<Id> orderIds = new Set<Id>(), schedIds = new Set<Id>(), onDraft = new Set<Id>();
        for (BillingSchedule b : sched) { if (b.ReferenceEntityId != null) orderIds.add(b.ReferenceEntityId); schedIds.add(b.Id); }
        for (InvoiceLine l : [SELECT BillingScheduleId FROM InvoiceLine WHERE BillingScheduleId IN :schedIds AND InvoiceId IN :draftIds]) onDraft.add(l.BillingScheduleId);
        Map<Id, Order> orders = new Map<Id, Order>([SELECT Id, OrderNumber, OriginalActionType FROM Order WHERE Id IN :orderIds]);
        for (BillingSchedule b : sched) {
            if (onDraft.contains(b.Id)) continue;
            Order o = orders.get(b.ReferenceEntityId);
            BillingSchedule orig = b.OriginalBillingSchedule;
            Boolean inBilledPeriod = orig != null && nz(orig.BilledAmount) > 0 && b.BillingScheduleStartDate != null
                && orig.BillingScheduleStartDate <= b.BillingScheduleStartDate && orig.BillingScheduleEndDate >= b.BillingScheduleStartDate;
            Row r = new Row(); r.recordId = b.Id; r.accountId = b.BillingAccountId; r.label = b.BillingAccount.Name;
            r.key = inBilledPeriod ? 'credit' : 'future';
            String prod = b.BillingScheduleGroup == null || b.BillingScheduleGroup.ProductName == null ? '' : ' · ' + b.BillingScheduleGroup.ProductName;
            r.sublabel = (o == null ? b.BillingScheduleNumber : 'Order ' + o.OrderNumber) + prod;
            r.type = o != null && o.OriginalActionType == 'Cancel' ? 'Cancellation' : 'Amendment';
            r.status = inBilledPeriod ? 'Next invoice run' : r.type;
            r.value = nz(b.PendingAmount); r.dt = b.BillingScheduleStartDate; r.dt2 = b.NextBillingDate;
            rows.add(r);
        }
        return rows;
    }

    // ---------- per-account drill: which changes became credits, which simply lower future invoices ----------
    @AuraEnabled
    public static Map<String, Object> getCreditCheck(Id accountId) {
        List<BillingSchedule> neg = [SELECT Id, Status, BillingScheduleStartDate, BillingScheduleEndDate, NextBillingDate, TotalAmount, PendingAmount,
                                     BillingScheduleGroup.ProductName, ReferenceEntityId, OriginalBillingSchedule.BilledAmount,
                                     OriginalBillingSchedule.BillingScheduleStartDate, OriginalBillingSchedule.BillingScheduleEndDate
                                     FROM BillingSchedule WHERE BillingAccountId = :accountId AND TotalAmount < 0 ORDER BY BillingScheduleStartDate LIMIT 100];
        Set<Id> negIds = new Set<Id>(), orderIds = new Set<Id>();
        for (BillingSchedule b : neg) { negIds.add(b.Id); if (b.ReferenceEntityId != null) orderIds.add(b.ReferenceEntityId); }
        Map<Id, Order> orders = new Map<Id, Order>([SELECT Id, OrderNumber FROM Order WHERE Id IN :orderIds]);
        Map<Id, InvoiceLine> lineBySched = new Map<Id, InvoiceLine>();
        for (InvoiceLine l : [SELECT BillingScheduleId, InvoiceId, Invoice.DocumentNumber, Invoice.InvoiceNumber, Invoice.Status FROM InvoiceLine WHERE BillingScheduleId IN :negIds]) lineBySched.put(l.BillingScheduleId, l);
        List<Row> rows = new List<Row>();
        Date nextDate;
        for (BillingSchedule b : neg) {
            BillingSchedule o = b.OriginalBillingSchedule;
            Boolean credit = o != null && nz(o.BilledAmount) > 0 && b.BillingScheduleStartDate != null
                && o.BillingScheduleStartDate <= b.BillingScheduleStartDate && o.BillingScheduleEndDate >= b.BillingScheduleStartDate;
            Row r = new Row(); r.recordId = b.Id; r.label = b.BillingScheduleGroup == null ? 'Product' : b.BillingScheduleGroup.ProductName;
            r.sublabel = fmtDate(b.BillingScheduleStartDate) + ' – ' + fmtDate(b.BillingScheduleEndDate);
            r.po = orders.containsKey(b.ReferenceEntityId) ? 'Order ' + orders.get(b.ReferenceEntityId).OrderNumber : '';
            r.value = nz(b.TotalAmount); r.dt = b.BillingScheduleStartDate; r.dt2 = b.NextBillingDate;
            r.key = credit ? 'credit' : 'future';
            InvoiceLine il = lineBySched.get(b.Id);
            if (credit) {
                r.status = 'Credit';
                r.type = 'Period already invoiced (' + fmtDate(o.BillingScheduleStartDate) + ' – ' + fmtDate(o.BillingScheduleEndDate) + ', $' + nz(o.BilledAmount).setScale(2).format() + ' billed)'
                    + (il == null ? '. Becomes a credit on the next invoice run.' : il.Invoice.Status == 'Draft' ? '. Draft credit ' + il.Invoice.DocumentNumber + ' waiting for approval.' : '. Credited on ' + (il.Invoice.InvoiceNumber != null ? il.Invoice.InvoiceNumber : il.Invoice.DocumentNumber) + '.');
            } else {
                r.status = 'No credit';
                r.type = 'Not invoiced yet. Lowers the invoice on ' + fmtDate(b.NextBillingDate) + '.';
                if (b.NextBillingDate != null && b.NextBillingDate >= Date.today() && (nextDate == null || b.NextBillingDate < nextDate)) nextDate = b.NextBillingDate;
            }
            rows.add(r);
        }
        // the next invoice that nets a future reduction: everything due that day, by product
        List<Row> nextLines = new List<Row>();
        Decimal nextTotal = 0;
        if (nextDate != null) {
            Map<String, Row> byProd = new Map<String, Row>();
            for (BillingSchedule b : [SELECT BillingScheduleGroup.ProductName, PendingAmount, TotalAmount FROM BillingSchedule
                                      WHERE BillingAccountId = :accountId AND NextBillingDate = :nextDate AND Status = 'ReadyForInvoicing' AND PendingAmount != 0]) {
                String k = (b.BillingScheduleGroup == null ? 'Other' : b.BillingScheduleGroup.ProductName) + (nz(b.PendingAmount) < 0 ? ' (change)' : '');
                Row r = byProd.get(k);
                if (r == null) { r = new Row(); r.label = k; r.key = nz(b.PendingAmount) < 0 ? 'neg' : 'pos'; byProd.put(k, r); }
                r.value += nz(b.PendingAmount); nextTotal += nz(b.PendingAmount);
            }
            nextLines = byProd.values();
        }
        return new Map<String, Object>{ 'rows' => rows, 'nextDate' => nextDate, 'nextLines' => nextLines, 'nextTotal' => nextTotal };
    }

    // ---------- revenue position and point-in-time AR ----------
    static Date parseAsOf(String asOf) {
        if (String.isBlank(asOf)) return Date.today();
        try { return Date.valueOf(asOf); } catch (Exception e) { return Date.today(); }
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getRevenue(String channel, String asOf) {
        Date d = parseAsOf(asOf);
        Set<Id> ids = scopeAccounts(channel).keySet();
        List<Date> dates = AD_RevenueMetrics.monthEnds(d, 6);
        Map<Date, List<AD_RevenueMetrics.RevLine>> series = AD_RevenueMetrics.revenueSeries(ids, dates);
        List<Map<String, Object>> months = new List<Map<String, Object>>();
        Decimal prevRecognized = null;
        for (Date x : dates) {
            Map<String, Decimal> t = AD_RevenueMetrics.totals(series.get(x));
            Decimal rec = t.get('recognized');
            months.add(new Map<String, Object>{ 'date' => x, 'deferred' => t.get('deferred'), 'unbilled' => t.get('unbilled'), 'invoiced' => t.get('invoiced'),
                'recognized' => rec, 'recognizedInPeriod' => prevRecognized == null ? 0 : rec - prevRecognized, 'remaining' => t.get('remaining'), 'booked' => t.get('booked') });
            prevRecognized = rec;
        }
        List<AD_RevenueMetrics.RevLine> now = series.get(d);
        Map<Id, Map<String, Object>> byAcct = new Map<Id, Map<String, Object>>();
        for (AD_RevenueMetrics.RevLine r : now) {
            Map<String, Object> a = byAcct.get(r.accountId);
            if (a == null) { a = new Map<String, Object>{ 'accountId' => r.accountId, 'name' => r.accountName, 'booked' => 0.0, 'invoiced' => 0.0, 'recognized' => 0.0, 'deferred' => 0.0, 'unbilled' => 0.0, 'remaining' => 0.0 }; byAcct.put(r.accountId, a); }
            for (String k : new List<String>{ 'booked', 'invoiced', 'recognized', 'deferred', 'unbilled', 'remaining' }) {
                Decimal v = k == 'booked' ? r.booked : k == 'invoiced' ? r.invoiced : k == 'recognized' ? r.recognized : k == 'deferred' ? r.deferred : k == 'unbilled' ? r.unbilled : r.remaining;
                a.put(k, (Decimal) a.get(k) + v);
            }
        }
        return new Map<String, Object>{ 'asOf' => d, 'totals' => AD_RevenueMetrics.totals(now), 'months' => months, 'accounts' => byAcct.values() };
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getAgingAsOf(String channel, String asOf) {
        Date d = parseAsOf(asOf);
        List<AD_RevenueMetrics.AgingLine> lines = AD_RevenueMetrics.agingAsOf(scopeAccounts(channel).keySet(), d);
        return agingPayload(d, lines);
    }

    static Map<String, Object> agingPayload(Date d, List<AD_RevenueMetrics.AgingLine> lines) {
        Map<String, Row> b = new Map<String, Row>(), ib = new Map<String, Row>();
        for (String s : AD_RevenueMetrics.BUCKETS) { Row r = new Row(); r.key = s; r.label = s; b.put(s, r); }
        for (String s : AD_RevenueMetrics.AGE_BUCKETS) { Row r = new Row(); r.key = s; r.label = s; ib.put(s, r); }
        Decimal total = 0;
        for (AD_RevenueMetrics.AgingLine a : lines) {
            Row r = b.get(a.bucket); r.value += a.open; r.count++; total += a.open;
            Row q = ib.get(a.invoiceAgeBucket); q.value += a.open; q.count++;
        }
        // buckets: by days past due; invoiceBuckets: by days since the invoice (transaction) date
        return new Map<String, Object>{ 'asOf' => d, 'buckets' => b.values(), 'invoiceBuckets' => ib.values(), 'invoices' => lines, 'total' => total };
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getAccountRevenue(Id accountId, String asOf) {
        Date d = parseAsOf(asOf);
        Set<Id> ids = new Set<Id>{ accountId };
        for (Account c : [SELECT Id FROM Account WHERE AD_Partner_Account__c = :accountId OR ParentId = :accountId LIMIT 200]) ids.add(c.Id);
        List<AD_RevenueMetrics.RevLine> lines = AD_RevenueMetrics.revenue(ids, d);
        Map<String, Object> out = agingPayload(d, AD_RevenueMetrics.agingAsOf(ids, d));
        out.put('totals', AD_RevenueMetrics.totals(lines));
        out.put('lines', lines);
        return out;
    }

    // ---------- cash flow and planning (company-wide) ----------
    /** History (back months), the current month and the projection (forward months) with budget and prior year. */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getCashFlow(String asOf, Integer back, Integer forward) {
        Date d = parseAsOf(asOf);
        Integer b = back == null ? 12 : back, f = forward == null ? 6 : forward;
        List<AD_CashFlow.Month> months = AD_CashFlow.plan(d, b, f);
        Decimal cashBack = 0, cashBackPy = 0, next90 = 0, cashYtd = 0, cashYtdBudget = 0, billYtd = 0, billYtdBudget = 0, bookYtd = 0, bookYtdBudget = 0, fyCashBudget = 0, fyCashOutlook = 0;
        Date in90 = d.addDays(90);
        for (AD_CashFlow.Month m : months) {
            if (!m.isFuture) { cashBack += m.cash; cashBackPy += m.cashPriorYear; }
            if ((m.isCurrent || m.isFuture) && m.month <= in90) next90 += m.cashForecast;
            if (m.month.year() == d.year() && !m.isFuture) {
                cashYtd += m.cash; billYtd += m.billings; bookYtd += m.bookings;
                cashYtdBudget += m.cashBudget; billYtdBudget += m.billingsBudget; bookYtdBudget += m.bookingsBudget;
            }
        }
        // full-year outlook: actuals to date + projection for the rest of the year
        for (AD_CashFlow.Month m : AD_CashFlow.plan(d, d.month() - 1, 13 - d.month())) {
            fyCashBudget += m.cashBudget;
            fyCashOutlook += m.isFuture ? m.cashForecast : (m.isCurrent ? Math.max(m.cash, m.cashForecast) : m.cash);
        }
        Set<Id> ids = AD_CashFlow.demoAccounts();
        return new Map<String, Object>{
            'asOf' => d, 'asOfLabel' => fmtDate(d), 'months' => months,
            'lookbackLabel' => fmtMonth(d.toStartOfMonth().addMonths(-b)) + ' - ' + fmtDate(d),
            'forwardLabel' => fmtMonth(d.toStartOfMonth()) + ' - ' + fmtMonth(d.toStartOfMonth().addMonths(f - 1)),
            'cashBack' => cashBack, 'cashBackPy' => cashBackPy, 'next90' => next90.setScale(2), 'next90Label' => fmtDate(d) + ' - ' + fmtDate(in90),
            'cashYtd' => cashYtd, 'cashYtdBudget' => cashYtdBudget, 'billYtd' => billYtd, 'billYtdBudget' => billYtdBudget,
            'bookYtd' => bookYtd, 'bookYtdBudget' => bookYtdBudget, 'ytdLabel' => 'Jan 1 - ' + fmtDate(d) + ' (FY' + d.year() + ')',
            'fyCashBudget' => fyCashBudget, 'fyCashOutlook' => fyCashOutlook.setScale(2),
            'avgDaysLate' => AD_CashFlow.avgDaysLate(ids), 'paymentTermDays' => AD_CashFlow.PAYMENT_TERM_DAYS,
            'goLive' => goLiveNote()
        };
    }

    /** Describes where the monthly series comes from, e.g. "Revenue Cloud actuals from Jun 2026; earlier months are legacy ERP history". */
    static String goLiveNote() {
        Date rc = null, legacy = null;
        for (AggregateResult r : [SELECT Source__c s, MIN(Month__c) m FROM AD_Finance_Monthly__c WHERE Scenario__c = 'Actual' GROUP BY Source__c]) {
            if ((String) r.get('s') == 'Revenue Cloud') rc = (Date) r.get('m'); else if ((String) r.get('s') == 'Legacy ERP') legacy = (Date) r.get('m');
        }
        if (rc == null) return 'No monthly actuals stored yet: run the month-end snapshot job';
        String note = 'Revenue Cloud actuals from ' + fmtMonth(rc);
        if (legacy != null && legacy < rc) note += '; earlier months are migrated legacy ERP history';
        return note;
    }

    /** Month-by-month this year vs last year for AR month-end, billings, cash and bookings (Jan-Dec). */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getYoY(String asOf) {
        Date d = parseAsOf(asOf);
        Integer y = d.year();
        Map<String, Map<Integer, Decimal>> cur = new Map<String, Map<Integer, Decimal>>(), prev = new Map<String, Map<Integer, Decimal>>();
        Map<String, Map<Integer, String>> src = new Map<String, Map<Integer, String>>();
        List<String> metrics = new List<String>{ 'AR month-end', 'Billings', 'Cash collected', 'Bookings' };
        for (String m : metrics) { cur.put(m, new Map<Integer, Decimal>()); prev.put(m, new Map<Integer, Decimal>()); src.put(m, new Map<Integer, String>()); }
        Date fromM = Date.newInstance(y - 1, 1, 1), toM = Date.newInstance(y, 12, 1);
        for (AD_Finance_Monthly__c r : [SELECT Month__c, Metric__c, Amount__c, Source__c FROM AD_Finance_Monthly__c WHERE Scenario__c = 'Actual' AND Month__c >= :fromM AND Month__c <= :toM]) {
            if (!cur.containsKey(r.Metric__c)) continue;
            Integer mo = r.Month__c.month();
            if (r.Month__c.year() == y) {
                if (r.Month__c < d.toStartOfMonth()) {
                    Map<Integer, Decimal> c = cur.get(r.Metric__c);
                    c.put(mo, (c.containsKey(mo) ? c.get(mo) : 0) + r.Amount__c);
                    String was = src.get(r.Metric__c).get(mo);
                    src.get(r.Metric__c).put(mo, was == null || was == r.Source__c ? r.Source__c : (was == 'Legacy ERP' ? r.Source__c : was));
                }
            } else {
                Map<Integer, Decimal> p = prev.get(r.Metric__c);
                p.put(mo, (p.containsKey(mo) ? p.get(mo) : 0) + r.Amount__c);
            }
        }
        // current month: live (month to date; AR as of the date)
        Map<String, Decimal> live = AD_CashFlow.actualsFor(AD_CashFlow.demoAccounts(), d.toStartOfMonth());
        Decimal arNow = 0; for (AD_RevenueMetrics.AgingLine a : AD_RevenueMetrics.agingAsOf(AD_CashFlow.demoAccounts(), d)) arNow += a.open;
        live.put('AR month-end', arNow);
        for (String m : metrics) { cur.get(m).put(d.month(), live.get(m).setScale(2)); src.get(m).put(d.month(), 'Revenue Cloud (to date)'); }
        Map<String, Object> series = new Map<String, Object>();
        for (String m : metrics) {
            List<Map<String, Object>> pts = new List<Map<String, Object>>();
            Decimal ytd = 0, ytdPy = 0;
            for (Integer i = 1; i <= 12; i++) {
                Decimal c = cur.get(m).get(i), p = prev.get(m).get(i);
                if (i <= d.month() && m != 'AR month-end') { ytd += c == null ? 0 : c; ytdPy += p == null ? 0 : p; }
                pts.add(new Map<String, Object>{ 'month' => i, 'label' => MON[i - 1], 'thisYear' => c, 'lastYear' => p, 'source' => src.get(m).get(i),
                    'yoyPct' => (c == null || p == null || p == 0) ? null : ((c - p) / p.abs() * 100).setScale(1) });
            }
            series.put(m, new Map<String, Object>{ 'points' => pts, 'ytd' => ytd, 'ytdPy' => ytdPy });
        }
        Decimal arPy = prev.get('AR month-end').get(d.month());
        return new Map<String, Object>{ 'asOf' => d, 'asOfLabel' => fmtDate(d), 'year' => y, 'priorYear' => y - 1, 'series' => series,
            'arNow' => arNow, 'arPy' => arPy, 'arPyLabel' => fmtMonth(Date.newInstance(y - 1, d.month(), 1)) + ' month-end',
            'ytdLabel' => 'Jan - ' + MON[d.month() - 1] + ' ' + y + ' vs Jan - ' + MON[d.month() - 1] + ' ' + (y - 1) };
    }
}