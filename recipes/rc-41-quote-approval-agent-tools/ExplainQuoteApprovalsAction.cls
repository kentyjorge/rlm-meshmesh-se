/**
 * Invocable action: explains WHO must approve a quote, WHY, and WHAT-IF results for proposed
 * discounts / payment terms, without hard-coded thresholds.
 *
 *   WHO  : the Advanced Approvals Preview Approval API (QuoteApprovalService.previewApprovals),
 *          i.e. the active RLM_Quote_Smart_Approval orchestration evaluated against the saved quote.
 *   WHY  : the orchestration's own data subflow RLM_Quote_Approval_Data (rule reasons, levels,
 *          Deal Desk, payment terms). It is run inside a savepoint and rolled back, so nothing is saved.
 *   WHAT-IF: proposed line discounts / payment terms are applied inside a savepoint, the same subflow
 *          is run, and everything is rolled back. (The Preview API itself can only evaluate the saved
 *          quote, and no callout is allowed after uncommitted changes, so the preview runs first.)
 *
 * MCP tool: aa:apex-ExplainQuoteApprovalsAction
 */
public with sharing class ExplainQuoteApprovalsAction {

    private static final String DATA_FLOW = 'RLM_Quote_Approval_Data';
    private static final Pattern REASON_SPLIT = Pattern.compile('(?<=\\.)\\s+(?=[A-Z][A-Za-z ]{2,30}: )');

    public class Request {
        @InvocableVariable(label='Quote Id' description='Salesforce Quote record Id (15 or 18 characters).' required=true)
        public String quoteId;
        @InvocableVariable(label='Target Level' description='Deprecated; ignored. Use Proposed Discounts JSON to test a change.')
        public Integer targetLevel;
        @InvocableVariable(label='Proposed Discounts JSON' description='Optional what-if. JSON object mapping QuoteLineItem Id to a proposed discount percent, e.g. {"0QLxx...":12,"0QLyy...":20}. Lines not listed keep their current discount. Nothing is saved.')
        public String proposedDiscountsJson;
        @InvocableVariable(label='Proposed Payment Terms' description='Optional what-if, e.g. "Net 30", "Net 45", "Net 60". Nothing is saved.')
        public String proposedPaymentTerms;
    }

    public class Result {
        @InvocableVariable(label='Success' description='True if the explanation was produced.')
        public Boolean success;
        @InvocableVariable(label='Error Message' description='Populated when success is false.')
        public String errorMessage;
        @InvocableVariable(label='Current Level' description='Approval level from the org approval rules (rule-routed quotes: 0 none, 1 Sales Leader, 2 President; other quotes: discount approval level).')
        public Integer currentLevel;
        @InvocableVariable(label='Current Level Label' description='Approvers that the Preview Approval API says will be required, e.g. "Sales Leader, President", or "None".')
        public String currentLevelLabel;
        @InvocableVariable(label='Summary' description='Markdown explanation: who approves (Preview Approval API), why (the approval rules that fired, with the values that triggered them), the discounted lines, and the what-if result. Present this to the user.')
        public String summary;
        @InvocableVariable(label='Drivers JSON' description='Why approval is needed: the reasons produced by the approval rules (approver + reason text), plus the discounted lines (lineId, product, code, segment, discount).')
        public String driversJson;
        @InvocableVariable(label='Path To Target JSON' description='Deprecated; always empty. Use Proposed Discounts JSON to test changes.')
        public String pathToTargetJson;
        @InvocableVariable(label='Headroom JSON' description='Deprecated; always empty.')
        public String headroomJson;
        @InvocableVariable(label='What-If JSON' description='Approval level, reasons and approvers predicted by the org approval rules for the proposed discounts/payment terms (rolled back; nothing saved), and which approvers would be added or removed.')
        public String whatIfJson;
        @InvocableVariable(label='Approvers JSON' description='Approval steps and approver names from the Preview Approval API.')
        public String approversJson;
        @InvocableVariable(label='Threshold Warning' description='Populated when the Preview Approval API and the approval rules disagree, or when part of the explanation could not be produced.')
        public String thresholdWarning;
    }

    /** Output of one run of the approval data subflow. */
    @TestVisible
    private class Evaluation {
        public Boolean ok = false;
        public String error;
        public Boolean isRuleRouted = false;
        public Integer ruleLevel = 0;
        public Integer discountLevel = 0;
        public Boolean dealDesk = false;
        public String paymentTerms;
        public Decimal annualSubscription;
        public List<Map<String, Object>> reasons = new List<Map<String, Object>>();
    }

    @InvocableMethod(
        label='Explain Quote Approvals'
        description='Explains which approvals a quote needs and who approves (from the Preview Approval API, i.e. the active approval process), why each approval is triggered (the org approval rules, e.g. discount, term, uplift and platform-fee rules, with the actual values), and the discounted lines. Supports a what-if with proposed line discounts or payment terms, evaluated by the same rules and rolled back so nothing is saved.'
    )
    public static List<Result> explain(List<Request> requests) {
        List<Result> out = new List<Result>();
        for (Request req : requests) {
            Result r = new Result();
            try {
                r = run(req);
            } catch (Exception e) {
                r.success = false;
                r.errorMessage = 'Could not explain approvals: ' + e.getMessage();
            }
            out.add(r);
        }
        return out;
    }

    @TestVisible
    private static Result run(Request req) {
        Result r = new Result();
        if (req == null || String.isBlank(req.quoteId)) {
            r.success = false;
            r.errorMessage = 'Quote Id is required.';
            return r;
        }
        Id quoteId = (Id) req.quoteId.trim();
        List<Quote> qs = [SELECT Id, Name, Status, GrandTotal, CurrencyIsoCode FROM Quote WHERE Id = :quoteId LIMIT 1];
        if (qs.isEmpty()) {
            r.success = false;
            r.errorMessage = 'Quote not found or no access.';
            return r;
        }
        Quote q = qs[0];
        List<String> warnings = new List<String>();

        // 1) WHO: Preview Approval API. Must run before any DML (no callouts after uncommitted work).
        QuoteApprovalService.PreviewResult preview;
        try {
            preview = QuoteApprovalService.previewApprovals(quoteId);
        } catch (Exception e) {
            warnings.add('Approval preview unavailable: ' + e.getMessage());
        }
        List<QuoteApprovalService.ApprovalStep> steps =
            (preview != null && preview.steps != null) ? preview.steps : new List<QuoteApprovalService.ApprovalStep>();

        // 2) WHY: the orchestration's data subflow, rolled back.
        Evaluation cur = evaluate(quoteId, null, null);
        if (!cur.ok) warnings.add('Approval reasons unavailable: ' + cur.error);

        // 3) WHAT-IF: same subflow with proposed values, rolled back.
        Map<String, Object> whatIf;
        if (String.isNotBlank(req.proposedDiscountsJson) || String.isNotBlank(req.proposedPaymentTerms)) {
            Map<Id, Decimal> proposed = parseProposed(req.proposedDiscountsJson);
            Evaluation wi = evaluate(quoteId, proposed, req.proposedPaymentTerms);
            whatIf = buildWhatIf(wi, cur, steps, proposed, req.proposedPaymentTerms);
        }

        List<Map<String, Object>> lines = discountedLines(quoteId);

        if (cur.ok && cur.reasons.isEmpty() && !steps.isEmpty() && cur.isRuleRouted) {
            warnings.add('The approval preview lists approvers but the approval rules returned no reasons; check the approval process conditions.');
        }
        if (cur.ok && !cur.reasons.isEmpty() && steps.isEmpty() && preview != null && preview.success == true) {
            warnings.add('The approval rules returned reasons but the approval preview lists no approvers; check the approval process and its approver groups.');
        }

        r.success = true;
        r.currentLevel = cur.isRuleRouted ? cur.ruleLevel : cur.discountLevel;
        r.currentLevelLabel = approverLabel(steps);
        r.approversJson = JSON.serialize(steps);
        r.driversJson = JSON.serialize(new Map<String, Object>{ 'reasons' => cur.reasons, 'discountedLines' => lines });
        r.whatIfJson = whatIf == null ? null : JSON.serialize(whatIf);
        r.thresholdWarning = warnings.isEmpty() ? null : String.join(warnings, ' ');
        r.summary = buildSummary(q, steps, preview, cur, lines, whatIf, r.thresholdWarning);
        return r;
    }

    // ------------------------------------------------------------------ rule evaluation (rolled back)

    @TestVisible
    private static Evaluation evaluate(Id quoteId, Map<Id, Decimal> proposedDiscounts, String proposedTerms) {
        Evaluation ev = new Evaluation();
        Savepoint sp = Database.setSavepoint();
        try {
            if (proposedDiscounts != null && !proposedDiscounts.isEmpty()) {
                List<QuoteLineItem> upd = new List<QuoteLineItem>();
                for (QuoteLineItem li : [SELECT Id FROM QuoteLineItem WHERE QuoteId = :quoteId AND Id IN :proposedDiscounts.keySet()]) {
                    upd.add(new QuoteLineItem(Id = li.Id, Discount = proposedDiscounts.get(li.Id)));
                }
                if (upd.size() != proposedDiscounts.size()) {
                    throw new ExplainException('One or more proposed line Ids are not on this quote.');
                }
                update upd;
            }
            if (String.isNotBlank(proposedTerms)) {
                update new Quote(Id = quoteId, RLM_Payment_Terms__c = proposedTerms.trim());
            }
            Flow.Interview fi = Flow.Interview.createInterview(DATA_FLOW, new Map<String, Object>{ 'QuoteId' => String.valueOf(quoteId) });
            fi.start();
            ev.isRuleRouted = toBool(fi.getVariableValue('IsRuleRouted'));
            ev.ruleLevel = toInt(fi.getVariableValue('RuleApprovalLevel'));
            ev.discountLevel = toInt(fi.getVariableValue('DiscountApprovalLevel'));
            ev.dealDesk = toBool(fi.getVariableValue('DealDeskRequired'));
            ev.paymentTerms = (String) fi.getVariableValue('PaymentTerms');
            Object annual = fi.getVariableValue('AnnualSubscription');
            ev.annualSubscription = annual == null ? null : (Decimal) annual;
            ev.reasons = splitReasons((String) fi.getVariableValue('RuleReasons'));
            ev.ok = true;
        } catch (Exception e) {
            ev.ok = false;
            ev.error = e.getMessage();
        } finally {
            Database.rollback(sp);
        }
        return ev;
    }

    /** "Deal Desk: ... . President: ... ." -> [{approver: Deal Desk, reason: ...}, ...] */
    @TestVisible
    private static List<Map<String, Object>> splitReasons(String text) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (String.isBlank(text)) return out;
        String marked = REASON_SPLIT.matcher(text.trim()).replaceAll('\n');
        for (String part : marked.split('\n')) {
            String p = part.trim();
            if (String.isBlank(p)) continue;
            Integer colon = p.indexOf(': ');
            String approver = colon > 0 ? p.substring(0, colon) : 'Approval';
            String reason = colon > 0 ? p.substring(colon + 2) : p;
            out.add(new Map<String, Object>{ 'approver' => approver, 'reason' => reason });
        }
        return out;
    }

    private static Map<String, Object> buildWhatIf(Evaluation wi, Evaluation cur, List<QuoteApprovalService.ApprovalStep> steps,
                                                   Map<Id, Decimal> proposed, String terms) {
        Map<String, Object> m = new Map<String, Object>{
            'proposedDiscounts' => proposed, 'proposedPaymentTerms' => terms, 'evaluated' => wi.ok
        };
        if (!wi.ok) {
            m.put('error', wi.error);
            return m;
        }
        Set<String> now = approverRoles(cur);
        Set<String> after = approverRoles(wi);
        Set<String> added = new Set<String>(after);
        added.removeAll(now);
        Set<String> removed = new Set<String>(now);
        removed.removeAll(after);
        m.put('predictedLevel', wi.isRuleRouted ? wi.ruleLevel : wi.discountLevel);
        m.put('predictedReasons', wi.reasons);
        m.put('predictedApprovers', new List<String>(after));
        m.put('approversAdded', new List<String>(added));
        m.put('approversRemoved', new List<String>(removed));
        m.put('predictedAnnualSubscription', wi.annualSubscription);
        m.put('note', 'Evaluated by the org approval rules with the proposed values, then rolled back. The approval preview reflects the saved quote only.');
        return m;
    }

    private static Set<String> approverRoles(Evaluation ev) {
        Set<String> roles = new Set<String>();
        for (Map<String, Object> rsn : ev.reasons) roles.add((String) rsn.get('approver'));
        if (!ev.isRuleRouted && ev.discountLevel > 0) roles.add('Discount approval level ' + ev.discountLevel);
        return roles;
    }

    // ------------------------------------------------------------------ helpers

    private static List<Map<String, Object>> discountedLines(Id quoteId) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (QuoteLineItem li : [
            SELECT Id, Product2.Name, Product2.ProductCode, Discount, TotalPrice, QuoteLineGroup.Name
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND Discount > 0
            ORDER BY QuoteLineGroup.SortOrder NULLS FIRST, Discount DESC
            LIMIT 200
        ]) {
            out.add(new Map<String, Object>{
                'lineId' => li.Id, 'product' => li.Product2.Name, 'code' => li.Product2.ProductCode,
                'segment' => li.QuoteLineGroup == null ? null : li.QuoteLineGroup.Name,
                'discount' => li.Discount, 'netTotal' => li.TotalPrice
            });
        }
        return out;
    }

    @TestVisible
    private static Map<Id, Decimal> parseProposed(String jsonText) {
        Map<Id, Decimal> out = new Map<Id, Decimal>();
        if (String.isBlank(jsonText)) return out;
        Map<String, Object> raw;
        try {
            raw = (Map<String, Object>) JSON.deserializeUntyped(jsonText);
        } catch (Exception e) {
            throw new ExplainException('Proposed Discounts JSON must be an object like {"0QLxx...": 12}.');
        }
        for (String k : raw.keySet()) {
            Object v = raw.get(k);
            out.put((Id) k, v == null ? 0 : Decimal.valueOf(String.valueOf(v)));
        }
        return out;
    }

    private static String approverLabel(List<QuoteApprovalService.ApprovalStep> steps) {
        List<String> names = new List<String>();
        for (QuoteApprovalService.ApprovalStep s : steps) {
            String n = String.isNotBlank(s.assigneeName) ? s.assigneeName : s.condition;
            if (String.isNotBlank(n) && !names.contains(n)) names.add(n);
        }
        return names.isEmpty() ? 'None' : String.join(names, ', ');
    }

    private static String buildSummary(Quote q, List<QuoteApprovalService.ApprovalStep> steps, QuoteApprovalService.PreviewResult preview,
                                       Evaluation cur, List<Map<String, Object>> lines, Map<String, Object> whatIf, String warning) {
        String s = '### Approvals for ' + q.Name + '\n\n';
        if (steps.isEmpty()) {
            s += '**No approvals required** according to the approval preview' +
                (preview != null && preview.source == 'liveSubmission' ? ' (in-flight submission)' : '') + '.\n';
        } else {
            s += '**Who approves** (approval preview' + (preview != null && preview.source == 'liveSubmission' ? ', in-flight submission' : '') + '):\n';
            for (QuoteApprovalService.ApprovalStep st : steps) {
                s += '- ' + (String.isNotBlank(st.assigneeName) ? st.assigneeName : '(unassigned)') +
                    (String.isNotBlank(st.condition) ? ': rule "' + st.condition + '"' : '') +
                    (String.isNotBlank(st.status) ? ' (' + st.status + ')' : '') + '\n';
            }
        }
        if (cur.ok && !cur.reasons.isEmpty()) {
            s += '\n**Why:**\n';
            for (Map<String, Object> rsn : cur.reasons) s += '- ' + rsn.get('approver') + ': ' + rsn.get('reason') + '\n';
        } else if (cur.ok && !cur.isRuleRouted && !steps.isEmpty()) {
            s += '\n**Why:** discount approval level ' + cur.discountLevel +
                (String.isNotBlank(cur.paymentTerms) ? '; payment terms ' + cur.paymentTerms : '') + '. See the discounted lines below.\n';
        }
        if (!lines.isEmpty()) {
            s += '\n**Discounted lines:**\n';
            Integer shown = 0;
            for (Map<String, Object> l : lines) {
                if (shown++ == 15) { s += '- ... ' + (lines.size() - 15) + ' more\n'; break; }
                s += '- ' + (l.get('segment') == null ? '' : l.get('segment') + ': ') + l.get('product') + ' at ' +
                    ((Decimal) l.get('discount')).setScale(2).stripTrailingZeros().toPlainString() + '%\n';
            }
        }
        if (whatIf != null) {
            if (whatIf.get('evaluated') == true) {
                List<Object> pr = (List<Object>) whatIf.get('predictedReasons');
                s += '\n**What-if (not saved):** ' + (pr.isEmpty() ? 'no approval would be needed.' : 'approvals would be:') + '\n';
                for (Object o : pr) {
                    Map<String, Object> rsn = (Map<String, Object>) o;
                    s += '- ' + rsn.get('approver') + ': ' + rsn.get('reason') + '\n';
                }
                List<Object> rem = (List<Object>) whatIf.get('approversRemoved');
                List<Object> add = (List<Object>) whatIf.get('approversAdded');
                if (!rem.isEmpty()) s += 'Removes: ' + String.join(toStrings(rem), ', ') + '. ';
                if (!add.isEmpty()) s += 'Adds: ' + String.join(toStrings(add), ', ') + '. ';
                if (!rem.isEmpty() || !add.isEmpty()) s += '\n';
            } else {
                s += '\n**What-if:** could not be evaluated (' + whatIf.get('error') + ').\n';
            }
        }
        if (String.isNotBlank(warning)) s += '\n_Note: ' + warning + '_\n';
        return s;
    }

    private static List<String> toStrings(List<Object> objs) {
        List<String> out = new List<String>();
        for (Object o : objs) out.add(String.valueOf(o));
        return out;
    }

    private static Boolean toBool(Object o) {
        return o == null ? false : (Boolean) o;
    }

    private static Integer toInt(Object o) {
        return o == null ? 0 : ((Decimal) o).intValue();
    }

    public class ExplainException extends Exception {}
}