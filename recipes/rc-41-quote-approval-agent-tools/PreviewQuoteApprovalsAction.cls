/**
 * Invocable action for the Revenue Quote Management agent.
 * PRIORITY action: for a given Quote, tells the user which approvals will be
 * triggered and who the approvers are — based on the active approval
 * orchestration RLM_Quote_Smart_Approval — without submitting or changing anything.
 *
 * Thin wrapper over QuoteApprovalService.previewApprovals (simulates via the
 * Advanced Approvals Preview Approval API).
 * Agent Script / Builder target: apex://PreviewQuoteApprovalsAction
 */
public with sharing class PreviewQuoteApprovalsAction {

    @InvocableMethod(
        label='Preview Quote Approvals'
        description='For a given Quote, returns which approvals will be triggered and who the approvers are, based on the active approval orchestration, without submitting the quote. Provide the Quote record Id.'
    )
    public static List<Result> previewApprovals(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request req : requests) {
            results.add(build(req));
        }
        return results;
    }

    private static Result build(Request req) {
        Result r = new Result();
        try {
            if (req == null || String.isBlank(req.quoteId)) {
                r.success = false;
                r.errorMessage = 'Quote Id is required.';
                return r;
            }
            QuoteApprovalService.PreviewResult preview =
                QuoteApprovalService.previewApprovals((Id) req.quoteId);
            r.success = preview.success;
            r.errorMessage = preview.errorMessage;
            r.summary = preview.summary;
            r.approverCount = preview.approverCount;
            r.source = preview.source;
            r.approvalsJson = JSON.serialize(preview.steps);
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not preview approvals: ' + e.getMessage();
        }
        return r;
    }

    public class Request {
        @InvocableVariable(
            label='Quote Id'
            description='Salesforce Quote record Id (15 or 18 characters). On a Quote record page, use the current record Id.'
            required=true
        )
        public String quoteId;
    }

    public class Result {
        @InvocableVariable(
            label='Success'
            description='True if the approval preview was produced without errors.'
        )
        public Boolean success;

        @InvocableVariable(
            label='Error Message'
            description='Populated when success is false.'
        )
        public String errorMessage;

        @InvocableVariable(
            label='Summary'
            description='Human-readable overview of which approval chains and steps will trigger and who the approvers are, for the agent to present to the user.'
        )
        public String summary;

        @InvocableVariable(
            label='Approver Count'
            description='Number of approval steps that will be triggered for this quote.'
        )
        public Integer approverCount;

        @InvocableVariable(
            label='Source'
            description='How the summary was derived: "preview" (simulated, no side effects) or "liveSubmission" (an approval already in progress).'
        )
        public String source;

        @InvocableVariable(
            label='Approvals JSON'
            description='Full JSON list of approval steps (chain, step, condition, assignee name/type/email, status) for detailed reasoning.'
        )
        public String approvalsJson;
    }
}