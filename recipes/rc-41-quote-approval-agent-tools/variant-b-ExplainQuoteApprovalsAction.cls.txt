// RC-41 VARIANT B (fixed thresholds, no DML). Rename to ExplainQuoteApprovalsAction.cls to use it INSTEAD of the default
// (flow-driven) class. Before deploying, set MANAGER_AT / DIRECTOR_AT / VP_AT / STANDARD_TERMS and DATA_FLOW from the
// target org's pricing approval levels and orchestration step entry conditions (RC-K12). Never copy between customers unchanged.
/**
 * Invocable action (aiquoting MCP tool rca_explainQuoteApprovals): explains WHO must approve a
 * quote, WHY, how much HEADROOM each line has, and WHAT-IF results for proposed line
 * discounts or payment terms. Read-only: no DML is performed.
 *
 *   WHO    : Advanced Approvals Preview Approval API (QuoteApprovalService.previewApprovals), i.e. the
 *            active RLM_Quote_Smart_Approval orchestration evaluated against the saved quote.
 *   LEVEL  : the orchestration's own data subflow RLM_Quote_Approval_Data (DiscountApprovalLevel,
 *            PaymentTerms), which reads Quote.RLM_Approval_Level__c (MAX of line approval levels,
 *            stamped by pricing) and Quote.RLM_Payment_Terms__c.
 *   WHY    : per-line bands using the RLM Quote Smart Approval thresholds:
 *            under 15% none, 15%+ Manager (1), 25%+ Director (2), 35%+ VP (3). Director runs after
 *            Manager approves, VP after Director. Payment Terms step (Manager group) when terms are
 *            not exactly "Net 30".
 *   WHAT-IF: proposed discounts / terms are evaluated with the same bands in memory. The stored level
 *            only changes after the quote is repriced, so the what-if is an estimate until then.
 */
