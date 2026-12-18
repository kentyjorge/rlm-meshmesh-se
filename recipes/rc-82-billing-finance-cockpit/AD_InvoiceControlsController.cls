/**
 * Backs the adInvoiceControls panel on invoice record pages (ITGC demo):
 * approval status and history, Customer PO #, credit request, and Submit / Approve / Reject / Post.
 * Rule: draft invoices over $300,000 and credits (negative invoices) need billing manager approval before posting.
 */
public with sharing class AD_InvoiceControlsController {
    public static final Decimal THRESHOLD = 300000;

    public class HistoryRow {
        @AuraEnabled public String step;
        @AuraEnabled public String status;
        @AuraEnabled public String actor;
        @AuraEnabled public Datetime at;
        @AuraEnabled public String comments;
    }
    public class State {
        @AuraEnabled public String status;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public String approvalStatus;
        @AuraEnabled public String creditStatus;
        @AuraEnabled public String po;
        @AuraEnabled public Decimal creditAmount;
        @AuraEnabled public String creditReason;
        @AuraEnabled public Boolean needsApproval;
        @AuraEnabled public Boolean isDraft;
        @AuraEnabled public Boolean isPosted;
        @AuraEnabled public String pendingWorkitemId;
        @AuraEnabled public String pendingProcess;
        @AuraEnabled public List<HistoryRow> history = new List<HistoryRow>();
        @AuraEnabled public Decimal balance;
        @AuraEnabled public String cardLabel;
        @AuraEnabled public List<PaymentRow> unapplied = new List<PaymentRow>();
        @AuraEnabled public List<MethodRow> methods = new List<MethodRow>();
        @AuraEnabled public Decimal paid;
        @AuraEnabled public Decimal creditsApplied = 0;
        @AuraEnabled public Decimal paymentsApplied = 0;
        @AuraEnabled public List<CreditRow> creditMemos = new List<CreditRow>();
        @AuraEnabled public List<CreditRow> appliedCredits = new List<CreditRow>();
    }
    public class CreditRow {
        @AuraEnabled public String memoId;
        @AuraEnabled public String memoNumber;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public String invoiceId;
        @AuraEnabled public String invoiceNumber;
        @AuraEnabled public Decimal invoiceTotal;
        @AuraEnabled public Decimal invoiceBalance;
    }
    public class MethodRow {
        @AuraEnabled public String id;
        @AuraEnabled public String label;
        @AuraEnabled public String channel;
    }
    public class PaymentRow {
        @AuraEnabled public String id;
        @AuraEnabled public String paymentNumber;
        @AuraEnabled public Decimal balance;
        @AuraEnabled public String channel;
        @AuraEnabled public String ref;
    }

    @AuraEnabled
    public static State getState(Id invoiceId) {
        List<Invoice> rows = [SELECT Id, Status, Balance, BillingAccountId, TotalAmountWithTax, AD_Approval_Status__c, AD_Credit_Approval_Status__c,
                AD_Customer_PO__c, AD_Credit_Amount_Requested__c, AD_Credit_Reason__c FROM Invoice WHERE Id = :invoiceId];
        if (rows.isEmpty()) { throw fail('Invoice not found.'); }
        Invoice inv = rows[0];
        State s = new State();
        s.status = String.valueOf(inv.Status);
        s.amount = inv.TotalAmountWithTax == null ? 0 : inv.TotalAmountWithTax;
        s.approvalStatus = inv.AD_Approval_Status__c;
        s.creditStatus = inv.AD_Credit_Approval_Status__c;
        s.po = inv.AD_Customer_PO__c;
        s.creditAmount = inv.AD_Credit_Amount_Requested__c;
        s.creditReason = inv.AD_Credit_Reason__c;
        s.isDraft = s.status == 'Draft';
        s.isPosted = s.status == 'Posted';
        s.needsApproval = s.amount > THRESHOLD || s.amount < 0;
        s.balance = inv.Balance == null ? 0 : inv.Balance;
        s.paid = s.amount - s.balance;
        // credit memo created when this (negative) invoice posted, and where it was applied
        Map<Id, CreditMemo> memos = new Map<Id, CreditMemo>([SELECT Id, DocumentNumber, CreditMemoNumber, TotalAmountWithTax FROM CreditMemo WHERE ReferenceEntityId = :invoiceId]);
        Map<Id, CreditRow> byMemo = new Map<Id, CreditRow>();
        for (CreditMemo c : memos.values()) {
            CreditRow r = new CreditRow(); r.memoId = c.Id; r.memoNumber = c.CreditMemoNumber != null ? c.CreditMemoNumber : c.DocumentNumber; r.amount = c.TotalAmountWithTax;
            byMemo.put(c.Id, r); s.creditMemos.add(r);
        }
        for (CreditMemoInvApplication a : [SELECT CreditMemoId, InvoiceId, Invoice.InvoiceNumber, Invoice.DocumentNumber, Invoice.TotalAmountWithTax, Invoice.Balance
                                           FROM CreditMemoInvApplication WHERE CreditMemoId IN :memos.keySet() AND Type = 'Applied' AND InvoiceId != :invoiceId]) {
            CreditRow r = byMemo.get(a.CreditMemoId);
            r.invoiceId = a.InvoiceId; r.invoiceNumber = a.Invoice.InvoiceNumber != null ? a.Invoice.InvoiceNumber : a.Invoice.DocumentNumber;
            r.invoiceTotal = a.Invoice.TotalAmountWithTax; r.invoiceBalance = a.Invoice.Balance;
        }
        // credits and payments applied to this invoice
        for (CreditMemoInvApplication a : [SELECT CreditMemoId, CreditMemo.CreditMemoNumber, CreditMemo.DocumentNumber, Amount FROM CreditMemoInvApplication
                                           WHERE InvoiceId = :invoiceId AND Type = 'Applied' AND CreditMemo.ReferenceEntityId != :invoiceId]) {
            CreditRow r = new CreditRow(); r.memoId = a.CreditMemoId; r.memoNumber = a.CreditMemo.CreditMemoNumber != null ? a.CreditMemo.CreditMemoNumber : a.CreditMemo.DocumentNumber;
            r.amount = a.Amount; s.appliedCredits.add(r); s.creditsApplied += a.Amount == null ? 0 : a.Amount;
        }
        for (PaymentLineInvoice p : [SELECT Amount, Type FROM PaymentLineInvoice WHERE InvoiceId = :invoiceId]) {
            Decimal amt = p.Amount == null ? 0 : p.Amount;
            s.paymentsApplied += p.Type == 'Unapplied' ? -amt : amt;
        }
        for (CardPaymentMethod c : [SELECT Id, NickName, CardLastFour FROM CardPaymentMethod WHERE AccountId = :inv.BillingAccountId AND Status = 'Active' ORDER BY CreatedDate DESC LIMIT 1]) {
            s.cardLabel = c.NickName != null ? c.NickName : 'Card ending ' + c.CardLastFour;
            MethodRow m = new MethodRow(); m.id = c.Id; m.label = s.cardLabel; m.channel = 'Card'; s.methods.add(m);
        }
        for (AlternativePaymentMethod a : [SELECT Id, NickName FROM AlternativePaymentMethod WHERE AccountId = :inv.BillingAccountId AND Status = 'Active' AND PaymentMethodType = 'ACH' ORDER BY CreatedDate DESC LIMIT 1]) {
            MethodRow m = new MethodRow(); m.id = a.Id; m.label = a.NickName != null ? a.NickName : 'ACH bank account'; m.channel = 'ACH'; s.methods.add(m);
        }
        MethodRow wire = new MethodRow(); wire.id = 'WIRE'; wire.label = 'Wire received (enter reference)'; wire.channel = 'Wire'; s.methods.add(wire);
        for (Payment p : [SELECT Id, PaymentNumber, Balance, AD_Payment_Channel__c, AD_Remittance_Ref__c FROM Payment WHERE AccountId = :inv.BillingAccountId AND Balance > 0 AND Status = 'Processed' ORDER BY CreatedDate DESC LIMIT 5]) {
            PaymentRow r = new PaymentRow();
            r.id = p.Id; r.paymentNumber = p.PaymentNumber; r.balance = p.Balance; r.channel = p.AD_Payment_Channel__c; r.ref = p.AD_Remittance_Ref__c;
            s.unapplied.add(r);
        }
        for (ProcessInstanceWorkitem w : [SELECT Id, ProcessInstance.ProcessDefinition.Name FROM ProcessInstanceWorkitem
                WHERE ProcessInstance.TargetObjectId = :invoiceId AND ProcessInstance.Status = 'Pending' LIMIT 1]) {
            s.pendingWorkitemId = w.Id;
            s.pendingProcess = w.ProcessInstance.ProcessDefinition.Name;
        }
        for (ProcessInstance pi : [SELECT ProcessDefinition.Name, (SELECT StepStatus, Actor.Name, CreatedDate, Comments FROM StepsAndWorkitems ORDER BY CreatedDate DESC, Id DESC)
                FROM ProcessInstance WHERE TargetObjectId = :invoiceId ORDER BY CreatedDate DESC]) {
            for (ProcessInstanceHistory h : pi.StepsAndWorkitems) {
                HistoryRow r = new HistoryRow();
                r.step = pi.ProcessDefinition.Name;
                r.status = h.StepStatus;
                r.actor = h.Actor.Name;
                r.at = h.CreatedDate;
                r.comments = h.Comments;
                s.history.add(r);
            }
        }
        return s;
    }

    @AuraEnabled
    public static void savePo(Id invoiceId, String po) {
        save(new Invoice(Id = invoiceId, AD_Customer_PO__c = po));
    }

    @AuraEnabled
    public static void saveCreditRequest(Id invoiceId, Decimal amount, String reason) {
        save(new Invoice(Id = invoiceId, AD_Credit_Amount_Requested__c = amount, AD_Credit_Reason__c = reason));
    }

    @AuraEnabled
    public static void submit(Id invoiceId, String comments) {
        Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
        req.setObjectId(invoiceId);
        req.setComments(comments);
        try {
            Approval.ProcessResult r = Approval.process(req);
            if (!r.isSuccess()) { throw fail(String.valueOf(r.getErrors())); }
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw fail('Nothing to submit: this invoice does not meet an approval rule (over $300,000 or a credit while Draft, or a credit request on a posted invoice). ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void decide(Id workitemId, String action, String comments) {
        Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
        req.setWorkitemId(workitemId);
        req.setAction(action == 'Reject' ? 'Reject' : 'Approve');
        req.setComments(comments);
        try {
            Approval.process(req);
        } catch (Exception e) {
            throw fail(e.getMessage());
        }
    }

    @AuraEnabled
    public static void post(Id invoiceId) {
        Invocable.Action a = Invocable.Action.createStandardAction('postDraftInvoice');
        a.setInvocationParameter('invoiceId', invoiceId);
        List<Invocable.Action.Result> res;
        try {
            res = a.invoke();
        } catch (Exception e) {
            throw fail(e.getMessage());
        }
        List<String> msgs = new List<String>();
        for (Invocable.Action.Result r : res) {
            for (Invocable.Action.Error err : r.getErrors()) { msgs.add(err.getMessage()); }
        }
        if (!msgs.isEmpty()) { throw fail(String.join(msgs, '; ')); }
    }

    /** Records a payment (saved card, ACH debit, or a received wire) for any amount up to the open balance and applies it to this invoice. Returns the payment number. */
    @AuraEnabled
    public static String takePayment(Id invoiceId, Decimal amount, String methodId, String reference) {
        Invoice inv = [SELECT Id, Balance, BillingAccountId, CurrencyIsoCode FROM Invoice WHERE Id = :invoiceId];
        if (inv.Balance == null || inv.Balance <= 0) { throw fail('Nothing to pay: this invoice has no open balance.'); }
        if (amount == null) { amount = inv.Balance; }
        amount = amount.setScale(2);
        if (amount <= 0) { throw fail('Enter an amount greater than zero.'); }
        if (amount > inv.Balance) { throw fail('The amount is more than the open balance (' + inv.Balance.format() + '). Record the extra as an unapplied payment instead.'); }
        String channel; Id pmId; String label;
        if (String.isBlank(methodId) || methodId == 'WIRE') {
            channel = 'Wire'; label = 'wire';
            if (String.isBlank(reference)) { throw fail('Enter the wire reference from the bank.'); }
        } else {
            pmId = Id.valueOf(methodId);
            if (pmId.getSobjectType() == CardPaymentMethod.SObjectType) {
                CardPaymentMethod c = [SELECT NickName, CardLastFour, AccountId FROM CardPaymentMethod WHERE Id = :pmId];
                if (c.AccountId != inv.BillingAccountId) { throw fail('That card belongs to another account.'); }
                channel = 'Card'; label = c.NickName != null ? c.NickName : 'card ending ' + c.CardLastFour;
            } else {
                AlternativePaymentMethod m = [SELECT NickName, AccountId FROM AlternativePaymentMethod WHERE Id = :pmId];
                if (m.AccountId != inv.BillingAccountId) { throw fail('That bank account belongs to another account.'); }
                channel = 'ACH'; label = m.NickName != null ? m.NickName : 'ACH';
            }
        }
        String today = Datetime.now().format('yyyyMMdd');
        String depositRef = channel == 'Card' ? 'CARD-SETTLE-' + today : channel == 'ACH' ? 'ACH-DEBIT-' + today : reference;
        Savepoint sp = Database.setSavepoint();
        try {
            Payment p = new Payment(AccountId = inv.BillingAccountId, Amount = amount, CurrencyIsoCode = inv.CurrencyIsoCode,
                Status = 'Processed', Type = 'Sale', ProcessingMode = 'External', PaymentMethodId = pmId,
                EffectiveDate = Datetime.now(), Date = Datetime.now(), AD_Payment_Channel__c = channel,
                AD_Remittance_Ref__c = String.isBlank(reference) ? null : reference, AD_Deposit_Ref__c = depositRef,
                Comments = (amount < inv.Balance ? 'Partial ' : '') + channel + ' payment (' + label + ') from Invoice Controls');
            insert p;
            apply(p.Id, invoiceId, amount);
            return [SELECT PaymentNumber FROM Payment WHERE Id = :p.Id].PaymentNumber;
        } catch (AuraHandledException e) {
            Database.rollback(sp); throw e;
        } catch (Exception e) {
            Database.rollback(sp); throw fail(e.getMessage());
        }
    }

    /** Applies an unapplied payment to this invoice. Amount defaults to the smaller of the payment and invoice balances. */
    @AuraEnabled
    public static void applyPayment(Id invoiceId, Id paymentId, Decimal amount) {
        Invoice inv = [SELECT Id, Balance FROM Invoice WHERE Id = :invoiceId];
        Payment p = [SELECT Id, Balance FROM Payment WHERE Id = :paymentId];
        Decimal max = inv.Balance < p.Balance ? inv.Balance : p.Balance;
        Decimal amt = amount == null ? max : amount;
        if (amt == null || amt <= 0) { throw fail('Nothing to apply.'); }
        if (amt > max) { throw fail('You can apply at most ' + max.format() + '.'); }
        try { apply(paymentId, invoiceId, amt); } catch (Exception e) { throw fail(e.getMessage()); }
    }

    public static void apply(Id paymentId, Id invoiceId, Decimal amt) {
        insert new PaymentLineInvoice(PaymentId = paymentId, InvoiceId = invoiceId, Amount = amt, Type = 'Applied',
            AppliedDate = Datetime.now(), EffectiveDate = Datetime.now(), Comments = 'Applied from Invoice Controls');
    }

    private static void invokeOrFail(Invocable.Action a) {
        List<Invocable.Action.Result> res;
        try { res = a.invoke(); } catch (Exception e) { throw fail(e.getMessage()); }
        List<String> msgs = new List<String>();
        for (Invocable.Action.Result r : res) { for (Invocable.Action.Error err : r.getErrors()) { msgs.add(err.getMessage()); } }
        if (!msgs.isEmpty()) { throw fail(String.join(msgs, '; ')); }
    }

    private static void save(Invoice inv) {
        try {
            update inv;
        } catch (DmlException e) {
            throw fail(e.getDmlMessage(0));
        }
    }

    private static AuraHandledException fail(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}