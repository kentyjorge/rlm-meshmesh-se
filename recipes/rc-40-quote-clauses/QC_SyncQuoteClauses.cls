/**
 * customer demo: adds quote clauses from quote data. Called by the record-triggered flows
 * "QC Quote Clauses - On Quote Save" and "QC Quote Clauses - On Services Line".
 * (Quote Clause records are not available to Flow, so the rules live here.)
 *
 * Rules
 *   Data Security and Protection  always
 *   Limitation of Liability       Quote.Include_Limitation_Clause__c checked
 *   Automatic Renewal             Quote.Auto_Renewal_Clause__c checked
 *   Professional Services         a line with RLM_Product_Family__c = Services or Expert Services
 *   Payment Terms (Net 30)        RLM_Payment_Terms__c = Net 30
 *   Payment Terms - Net 45        RLM_Payment_Terms__c = Net 45
 * Never adds a clause that is already on the quote. Only removes Net 30 / Net 45 clauses
 * that this class added (Reason = AUTO_REASON) once the payment terms no longer match.
 */
public with sharing class QC_SyncQuoteClauses {
    public static final String AUTO_REASON = 'Auto-added by clause rules';

    @TestVisible static final String SEC = 'Data Security and Protection';
    @TestVisible static final String LOL = 'Limitation of Liability';
    @TestVisible static final String AR  = 'Automatic Renewal';
    @TestVisible static final String PS  = 'Professional Services';
    @TestVisible static final String N30 = 'Payment Terms';            // Net 30 clause
    @TestVisible static final String N45 = 'Payment Terms – Net 45';

    @InvocableMethod(label='QC Sync Quote Clauses' description='Adds quote clauses based on quote data.')
    public static void syncFromFlow(List<Id> quoteIds) {
        // Fail-safe: a clause-sync problem must never block a Quote save. Without this, an error
        // here surfaces as CANNOT_EXECUTE_FLOW_TRIGGER and stops approvals and pricing flows.
        try {
            sync(new Set<Id>(quoteIds));
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'QC_SyncQuoteClauses skipped: ' + e.getMessage());
        }
    }

    public static void sync(Set<Id> quoteIds) {
        quoteIds.remove(null);
        if (quoteIds.isEmpty()) return;

        Map<String, DocumentClause> library = new Map<String, DocumentClause>();
        List<String> clauseNames = new List<String>{ SEC, LOL, AR, PS, N30, N45 };
        for (DocumentClause d : [SELECT Id, Name, Content FROM DocumentClause
                                 WHERE Status = 'Active' AND Name IN :clauseNames]) {
            library.put(d.Name, d);
        }
        if (library.isEmpty()) return;

        Set<Id> withServices = new Set<Id>();
        // NOTE: filtering the formula field RLM_Product_Family__c in SOQL alongside a bind variable
        // throws "Variable does not exist: tmpVar1" when this runs from a flow, which fails every
        // Quote save org-wide. Filter on the underlying field and evaluate in Apex instead.
        Map<Id, Id> lineToProduct = new Map<Id, Id>();
        Map<Id, Id> lineToQuote = new Map<Id, Id>();
        for (QuoteLineItem l : [SELECT Id, QuoteId, Product2Id FROM QuoteLineItem WHERE QuoteId IN :quoteIds]) {
            lineToProduct.put(l.Id, l.Product2Id);
            lineToQuote.put(l.Id, l.QuoteId);
        }
        Set<Id> servicesProducts = new Set<Id>();
        if (!lineToProduct.isEmpty()) {
            List<Id> productIds = new List<Id>(new Set<Id>(lineToProduct.values()));
            for (Product2 pr : [SELECT Id, Family FROM Product2 WHERE Id IN :productIds]) {
                if (pr.Family == 'Services' || pr.Family == 'Expert Services') servicesProducts.add(pr.Id);
            }
        }
        for (Id lineId : lineToProduct.keySet()) {
            if (servicesProducts.contains(lineToProduct.get(lineId))) withServices.add(lineToQuote.get(lineId));
        }

        Map<Id, List<QuoteClause>> existing = new Map<Id, List<QuoteClause>>();
        for (QuoteClause qc : [SELECT Id, QuoteId, DocumentClauseId, Reason FROM QuoteClause WHERE QuoteId IN :quoteIds]) {
            if (!existing.containsKey(qc.QuoteId)) existing.put(qc.QuoteId, new List<QuoteClause>());
            existing.get(qc.QuoteId).add(qc);
        }

        List<QuoteClause> toCreate = new List<QuoteClause>();
        List<QuoteClause> toDelete = new List<QuoteClause>();
        for (Quote q : [SELECT Id, RLM_Payment_Terms__c, Include_Limitation_Clause__c, Auto_Renewal_Clause__c
                        FROM Quote WHERE Id IN :quoteIds]) {
            Set<String> wanted = new Set<String>{ SEC };
            if (q.Include_Limitation_Clause__c) wanted.add(LOL);
            if (q.Auto_Renewal_Clause__c) wanted.add(AR);
            if (withServices.contains(q.Id)) wanted.add(PS);
            if (q.RLM_Payment_Terms__c == 'Net 30') wanted.add(N30);
            if (q.RLM_Payment_Terms__c == 'Net 45') wanted.add(N45);

            Set<Id> present = new Set<Id>();
            List<QuoteClause> current = existing.containsKey(q.Id) ? existing.get(q.Id) : new List<QuoteClause>();
            for (QuoteClause qc : current) {
                present.add(qc.DocumentClauseId);
                // Remove a payment clause this class added once the terms no longer match
                for (String pay : new List<String>{ N30, N45 }) {
                    DocumentClause d = library.get(pay);
                    if (d != null && qc.DocumentClauseId == d.Id && !wanted.contains(pay) && qc.Reason == AUTO_REASON) {
                        toDelete.add(qc);
                    }
                }
            }
            for (String name : wanted) {
                DocumentClause d = library.get(name);
                if (d == null || present.contains(d.Id)) continue;
                toCreate.add(new QuoteClause(Name = d.Name, DocumentClauseId = d.Id, QuoteId = q.Id,
                    ClauseContent = d.Content, ContentFormatting = 'Non_Formatted', Reason = AUTO_REASON));
            }
        }
        if (!toDelete.isEmpty()) delete toDelete;
        if (!toCreate.isEmpty()) insert toCreate;
    }
}