public with sharing class ExplainQuoteApprovalsAction {

    private static final String DATA_FLOW = 'RLM_Quote_Approval_Data';
    @TestVisible private static final Decimal MANAGER_AT = 15;
    @TestVisible private static final Decimal DIRECTOR_AT = 25;
    @TestVisible private static final Decimal VP_AT = 35;
    private static final Decimal NO_APPROVAL_TARGET = 14;
    private static final String STANDARD_TERMS = 'Net 30';

    public class Request {
        @InvocableVariable(label='Quote Id' description='Salesforce Quote record Id (15 or 18 characters).' required=true)
        public String quoteId;
        @InvocableVariable(label='Target Level' description='Optional. Approval level to aim for (0 none, 1 Manager, 2 Director). Headroom then shows the discount each line can go to while staying at or below that level. Defaults to 0.')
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
        @InvocableVariable(label='Current Level' description='Discount approval level from the approval rules: 0 none, 1 Manager, 2 Director, 3 VP.')
        public Integer currentLevel;
        @InvocableVariable(label='Current Level Label' description='Approvers the Preview Approval API says are required (e.g. "Manager Group, Director Group"), or "None".')
        public String currentLevelLabel;
        @InvocableVariable(label='Summary' description='Markdown explanation: who approves, why (lines and thresholds, payment terms), headroom, and the what-if result. Present this to the user.')
        public String summary;
        @InvocableVariable(label='Drivers JSON' description='Why approval is needed: reasons (approver + reason) and the discounted lines (lineId, product, code, segment, discount, band, level).')
        public String driversJson;
        @InvocableVariable(label='Path To Target JSON' description='Lines that must change to reach the target level, with the discount to use and the approximate revenue impact.')
        public String pathToTargetJson;
        @InvocableVariable(label='Headroom JSON' description='Per discounted line: the highest discount that stays at the current level and below 15% (no approval).')
        public String headroomJson;
        @InvocableVariable(label='What-If JSON' description='Predicted level, approvers and reasons for the proposed discounts/payment terms (nothing saved), plus approvers added or removed.')
        public String whatIfJson;
        @InvocableVariable(label='Approvers JSON' description='Approval steps and approver names from the Preview Approval API.')
        public String approversJson;
        @InvocableVariable(label='Threshold Warning' description='Populated when the stored level and the line discounts disagree (quote needs a reprice), or part of the explanation could not be produced.')
        public String thresholdWarning;
    }

    @TestVisible
    private class LineInfo {
        public Id lineId;
        public String product;
        public String code;
        public String segment;
        public Decimal discount;
        public Decimal netTotal;
        public Decimal grossTotal;
    }

    @InvocableMethod(
        label='Explain Quote Approvals'
        description='Explains which approvals a quote needs and who approves (Preview Approval API), why (line discounts against the 15/25/35% Manager/Director/VP thresholds, and payment terms other than Net 30), headroom per line, and a what-if for proposed line discounts or payment terms. Read-only.'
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
        List<Quote> qs = [SELECT Id, Name, Status, RLM_Payment_Terms__c FROM Quote WHERE Id = :quoteId LIMIT 1];
        if (qs.isEmpty()) {
            r.success = false;
            r.errorMessage = 'Quote not found or no access.';
            return r;
        }
        Quote q = qs[0];
        Map<Id, Decimal> proposed = parseProposed(req.proposedDiscountsJson);
        List<String> warnings = new List<String>();

        // 1) WHO: Preview Approval API (callout first, before anything else).
        QuoteApprovalService.PreviewResult preview;
        try {
            preview = QuoteApprovalService.previewApprovals(quoteId);
        } catch (Exception e) {
            warnings.add('Approval preview unavailable: ' + e.getMessage() + '.');
        }
        List<QuoteApprovalService.ApprovalStep> steps =
            (preview != null && preview.steps != null) ? preview.steps : new List<QuoteApprovalService.ApprovalStep>();

        // 2) LEVEL: the orchestration's data subflow (read-only).
        Integer flowLevel;
        String terms = q.RLM_Payment_Terms__c;
        try {
            Flow.Interview fi = Flow.Interview.createInterview(DATA_FLOW, new Map<String, Object>{ 'QuoteId' => String.valueOf(quoteId) });
            fi.start();
            flowLevel = toInt(fi.getVariableValue('DiscountApprovalLevel'));
            terms = (String) fi.getVariableValue('PaymentTerms');
        } catch (Exception e) {
            warnings.add('Approval data unavailable: ' + e.getMessage() + '.');
        }

        // 3) WHY: per-line bands.
        List<LineInfo> lines = loadLines(quoteId);
        Integer lineLevel = maxLevel(lines, null);
        Integer currentLevel = flowLevel != null ? flowLevel : lineLevel;
        if (flowLevel != null && flowLevel != lineLevel) {
            warnings.add('The stored approval level (' + flowLevel + ') does not match the line discounts (' + lineLevel
                + '). Reprice the quote so the approval level is recalculated before submitting.');
        }
        List<Map<String, Object>> reasons = reasonsFor(lines, null, terms);

        Integer target = (req.targetLevel == null || req.targetLevel < 0) ? 0 : Math.min(req.targetLevel, 2);
        List<Map<String, Object>> headroom = headroomFor(lines);
        List<Map<String, Object>> path = pathTo(lines, target);

        // 4) WHAT-IF (in memory).
        Map<String, Object> whatIf;
        if (!proposed.isEmpty() || String.isNotBlank(req.proposedPaymentTerms)) {
            whatIf = buildWhatIf(lines, proposed, terms, req.proposedPaymentTerms, currentLevel);
        }

        r.success = true;
        r.currentLevel = currentLevel;
        r.currentLevelLabel = approverLabel(steps);
        r.approversJson = JSON.serialize(steps);
        r.driversJson = JSON.serialize(new Map<String, Object>{
            'reasons' => reasons, 'discountedLines' => lineMaps(lines), 'paymentTerms' => terms });
        r.headroomJson = JSON.serialize(headroom);
        r.pathToTargetJson = path.isEmpty() ? null : JSON.serialize(new Map<String, Object>{ 'targetLevel' => target, 'changes' => path });
        r.whatIfJson = whatIf == null ? null : JSON.serialize(whatIf);
        r.thresholdWarning = warnings.isEmpty() ? null : String.join(warnings, ' ');
        r.summary = buildSummary(q, steps, preview, currentLevel, terms, reasons, headroom, path, target, whatIf, r.thresholdWarning);
        return r;
    }

    // ------------------------------------------------------------------ rules

    @TestVisible
    private static Integer levelFor(Decimal discount) {
        if (discount == null) return 0;
        if (discount >= VP_AT) return 3;
        if (discount >= DIRECTOR_AT) return 2;
        if (discount >= MANAGER_AT) return 1;
        return 0;
    }

    @TestVisible
    private static String levelName(Integer level) {
        return level == 3 ? 'VP' : level == 2 ? 'Director' : level == 1 ? 'Manager' : 'None';
    }

    private static Decimal ceilingFor(Integer level) {
        // Highest whole-number discount that stays at or below the given level.
        return level >= 2 ? VP_AT - 1 : level == 1 ? DIRECTOR_AT - 1 : NO_APPROVAL_TARGET;
    }

    @TestVisible
    private static Boolean termsNeedApproval(String terms) {
        return terms == null || terms.trim() != STANDARD_TERMS;
    }

    private static Decimal effective(LineInfo l, Map<Id, Decimal> proposed) {
        return (proposed != null && proposed.containsKey(l.lineId)) ? proposed.get(l.lineId) : l.discount;
    }

    private static Integer maxLevel(List<LineInfo> lines, Map<Id, Decimal> proposed) {
        Integer m = 0;
        for (LineInfo l : lines) m = Math.max(m, levelFor(effective(l, proposed)));
        return m;
    }

    @TestVisible
    private static Set<String> rolesFor(Integer level, String terms) {
        Set<String> roles = new Set<String>();
        if (level >= 1) roles.add('Manager');
        if (level >= 2) roles.add('Director');
        if (level >= 3) roles.add('VP');
        if (termsNeedApproval(terms)) roles.add('Payment Terms');
        return roles;
    }

    private static List<Map<String, Object>> reasonsFor(List<LineInfo> lines, Map<Id, Decimal> proposed, String terms) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        Map<Integer, Decimal> threshold = new Map<Integer, Decimal>{ 1 => MANAGER_AT, 2 => DIRECTOR_AT, 3 => VP_AT };
        for (Integer lvl = 1; lvl <= 3; lvl++) {
            List<String> hits = new List<String>();
            for (LineInfo l : lines) {
                Decimal d = effective(l, proposed);
                if (levelFor(d) >= lvl) hits.add(label(l) + ' at ' + fmt(d) + '%');
            }
            if (!hits.isEmpty()) {
                out.add(new Map<String, Object>{
                    'approver' => levelName(lvl),
                    'reason' => 'discount of ' + fmt(threshold.get(lvl)) + '% or more on ' + String.join(hits, ', ')
                        + (lvl > 1 ? ' (runs after ' + levelName(lvl - 1) + ' approves)' : '')
                });
            }
        }
        if (termsNeedApproval(terms)) {
            out.add(new Map<String, Object>{
                'approver' => 'Payment Terms',
                'reason' => 'payment terms are ' + (String.isBlank(terms) ? 'blank' : terms) + ', not Net 30 (routed to the Manager group)'
            });
        }
        return out;
    }

    private static List<Map<String, Object>> headroomFor(List<LineInfo> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (LineInfo l : lines) {
            Integer lvl = levelFor(l.discount);
            out.add(new Map<String, Object>{
                'lineId' => l.lineId, 'product' => label(l), 'currentDiscount' => l.discount, 'currentLevel' => levelName(lvl),
                'maxDiscountAtCurrentLevel' => lvl == 3 ? null : ceilingFor(lvl),
                'maxDiscountWithoutApproval' => NO_APPROVAL_TARGET,
                'headroomAtCurrentLevel' => lvl == 3 ? null : (ceilingFor(lvl) - l.discount)
            });
        }
        return out;
    }

    private static List<Map<String, Object>> pathTo(List<LineInfo> lines, Integer target) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        Decimal ceiling = ceilingFor(target);
        for (LineInfo l : lines) {
            if (levelFor(l.discount) <= target) continue;
            Decimal impact = l.grossTotal == null ? null : (l.grossTotal * (l.discount - ceiling) / 100).setScale(2);
            out.add(new Map<String, Object>{
                'lineId' => l.lineId, 'product' => label(l), 'fromDiscount' => l.discount, 'toDiscount' => ceiling,
                'approxRevenueGain' => impact
            });
        }
        return out;
    }

    private static Map<String, Object> buildWhatIf(List<LineInfo> lines, Map<Id, Decimal> proposed, String terms,
                                                   String proposedTerms, Integer currentLevel) {
        Set<Id> onQuote = new Set<Id>();
        for (LineInfo l : lines) onQuote.add(l.lineId);
        List<Id> foreign = new List<Id>();
        for (Id k : proposed.keySet()) if (!onQuote.contains(k)) foreign.add(k);
        Map<String, Object> m = new Map<String, Object>{
            'proposedDiscounts' => proposed, 'proposedPaymentTerms' => proposedTerms
        };
        if (!foreign.isEmpty()) {
            m.put('evaluated', false);
            m.put('error', 'One or more proposed line Ids are not on this quote: ' + String.join(foreign, ', '));
            return m;
        }
        String newTerms = String.isNotBlank(proposedTerms) ? proposedTerms.trim() : terms;
        Integer newLevel = maxLevel(lines, proposed);
        Set<String> now = rolesFor(currentLevel, terms);
        Set<String> after = rolesFor(newLevel, newTerms);
        Set<String> added = new Set<String>(after);
        added.removeAll(now);
        Set<String> removed = new Set<String>(now);
        removed.removeAll(after);
        Decimal revenueDelta = 0;
        for (LineInfo l : lines) {
            if (proposed.containsKey(l.lineId) && l.grossTotal != null) {
                revenueDelta += l.grossTotal * (l.discount - proposed.get(l.lineId)) / 100;
            }
        }
        m.put('evaluated', true);
        m.put('predictedLevel', newLevel);
        m.put('predictedApprovers', new List<String>(after));
        m.put('approversAdded', new List<String>(added));
        m.put('approversRemoved', new List<String>(removed));
        m.put('predictedReasons', reasonsFor(lines, proposed, newTerms));
        m.put('approxRevenueChange', revenueDelta.setScale(2));
        m.put('note', 'Estimated with the approval thresholds; nothing was saved. The stored level updates when the quote is repriced.');
        return m;
    }

    // ------------------------------------------------------------------ helpers

    private static List<LineInfo> loadLines(Id quoteId) {
        List<LineInfo> out = new List<LineInfo>();
        for (QuoteLineItem li : [
            SELECT Id, Product2.Name, Product2.ProductCode, Discount, TotalPrice, QuoteLineGroup.Name
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
            ORDER BY QuoteLineGroup.SortOrder NULLS FIRST, Discount DESC NULLS LAST
            LIMIT 500
        ]) {
            LineInfo l = new LineInfo();
            l.lineId = li.Id;
            l.product = li.Product2.Name;
            l.code = li.Product2.ProductCode;
            l.segment = li.QuoteLineGroup == null ? null : li.QuoteLineGroup.Name;
            l.discount = li.Discount == null ? 0 : li.Discount;
            l.netTotal = li.TotalPrice;
            l.grossTotal = (li.TotalPrice == null || l.discount >= 100) ? null : li.TotalPrice / (1 - l.discount / 100);
            out.add(l);
        }
        return out;
    }

    private static List<Map<String, Object>> lineMaps(List<LineInfo> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (LineInfo l : lines) {
            if (l.discount <= 0) continue;
            Integer lvl = levelFor(l.discount);
            out.add(new Map<String, Object>{
                'lineId' => l.lineId, 'product' => l.product, 'code' => l.code, 'segment' => l.segment,
                'discount' => l.discount, 'netTotal' => l.netTotal, 'level' => lvl, 'band' => levelName(lvl)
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
                                       Integer level, String terms, List<Map<String, Object>> reasons,
                                       List<Map<String, Object>> headroom, List<Map<String, Object>> path, Integer target,
                                       Map<String, Object> whatIf, String warning) {
        String s = '### Approvals for ' + q.Name + '\n\n';
        s += '**Discount approval level:** ' + level + ' (' + levelName(level) + '). **Payment terms:** '
            + (String.isBlank(terms) ? 'blank' : terms) + '.\n\n';
        if (steps.isEmpty()) {
            s += '**Who approves:** no approval steps according to the approval preview'
                + (preview != null && preview.source == 'liveSubmission' ? ' (in-flight submission)' : '') + '.\n';
        } else {
            s += '**Who approves** (approval preview' + (preview != null && preview.source == 'liveSubmission' ? ', in-flight submission' : '') + '):\n';
            for (QuoteApprovalService.ApprovalStep st : steps) {
                String step = String.isNotBlank(st.condition) ? st.condition : (String.isNotBlank(st.stepApiName) ? st.stepApiName.replace('_', ' ') : st.stepLabel);
                s += '- ' + (String.isNotBlank(step) ? step + ': ' : '')
                    + (String.isNotBlank(st.assigneeName) ? st.assigneeName : '(unassigned)')
                    + (String.isNotBlank(st.status) ? ' (' + st.status + ')' : '') + '\n';
            }
        }
        if (!reasons.isEmpty()) {
            s += '\n**Why:**\n';
            for (Map<String, Object> rsn : reasons) s += '- ' + rsn.get('approver') + ': ' + rsn.get('reason') + '\n';
        } else {
            s += '\n**Why:** no line is at 15% or more and payment terms are Net 30, so no approval is needed.\n';
        }
        if (!path.isEmpty()) {
            s += '\n**To get to ' + (target == 0 ? 'no approval' : levelName(target) + ' only') + ':**\n';
            for (Map<String, Object> p : path) {
                s += '- ' + p.get('product') + ': ' + fmt((Decimal) p.get('fromDiscount')) + '% to ' + fmt((Decimal) p.get('toDiscount')) + '%'
                    + (p.get('approxRevenueGain') == null || (Decimal) p.get('approxRevenueGain') <= 0 ? '' : ' (about +' + fmt((Decimal) p.get('approxRevenueGain')) + ' revenue)') + '\n';
            }
        }
        if (whatIf != null) {
            if (whatIf.get('evaluated') == true) {
                List<Object> pr = (List<Object>) whatIf.get('predictedReasons');
                s += '\n**What-if (not saved):** level ' + whatIf.get('predictedLevel') + '; '
                    + (pr.isEmpty() ? 'no approval would be needed.' : 'approvals would be:') + '\n';
                for (Object o : pr) {
                    Map<String, Object> rsn = (Map<String, Object>) o;
                    s += '- ' + rsn.get('approver') + ': ' + rsn.get('reason') + '\n';
                }
                List<Object> rem = (List<Object>) whatIf.get('approversRemoved');
                List<Object> add = (List<Object>) whatIf.get('approversAdded');
                if (!rem.isEmpty()) s += 'Removes: ' + String.join(toStrings(rem), ', ') + '. ';
                if (!add.isEmpty()) s += 'Adds: ' + String.join(toStrings(add), ', ') + '. ';
                s += 'Approximate revenue change: ' + fmt((Decimal) whatIf.get('approxRevenueChange')) + '.\n';
            } else {
                s += '\n**What-if:** could not be evaluated (' + whatIf.get('error') + ').\n';
            }
        }
        if (String.isNotBlank(warning)) s += '\n_Note: ' + warning + '_\n';
        return s;
    }

    private static String label(LineInfo l) {
        return (l.segment == null ? '' : l.segment + ': ') + l.product;
    }

    private static String fmt(Decimal d) {
        return d == null ? '' : d.setScale(2).stripTrailingZeros().toPlainString();
    }

    private static List<String> toStrings(List<Object> objs) {
        List<String> out = new List<String>();
        for (Object o : objs) out.add(String.valueOf(o));
        return out;
    }

    private static Integer toInt(Object o) {
        return o == null ? 0 : ((Decimal) o).intValue();
    }

    public class ExplainException extends Exception {}
}