/**
 * Generic "explain approvals" context for an AI agent (Slackbot, Agentforce, any MCP client).
 *
 * Instead of hard-coding approval rules in Apex, this action returns three things in one call and
 * lets the agent explain them in plain language:
 *   1. WHO   - the approval steps the active approval orchestration will trigger, from the
 *              Preview Approval API (QuoteApprovalService.previewApprovals): chain, step, condition
 *              name, approver name/type, status. Works with any orchestration on Quote.
 *   2. FACTS - a snapshot of the quote's approval-relevant values: header fields (default set or a
 *              caller-supplied list) and every line with its discount and totals.
 *   3. RULES - an optional plain-text rules digest maintained by the admin (passed in by the agent
 *              from its playbook), so the agent can tie each condition to the facts that met it.
 *
 * No DML, no rollback tricks, no org-specific flow variables. The agent does the reasoning.
 * Requires QuoteApprovalService (Preview Approval API via a Named Credential).
 */
public with sharing class GetQuoteApprovalContextAction {

    // Used when the caller passes no headerFields. Fields that don't exist in the org are skipped.
    @TestVisible
    private static final List<String> DEFAULT_HEADER_FIELDS = new List<String>{
        'Name', 'QuoteNumber', 'Status', 'GrandTotal', 'Subtotal', 'Discount', 'TotalPrice', 'CurrencyIsoCode',
        'ExpirationDate', 'RLM_Payment_Terms__c', 'RLM_TermMonths__c', 'Auto_Renewal_Clause__c', 'Include_Limitation_Clause__c'
    };
    private static final Integer MAX_LINES = 200;

    public class Request {
        @InvocableVariable(label='Quote Id' description='Salesforce Quote record Id (15 or 18 characters).' required=true)
        public String quoteId;
        @InvocableVariable(label='Header Fields' description='Optional comma-separated Quote field API names to include as facts, e.g. "RLM_Payment_Terms__c,Auto_Renewal_Clause__c". Leave blank for the default set. Unknown fields are ignored.')
        public String headerFields;
        @InvocableVariable(label='Rules Digest' description='Optional plain-text description of the approval rules (from the agent playbook), echoed back so the explanation can cite it.')
        public String rulesDigest;
    }

    public class Result {
        @InvocableVariable(label='Success' description='True if the context was produced.')
        public Boolean success;
        @InvocableVariable(label='Error Message' description='Populated when success is false.')
        public String errorMessage;
        @InvocableVariable(label='Approver Count' description='Number of approval steps the preview says will trigger.')
        public Integer approverCount;
        @InvocableVariable(label='Approvals JSON' description='Approval steps from the Preview Approval API: chainName, stepApiName, stepLabel, condition, assigneeName, assigneeType, status.')
        public String approvalsJson;
        @InvocableVariable(label='Quote Facts JSON' description='Quote header values relevant to approval (field label, API name, value).')
        public String quoteFactsJson;
        @InvocableVariable(label='Lines JSON' description='Quote lines with product, code, quantity, discount percent, list and net totals. Sorted by discount, highest first.')
        public String linesJson;
        @InvocableVariable(label='Source' description='"preview" (simulated, no side effects) or "liveSubmission" (an approval already in progress).')
        public String source;
        @InvocableVariable(label='Explain Guidance' description='Instructions for the agent on how to turn this context into an explanation.')
        public String explainGuidance;
    }

    @InvocableMethod(
        label='Get Quote Approval Context'
        description='Returns everything an agent needs to explain a quote\'s approvals in plain language: the approval steps and approvers from the active approval process (simulated preview, nothing is submitted), the quote\'s approval-relevant field values, its lines with discounts, and an optional rules digest. The agent explains which quote values caused each approval and what would avoid it.'
    )
    public static List<Result> getContext(List<Request> requests) {
        List<Result> out = new List<Result>();
        for (Request req : requests) {
            Result r = new Result();
            try {
                r = build(req);
            } catch (Exception e) {
                r.success = false;
                r.errorMessage = 'Could not build approval context: ' + e.getMessage();
            }
            out.add(r);
        }
        return out;
    }

    @TestVisible
    private static Result build(Request req) {
        Result r = new Result();
        if (req == null || String.isBlank(req.quoteId)) {
            r.success = false;
            r.errorMessage = 'Quote Id is required.';
            return r;
        }
        Id quoteId = (Id) req.quoteId.trim();

        // 1) WHO - preview first (callouts are not allowed after DML; this action does no DML anyway).
        QuoteApprovalService.PreviewResult preview = QuoteApprovalService.previewApprovals(quoteId);
        r.source = preview.source;
        r.approverCount = preview.approverCount;
        r.approvalsJson = JSON.serialize(preview.steps);

        // 2) FACTS - header fields, validated against the org schema (no injection, unknown fields skipped).
        Map<String, Schema.SObjectField> quoteFields = Schema.SObjectType.Quote.fields.getMap();
        List<String> wanted = String.isBlank(req.headerFields) ? DEFAULT_HEADER_FIELDS : req.headerFields.split(',');
        List<String> valid = new List<String>();
        for (String f : wanted) {
            String api = f.trim();
            if (String.isNotBlank(api) && quoteFields.containsKey(api.toLowerCase())
                    && quoteFields.get(api.toLowerCase()).getDescribe().isAccessible() && !valid.contains(api)) {
                valid.add(api);
            }
        }
        if (!valid.contains('Id')) valid.add('Id');
        SObject q = Database.query('SELECT ' + String.join(valid, ', ') + ' FROM Quote WHERE Id = :quoteId LIMIT 1');
        List<Map<String, Object>> facts = new List<Map<String, Object>>();
        for (String api : valid) {
            if (api == 'Id') continue;
            facts.add(new Map<String, Object>{
                'field' => quoteFields.get(api.toLowerCase()).getDescribe().getLabel(),
                'apiName' => api,
                'value' => q.get(api)
            });
        }
        r.quoteFactsJson = JSON.serialize(facts);

        // Lines - discount is the most common approval driver.
        List<Map<String, Object>> lines = new List<Map<String, Object>>();
        for (QuoteLineItem li : [SELECT Id, Product2.Name, Product2.ProductCode, Quantity, Discount, ListPrice,
                                        UnitPrice, TotalPrice, StartDate, EndDate
                                 FROM QuoteLineItem WHERE QuoteId = :quoteId
                                 ORDER BY Discount DESC NULLS LAST LIMIT :MAX_LINES]) {
            lines.add(new Map<String, Object>{
                'lineId' => li.Id, 'product' => li.Product2.Name, 'code' => li.Product2.ProductCode,
                'quantity' => li.Quantity, 'discountPercent' => li.Discount, 'listPrice' => li.ListPrice,
                'unitPrice' => li.UnitPrice, 'totalPrice' => li.TotalPrice,
                'startDate' => li.StartDate, 'endDate' => li.EndDate
            });
        }
        r.linesJson = JSON.serialize(lines);

        // 3) Guidance for the agent (and the optional rules digest).
        String guidance =
            'Explain the approvals in plain language. For each step in Approvals JSON, name the approver and use its chainName and condition, '
            + 'the Quote Facts and the Lines to say which values triggered it (for example the highest discounted lines, the payment terms, or a checked clause). '
            + 'If Approver Count is 0, say no approval is needed. Say what would avoid or lower each approval, but present it as a prediction and never change the quote without confirmation. '
            + 'The preview reflects the saved quote only; after any change, call this action again.';
        if (String.isNotBlank(req.rulesDigest)) {
            guidance += ' Approval rules for this org: ' + req.rulesDigest.left(4000);
        }
        r.explainGuidance = guidance;
        r.success = true;
        return r;
    }
}
