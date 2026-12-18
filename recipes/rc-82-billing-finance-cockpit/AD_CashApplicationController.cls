/**
 * Backs the adCashApplication page (Billing app): lockbox / ACH / wire cash application across invoices,
 * and bank reconciliation of statement lines against Salesforce deposits.
 */
public with sharing class AD_CashApplicationController {

    public class PaymentRow {
        @AuraEnabled public String id;
        @AuraEnabled public String paymentNumber;
        @AuraEnabled public String accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public String channel;
        @AuraEnabled public String ref;
        @AuraEnabled public String remittance;
        @AuraEnabled public String batch;
        @AuraEnabled public String depositRef;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Decimal balance;
        @AuraEnabled public Date received;
    }
    public class InvoiceRow {
        @AuraEnabled public String id;
        @AuraEnabled public String invoiceNumber;
        @AuraEnabled public Date invoiceDate;
        @AuraEnabled public Date dueDate;
        @AuraEnabled public Decimal total;
        @AuraEnabled public Decimal balance;
        @AuraEnabled public Decimal suggested;
        @AuraEnabled public Boolean onRemittance;
    }
    public class Allocation {
        @AuraEnabled public String invoiceId { get; set; }
        @AuraEnabled public Decimal amount { get; set; }
    }
    public class LineRow {
        @AuraEnabled public String id;
        @AuraEnabled public String name;
        @AuraEnabled public Date statementDate;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public String description;
        @AuraEnabled public String bankRef;
        @AuraEnabled public String status;
        @AuraEnabled public String matchedTo;
    }
    public class DepositRow {
        @AuraEnabled public String depositRef;
        @AuraEnabled public String channel;
        @AuraEnabled public Integer count;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Boolean reconciled;
        @AuraEnabled public String payments;
    }
    public class RecState {
        @AuraEnabled public List<LineRow> lines = new List<LineRow>();
        @AuraEnabled public List<DepositRow> deposits = new List<DepositRow>();
    }

    // ---------- cash application ----------

    @AuraEnabled
    public static List<PaymentRow> getUnapplied() {
        List<PaymentRow> out = new List<PaymentRow>();
        for (Payment p : [SELECT Id, PaymentNumber, AccountId, Account.Name, Amount, Balance, EffectiveDate, AD_Payment_Channel__c,
                AD_Remittance_Ref__c, AD_Remittance_Invoices__c, AD_Lockbox_Batch__c, AD_Deposit_Ref__c
                FROM Payment WHERE Status = 'Processed' AND Balance > 0 AND AD_Payment_Channel__c != null
                ORDER BY AD_Lockbox_Batch__c NULLS LAST, CreatedDate LIMIT 50]) {
            PaymentRow r = new PaymentRow();
            r.id = p.Id; r.paymentNumber = p.PaymentNumber; r.accountId = p.AccountId; r.accountName = p.Account.Name;
            r.channel = p.AD_Payment_Channel__c; r.ref = p.AD_Remittance_Ref__c; r.remittance = p.AD_Remittance_Invoices__c;
            r.batch = p.AD_Lockbox_Batch__c; r.depositRef = p.AD_Deposit_Ref__c; r.amount = p.Amount; r.balance = p.Balance;
            r.received = p.EffectiveDate == null ? null : p.EffectiveDate.date();
            out.add(r);
        }
        return out;
    }

    /** Open posted invoices for the payer, with a suggested split: remittance-advice invoices first, then oldest first. */
    @AuraEnabled
    public static List<InvoiceRow> getOpenInvoices(Id paymentId) {
        Payment p = [SELECT AccountId, Balance, AD_Remittance_Invoices__c FROM Payment WHERE Id = :paymentId];
        Set<String> remit = new Set<String>();
        if (String.isNotBlank(p.AD_Remittance_Invoices__c)) {
            for (String x : p.AD_Remittance_Invoices__c.split('[,;\\s]+')) { if (String.isNotBlank(x)) { remit.add(x.trim().toUpperCase()); } }
        }
        List<InvoiceRow> onRemit = new List<InvoiceRow>();
        List<InvoiceRow> others = new List<InvoiceRow>();
        for (Invoice i : [SELECT Id, InvoiceNumber, DocumentNumber, InvoiceDate, DueDate, TotalAmountWithTax, Balance FROM Invoice
                WHERE BillingAccountId = :p.AccountId AND Status = 'Posted' AND Balance > 0 ORDER BY DueDate, InvoiceDate, DocumentNumber LIMIT 50]) {
            InvoiceRow r = new InvoiceRow();
            r.id = i.Id; r.invoiceNumber = i.InvoiceNumber != null ? i.InvoiceNumber : i.DocumentNumber;
            r.invoiceDate = i.InvoiceDate; r.dueDate = i.DueDate; r.total = i.TotalAmountWithTax; r.balance = i.Balance; r.suggested = 0;
            r.onRemittance = remit.contains(String.valueOf(i.InvoiceNumber).toUpperCase()) || remit.contains(String.valueOf(i.DocumentNumber).toUpperCase());
            if (r.onRemittance) { onRemit.add(r); } else { others.add(r); }
        }
        List<InvoiceRow> all = new List<InvoiceRow>(onRemit);
        all.addAll(others);
        Decimal left = p.Balance;
        // with remittance advice, only suggest the invoices the customer named
        for (InvoiceRow r : (remit.isEmpty() ? all : onRemit)) {
            if (left <= 0) { break; }
            r.suggested = left < r.balance ? left : r.balance;
            left -= r.suggested;
        }
        return all;
    }

    @AuraEnabled
    public static Integer applyAllocations(Id paymentId, List<Allocation> allocations) {
        Payment p = [SELECT Id, Balance, AccountId FROM Payment WHERE Id = :paymentId];
        Decimal total = 0;
        Map<Id, Decimal> byInvoice = new Map<Id, Decimal>();
        for (Allocation a : allocations) {
            if (a.amount == null || a.amount <= 0) { continue; }
            byInvoice.put(Id.valueOf(a.invoiceId), a.amount.setScale(2));
            total += a.amount.setScale(2);
        }
        if (byInvoice.isEmpty()) { throw fail('Enter an amount on at least one invoice.'); }
        if (total > p.Balance) { throw fail('Allocations (' + total.format() + ') exceed the unapplied payment balance (' + p.Balance.format() + ').'); }
        Map<Id, Invoice> invs = new Map<Id, Invoice>([SELECT Id, Balance, BillingAccountId, InvoiceNumber FROM Invoice WHERE Id IN :byInvoice.keySet()]);
        List<PaymentLineInvoice> lines = new List<PaymentLineInvoice>();
        for (Id iid : byInvoice.keySet()) {
            Invoice i = invs.get(iid);
            if (i.BillingAccountId != p.AccountId) { throw fail('Invoice ' + i.InvoiceNumber + ' belongs to another account.'); }
            if (byInvoice.get(iid) > i.Balance) { throw fail('Amount for ' + i.InvoiceNumber + ' exceeds its open balance (' + i.Balance.format() + ').'); }
            lines.add(new PaymentLineInvoice(PaymentId = p.Id, InvoiceId = iid, Amount = byInvoice.get(iid), Type = 'Applied',
                AppliedDate = Datetime.now(), EffectiveDate = Datetime.now(), Comments = 'Applied from Cash Application'));
        }
        try { insert lines; } catch (DmlException e) { throw fail(e.getDmlMessage(0)); }
        return lines.size();
    }

    // ---------- bank reconciliation ----------

    @AuraEnabled
    public static RecState getRec() {
        RecState s = new RecState();
        for (AD_Bank_Statement_Line__c l : [SELECT Id, Name, AD_Statement_Date__c, AD_Amount__c, AD_Description__c, AD_Bank_Ref__c, AD_Status__c, AD_Matched_To__c
                FROM AD_Bank_Statement_Line__c ORDER BY AD_Statement_Date__c DESC, Name LIMIT 100]) {
            LineRow r = new LineRow();
            r.id = l.Id; r.name = l.Name; r.statementDate = l.AD_Statement_Date__c; r.amount = l.AD_Amount__c; r.description = l.AD_Description__c;
            r.bankRef = l.AD_Bank_Ref__c; r.status = l.AD_Status__c; r.matchedTo = l.AD_Matched_To__c;
            s.lines.add(r);
        }
        s.deposits = deposits().values();
        return s;
    }

    private static Map<String, DepositRow> deposits() {
        Map<String, DepositRow> m = new Map<String, DepositRow>();
        for (Payment p : [SELECT PaymentNumber, Amount, AD_Deposit_Ref__c, AD_Payment_Channel__c, AD_Bank_Reconciled__c FROM Payment
                WHERE Status = 'Processed' AND AD_Deposit_Ref__c != null ORDER BY CreatedDate DESC LIMIT 500]) {
            DepositRow d = m.get(p.AD_Deposit_Ref__c);
            if (d == null) {
                d = new DepositRow(); d.depositRef = p.AD_Deposit_Ref__c; d.channel = p.AD_Payment_Channel__c; d.count = 0; d.amount = 0; d.reconciled = true; d.payments = '';
                m.put(d.depositRef, d);
            }
            d.count++; d.amount += p.Amount; d.reconciled = d.reconciled && p.AD_Bank_Reconciled__c;
            d.payments += (d.payments == '' ? '' : ', ') + p.PaymentNumber;
        }
        return m;
    }

    /** Matches unmatched statement lines to deposits by bank reference, then by exact amount. Unmatched lines become exceptions. */
    @AuraEnabled
    public static Map<String, Integer> autoMatch() {
        Map<String, DepositRow> deps = deposits();
        Set<String> used = new Set<String>();
        for (DepositRow d : deps.values()) { if (d.reconciled) { used.add(d.depositRef); } }
        List<AD_Bank_Statement_Line__c> upd = new List<AD_Bank_Statement_Line__c>();
        Set<String> matchedRefs = new Set<String>();
        Integer matched = 0, exceptions = 0;
        for (AD_Bank_Statement_Line__c l : [SELECT Id, AD_Amount__c, AD_Bank_Ref__c, AD_Description__c FROM AD_Bank_Statement_Line__c WHERE AD_Status__c = 'Unmatched']) {
            DepositRow hit;
            for (DepositRow d : deps.values()) {
                if (used.contains(d.depositRef)) { continue; }
                Boolean refHit = String.isNotBlank(l.AD_Bank_Ref__c) && (l.AD_Bank_Ref__c == d.depositRef || (l.AD_Description__c != null && l.AD_Description__c.contains(d.depositRef)));
                if (refHit && d.amount == l.AD_Amount__c) { hit = d; break; }
            }
            if (hit == null) {
                for (DepositRow d : deps.values()) {
                    if (!used.contains(d.depositRef) && d.amount == l.AD_Amount__c) { hit = d; break; }
                }
            }
            if (hit != null) {
                used.add(hit.depositRef); matchedRefs.add(hit.depositRef); matched++;
                upd.add(new AD_Bank_Statement_Line__c(Id = l.Id, AD_Status__c = 'Matched',
                    AD_Matched_To__c = hit.depositRef + ' · ' + hit.count + ' payment' + (hit.count == 1 ? '' : 's') + ' (' + hit.payments + ')'));
            } else {
                exceptions++;
                upd.add(new AD_Bank_Statement_Line__c(Id = l.Id, AD_Status__c = 'Exception',
                    AD_Matched_To__c = l.AD_Amount__c < 0 ? 'No Salesforce payment: bank fee or debit, post to GL' : 'No Salesforce deposit with this amount or reference'));
            }
        }
        List<Payment> pays = new List<Payment>();
        for (Payment p : [SELECT Id FROM Payment WHERE AD_Deposit_Ref__c IN :matchedRefs AND Status = 'Processed']) {
            pays.add(new Payment(Id = p.Id, AD_Bank_Reconciled__c = true));
        }
        update upd;
        update pays;
        return new Map<String, Integer>{ 'matched' => matched, 'exceptions' => exceptions };
    }

    /** Resolves an exception line (for example a bank fee booked to the GL). */
    @AuraEnabled
    public static void resolveException(Id lineId, String note) {
        update new AD_Bank_Statement_Line__c(Id = lineId, AD_Status__c = 'Matched', AD_Matched_To__c = String.isBlank(note) ? 'Resolved: posted to GL' : note);
    }

    private static AuraHandledException fail(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}