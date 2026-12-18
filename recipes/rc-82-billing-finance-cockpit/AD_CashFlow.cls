/**
 * Monthly finance actuals, cash-flow projection and the monthly series (AD_Finance_Monthly__c) behind
 * year-over-year and budget comparisons.
 *
 * Actuals (Revenue Cloud): billings = posted invoices (net of tax) by invoice date; cash = processed payments by
 * effective date; bookings = activated orders by effective date; AR month-end = point-in-time AR (AD_RevenueMetrics).
 *
 * Projection, as of a date:
 *  - open AR: each open invoice is expected at max(due date, as-of) + the historical average days late, weighted by
 *    a collectability factor for its aging bucket (current 98%, 1-30 95%, 31-60 85%, 61-90 70%, 90+ 40%);
 *  - future billing: each ready billing schedule is stepped forward from its next billing date by its billing term
 *    (monthly, quarterly, annual) until its pending amount is used; each billing is expected to be paid after the
 *    payment term (30 days) plus the average days late, at 97%.
 */
public with sharing class AD_CashFlow {

    public static final Integer PAYMENT_TERM_DAYS = 30;
    static final Map<String, Decimal> COLLECTABILITY = new Map<String, Decimal>{ 'Current' => 0.98, '1-30 days' => 0.95, '31-60 days' => 0.85, '61-90 days' => 0.70, '90+ days' => 0.40 };

    public class Month {
        @AuraEnabled public Date month;
        @AuraEnabled public String label;
        @AuraEnabled public Boolean isFuture = false;
        @AuraEnabled public Boolean isCurrent = false;
        @AuraEnabled public String source;          // Legacy ERP | Revenue Cloud | Revenue Cloud (to date) | Forecast
        @AuraEnabled public Decimal cash = 0;            // actual
        @AuraEnabled public Decimal cashForecast = 0;    // projected run-rate: open AR + scheduled billing + usage (current and future months)
        @AuraEnabled public Decimal cashCatchUp = 0;     // projected cash if billing that is already overdue to bill is invoiced now
        @AuraEnabled public Decimal billingsCatchUp = 0;
        @AuraEnabled public Decimal cashBudget = 0;
        @AuraEnabled public Decimal cashPriorYear = 0;
        @AuraEnabled public Decimal billings = 0;
        @AuraEnabled public Decimal billingsForecast = 0;
        @AuraEnabled public Decimal billingsBudget = 0;
        @AuraEnabled public Decimal billingsPriorYear = 0;
        @AuraEnabled public Decimal bookings = 0;
        @AuraEnabled public Decimal bookingsBudget = 0;
        @AuraEnabled public Decimal bookingsPriorYear = 0;
        @AuraEnabled public Decimal ar = 0;
        @AuraEnabled public Decimal arPriorYear = 0;
    }

    static Decimal nz(Decimal d) { return d == null ? 0 : d; }
    static String mkey(Date d) { return d.year() + '-' + String.valueOf(d.month()).leftPad(2, '0'); }
    static final List<String> NAMES = new List<String>{ 'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec' };

    public static Set<Id> demoAccounts() {
        return new Map<Id, Account>([SELECT Id FROM Account WHERE AD_Sales_Channel__c != null LIMIT 2000]).keySet();
    }

    // ---------------- actuals ----------------
    public static Map<String, Decimal> actualsFor(Set<Id> ids, Date monthStart) {
        Date monthEnd = monthStart.addMonths(1).addDays(-1);
        Decimal billings = 0, cash = 0, bookings = 0, ar = 0;
        for (Invoice i : [SELECT TotalAmount FROM Invoice WHERE BillingAccountId IN :ids AND Status = 'Posted' AND InvoiceDate >= :monthStart AND InvoiceDate <= :monthEnd]) billings += nz(i.TotalAmount);
        Datetime s = Datetime.newInstanceGmt(monthStart, Time.newInstance(0, 0, 0, 0)), e = Datetime.newInstanceGmt(monthEnd.addDays(1), Time.newInstance(0, 0, 0, 0));
        for (Payment p : [SELECT Amount FROM Payment WHERE AccountId IN :ids AND Status = 'Processed' AND EffectiveDate >= :s AND EffectiveDate < :e]) cash += nz(p.Amount);
        for (Order o : [SELECT TotalAmount FROM Order WHERE AccountId IN :ids AND Status = 'Activated' AND EffectiveDate >= :monthStart AND EffectiveDate <= :monthEnd]) bookings += nz(o.TotalAmount);
        for (AD_RevenueMetrics.AgingLine a : AD_RevenueMetrics.agingAsOf(ids, monthEnd)) ar += a.open;
        return new Map<String, Decimal>{ 'Billings' => billings, 'Cash collected' => cash, 'Bookings' => bookings, 'AR month-end' => ar };
    }

    /** Stores a month's Revenue Cloud actuals in the monthly series (upsert, so re-running replaces it). */
    public static void captureActuals(Date monthStart) {
        Map<String, Decimal> a = actualsFor(demoAccounts(), monthStart);
        List<AD_Finance_Monthly__c> rows = new List<AD_Finance_Monthly__c>();
        for (String m : a.keySet()) {
            rows.add(new AD_Finance_Monthly__c(Month__c = monthStart, Metric__c = m, Scenario__c = 'Actual', Source__c = 'Revenue Cloud',
                Amount__c = a.get(m).setScale(2), Metric_Key__c = 'A|' + m + '|' + mkey(monthStart)));
        }
        upsert rows Metric_Key__c;
    }

    /** Stores the projection made as of a date (cash and billings for the next n months). */
    public static void captureForecast(Date asOf, Integer months) {
        Map<String, Decimal[]> p = projection(demoAccounts(), asOf, months);
        List<AD_Finance_Monthly__c> rows = new List<AD_Finance_Monthly__c>();
        for (String k : p.keySet()) {
            Date m = Date.valueOf(k + '-01');
            rows.add(new AD_Finance_Monthly__c(Month__c = m, Metric__c = 'Cash collected', Scenario__c = 'Forecast', Source__c = 'Projection', As_Of__c = asOf,
                Amount__c = p.get(k)[0].setScale(2), Metric_Key__c = 'F|Cash collected|' + k));
            rows.add(new AD_Finance_Monthly__c(Month__c = m, Metric__c = 'Billings', Scenario__c = 'Forecast', Source__c = 'Projection', As_Of__c = asOf,
                Amount__c = p.get(k)[1].setScale(2), Metric_Key__c = 'F|Billings|' + k));
        }
        // billing forecast detail by account and product (for reports); replaces the previous detail
        delete [SELECT Id FROM AD_Finance_Monthly__c WHERE Scenario__c = 'Forecast' AND Source__c = 'Projection detail'];
        Map<String, AD_Finance_Monthly__c> detail = new Map<String, AD_Finance_Monthly__c>();
        for (FcLine f : billingDetail(demoAccounts(), asOf, months)) {
            String k = 'D|' + f.accountId + '|' + f.productId + '|' + f.kind + '|' + f.month;
            AD_Finance_Monthly__c r = detail.get(k);
            if (r == null) {
                r = new AD_Finance_Monthly__c(Month__c = Date.valueOf(f.month + '-01'), Metric__c = 'Billings', Scenario__c = 'Forecast', Source__c = 'Projection detail',
                    As_Of__c = asOf, Account__c = f.accountId, Product__c = f.productId, Amount__c = 0, Metric_Key__c = k.left(80), Notes__c = f.kind);
                detail.put(k, r);
            }
            r.Amount__c += f.amount;
        }
        insert detail.values();
    }

    // ---------------- projection ----------------
    /** Average days payments arrive after the due date (0 if early on average). */
    public static Integer avgDaysLate(Set<Id> ids) {
        Decimal total = 0; Integer n = 0;
        for (PaymentLineInvoice p : [SELECT EffectiveDate, Payment.EffectiveDate, Invoice.DueDate FROM PaymentLineInvoice
                                     WHERE Invoice.BillingAccountId IN :ids AND Type = 'Applied' AND HasBeenUnapplied != 'Yes' LIMIT 2000]) {
            Datetime eff = p.EffectiveDate != null ? p.EffectiveDate : p.Payment.EffectiveDate;
            if (eff == null || p.Invoice.DueDate == null) continue;
            total += p.Invoice.DueDate.daysBetween(eff.dateGmt()); n++;
        }
        return n == 0 ? 0 : Math.max(0, (Integer) (total / n).round(System.RoundingMode.HALF_UP));
    }

    /** month key -> [expected cash, expected billings, catch-up cash, catch-up billings] for the months from asOf's month forward.
     *  Catch-up = schedules already past their next billing date: shown separately so a backlog of unbilled orders does not swamp the run-rate. */
    public static Map<String, Decimal[]> projection(Set<Id> ids, Date asOf, Integer months) {
        Map<String, Decimal[]> out = new Map<String, Decimal[]>();
        Date first = asOf.toStartOfMonth();
        for (Integer i = 0; i < months; i++) out.put(mkey(first.addMonths(i)), new Decimal[]{ 0, 0, 0, 0 });
        Integer late = avgDaysLate(ids);
        // open AR
        for (AD_RevenueMetrics.AgingLine a : AD_RevenueMetrics.agingAsOf(ids, asOf)) {
            Date due = a.dueDate == null ? asOf : a.dueDate;
            Date exp = (due < asOf ? asOf : due).addDays(late);
            Decimal[] slot = out.get(mkey(exp));
            if (slot != null) slot[0] += a.open * COLLECTABILITY.get(a.bucket);
        }
        // future billing: scheduled (incl. catch-up of billing already past its date) and usage estimate, per account and product
        for (FcLine f : billingDetail(ids, asOf, months)) {
            Integer ci = f.kind == 'Catch-up' ? 2 : 0;
            Decimal[] bill = out.get(mkey(f.billDate));
            if (bill != null) bill[ci + 1] += f.amount;
            Decimal[] pay = out.get(mkey(f.billDate.addDays(PAYMENT_TERM_DAYS + late)));
            if (pay != null) pay[ci] += f.amount * 0.97;
        }
        return out;
    }

    /** One projected billing: account, product, date, amount and where it comes from. */
    public class FcLine {
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public Id productId;
        @AuraEnabled public String productName;
        @AuraEnabled public Date billDate;
        @AuraEnabled public String month;          // yyyy-mm
        @AuraEnabled public Decimal amount = 0;
        @AuraEnabled public String kind;           // Scheduled | Catch-up | Usage estimate
        @AuraEnabled public String invoiceGroup;   // how the invoice run will group it (Default, or the custom key e.g. a PO)
        @AuraEnabled public String po;
        @AuraEnabled public String orderNumber;
    }

    /**
     * Billing forecast detail from asOf's month forward:
     *  - each ready order-amount billing schedule is stepped forward by its billing term until its pending amount is used;
     *    billing already past its next billing date is billed now and marked Catch-up;
     *  - usage carries forward each account's and product's trailing 3-month average of posted usage billing (from next month).
     */
    public static List<FcLine> billingDetail(Set<Id> ids, Date asOf, Integer months) {
        List<FcLine> out = new List<FcLine>();
        Date first = asOf.toStartOfMonth(), horizon = first.addMonths(months);
        List<BillingSchedule> bs = [SELECT BillingAccountId, BillingAccount.Name, ReferenceEntityId, ReferenceEntityItemId, NextBillingDate, BillingPeriodAmount, PendingAmount,
                                           BillingTermUnit, BillingTerm, BillingScheduleEndDate, InvoiceGroupType, CustomInvoiceGroupKey
                                    FROM BillingSchedule WHERE BillingAccountId IN :ids AND Status = 'ReadyForInvoicing' AND BillingMethod = 'OrderAmount'
                                    AND PendingAmount > 0 AND NextBillingDate != null AND NextBillingDate < :horizon LIMIT 2000];
        Set<Id> itemIds = new Set<Id>(), orderIds = new Set<Id>();
        for (BillingSchedule b : bs) { itemIds.add(b.ReferenceEntityItemId); orderIds.add(b.ReferenceEntityId); }
        Map<Id, OrderItem> items = new Map<Id, OrderItem>([SELECT Id, Product2Id, Product2.Name FROM OrderItem WHERE Id IN :itemIds]);
        Map<Id, Order> orders = new Map<Id, Order>([SELECT Id, OrderNumber, PoNumber FROM Order WHERE Id IN :orderIds]);
        for (BillingSchedule b : bs) {
            Integer step = b.BillingTermUnit == 'Year' ? 12 : b.BillingTermUnit == 'Quarter' ? 3 : 1;
            if (b.BillingTerm != null && b.BillingTerm > 1) step *= b.BillingTerm;
            Decimal remaining = nz(b.PendingAmount), per = nz(b.BillingPeriodAmount);
            if (per <= 0) per = remaining;
            Boolean catchUp = b.NextBillingDate < asOf;
            Date d = catchUp ? asOf : b.NextBillingDate;
            OrderItem oi = items.get(b.ReferenceEntityItemId);
            Order o = orders.get(b.ReferenceEntityId);
            String grp = b.InvoiceGroupType == 'Custom' && String.isNotBlank(b.CustomInvoiceGroupKey) ? b.CustomInvoiceGroupKey : (b.InvoiceGroupType == null ? 'Default' : b.InvoiceGroupType);
            Integer guard = 0;
            while (remaining > 0 && d < horizon && guard < 60) {
                FcLine f = new FcLine();
                f.accountId = b.BillingAccountId; f.accountName = b.BillingAccount.Name;
                f.productId = oi == null ? null : oi.Product2Id; f.productName = oi == null || oi.Product2 == null ? '' : oi.Product2.Name;
                f.billDate = d; f.month = mkey(d); f.amount = Math.min(per, remaining); f.kind = catchUp ? 'Catch-up' : 'Scheduled';
                f.invoiceGroup = grp; f.po = o == null ? null : o.PoNumber; f.orderNumber = o == null ? null : o.OrderNumber;
                out.add(f);
                remaining -= f.amount; d = d.addMonths(step); guard++; catchUp = false;
                if (b.BillingScheduleEndDate != null && d > b.BillingScheduleEndDate) break;
            }
        }
        // usage: trailing 3-month average per account and product
        Date since = first.addMonths(-3), upTo = first.addDays(-1);
        Map<String, FcLine> usage = new Map<String, FcLine>();
        for (InvoiceLine l : [SELECT ChargeAmount, Invoice.BillingAccountId, Invoice.BillingAccount.Name, Product2Id, Product2.Name FROM InvoiceLine
                              WHERE Invoice.BillingAccountId IN :ids AND Invoice.Status = 'Posted' AND Invoice.InvoiceDate >= :since AND Invoice.InvoiceDate <= :upTo
                              AND BillingSchedule.BillingMethod != 'OrderAmount' LIMIT 5000]) {
            String k = l.Invoice.BillingAccountId + '|' + l.Product2Id;
            FcLine u = usage.get(k);
            if (u == null) {
                u = new FcLine(); u.accountId = l.Invoice.BillingAccountId; u.accountName = l.Invoice.BillingAccount.Name;
                u.productId = l.Product2Id; u.productName = l.Product2 == null ? 'Usage' : l.Product2.Name; u.kind = 'Usage estimate'; u.invoiceGroup = 'Default';
                usage.put(k, u);
            }
            u.amount += nz(l.ChargeAmount);
        }
        for (FcLine u : usage.values()) {
            Decimal perMonth = (u.amount / 3).setScale(2);
            if (perMonth <= 0) continue;
            for (Integer i = (asOf.day() == 1 ? 0 : 1); i < months; i++) {
                FcLine f = new FcLine(); f.accountId = u.accountId; f.accountName = u.accountName; f.productId = u.productId; f.productName = u.productName;
                f.kind = u.kind; f.invoiceGroup = u.invoiceGroup; f.billDate = first.addMonths(i); f.month = mkey(f.billDate); f.amount = perMonth;
                out.add(f);
            }
        }
        return out;
    }

    public static Decimal usageRunRate(Set<Id> ids, Date asOf) {
        Date since = asOf.toStartOfMonth().addMonths(-3), upTo = asOf.toStartOfMonth().addDays(-1);
        Decimal t = 0;
        for (InvoiceLine l : [SELECT ChargeAmount FROM InvoiceLine WHERE Invoice.BillingAccountId IN :ids AND Invoice.Status = 'Posted'
                              AND Invoice.InvoiceDate >= :since AND Invoice.InvoiceDate <= :upTo AND BillingSchedule.BillingMethod != 'OrderAmount' LIMIT 5000]) t += nz(l.ChargeAmount);
        return (t / 3).setScale(2);
    }

    // ---------------- the plan: history, current, projection, budget, prior year ----------------
    public static List<Month> plan(Date asOf, Integer back, Integer forward) {
        Set<Id> ids = demoAccounts();
        Date thisMonth = asOf.toStartOfMonth();
        Date first = thisMonth.addMonths(-back), last = thisMonth.addMonths(forward - 1);
        Map<String, Month> byKey = new Map<String, Month>();
        List<Month> out = new List<Month>();
        for (Date d = first; d <= last; d = d.addMonths(1)) {
            Month m = new Month(); m.month = d; m.label = NAMES[d.month() - 1] + ' ' + String.valueOf(d.year()).right(2);
            m.isCurrent = d == thisMonth; m.isFuture = d > thisMonth;
            m.source = m.isCurrent ? 'Revenue Cloud (to date)' : (m.isFuture ? 'Forecast' : null);
            byKey.put(mkey(d), m); out.add(m);
        }
        // stored series: actuals (Revenue Cloud + legacy), budget; prior-year actuals
        Date pyFirst = first.addMonths(-12);
        for (AD_Finance_Monthly__c r : [SELECT Month__c, Metric__c, Scenario__c, Amount__c, Source__c FROM AD_Finance_Monthly__c
                                        WHERE Month__c >= :pyFirst AND Month__c <= :last AND Scenario__c IN ('Actual','Budget')]) {
            Decimal v = nz(r.Amount__c);
            Month m = byKey.get(mkey(r.Month__c));
            Month next = byKey.get(mkey(r.Month__c.addMonths(12)));
            if (r.Scenario__c == 'Budget') {
                if (m == null) continue;
                if (r.Metric__c == 'Cash collected') m.cashBudget = v; else if (r.Metric__c == 'Billings') m.billingsBudget = v; else if (r.Metric__c == 'Bookings') m.bookingsBudget = v;
                continue;
            }
            // several sources can cover one month (Revenue Cloud + legacy ERP run-off after go-live): sum them
            if (m != null && !m.isFuture && !m.isCurrent) {
                m.source = m.source == null || m.source == r.Source__c ? r.Source__c : 'RC + legacy AR';
                if (r.Metric__c == 'Cash collected') m.cash += v; else if (r.Metric__c == 'Billings') m.billings += v;
                else if (r.Metric__c == 'Bookings') m.bookings += v; else if (r.Metric__c == 'AR month-end') m.ar += v;
            }
            if (next != null) {
                if (r.Metric__c == 'Cash collected') next.cashPriorYear += v; else if (r.Metric__c == 'Billings') next.billingsPriorYear += v;
                else if (r.Metric__c == 'Bookings') next.bookingsPriorYear += v; else if (r.Metric__c == 'AR month-end') next.arPriorYear += v;
            }
        }
        // current month: live month-to-date actuals plus the projection for the rest of it
        Month cur = byKey.get(mkey(thisMonth));
        if (cur != null) {
            Map<String, Decimal> a = actualsFor(ids, thisMonth);
            cur.cash = a.get('Cash collected'); cur.billings = a.get('Billings'); cur.bookings = a.get('Bookings');
            Decimal ar = 0; for (AD_RevenueMetrics.AgingLine x : AD_RevenueMetrics.agingAsOf(ids, asOf)) ar += x.open;
            cur.ar = ar;
        }
        Map<String, Decimal[]> p = projection(ids, asOf, forward);
        for (String k : p.keySet()) {
            Month m = byKey.get(k); if (m == null) continue;
            m.cashForecast = p.get(k)[0].setScale(2); m.billingsForecast = p.get(k)[1].setScale(2);
            m.cashCatchUp = p.get(k)[2].setScale(2); m.billingsCatchUp = p.get(k)[3].setScale(2);
        }
        return out;
    }
}