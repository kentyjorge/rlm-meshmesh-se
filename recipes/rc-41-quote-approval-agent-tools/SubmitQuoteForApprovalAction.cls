/**
 * Invocable action for the Revenue Quote Management agent.
 * Submits a Quote into the active approval orchestration RLM_Quote_Smart_Approval.
 * Idempotent: if an approval is already in progress it reports that instead of
 * launching a duplicate.
 *
 * Thin wrapper over QuoteApprovalService.submitForApproval.
 * Agent Script / Builder target: apex://SubmitQuoteForApprovalAction
 */
public with sharing class SubmitQuoteForApprovalAction {

    @InvocableMethod(
        label='Submit Quote For Approval'
        description='Submits the given Quote into the approval orchestration so approvers are notified. Idempotent — will not create a duplicate if an approval is already in progress. Provide the Quote record Id and optional submission comments.'
    )
    public static List<Result> submitForApproval(List<Request> requests) {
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
            QuoteApprovalService.SubmitResult submit =
                QuoteApprovalService.submitForApproval((Id) req.quoteId, req.comments);
            r.success = submit.success;
            r.errorMessage = submit.errorMessage;
            r.summary = submit.summary;
            r.submissionStatus = submit.submissionStatus;
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not submit quote for approval: ' + e.getMessage();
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

        @InvocableVariable(
            label='Comments'
            description='Optional comments to include with the approval submission.'
        )
        public String comments;
    }

    public class Result {
        @InvocableVariable(
            label='Success'
            description='True if the submission was launched or an approval was already in progress.'
        )
        public Boolean success;

        @InvocableVariable(
            label='Error Message'
            description='Populated when success is false.'
        )
        public String errorMessage;

        @InvocableVariable(
            label='Summary'
            description='Human-readable outcome of the submission for the agent to present to the user.'
        )
        public String summary;

        @InvocableVariable(
            label='Submission Status'
            description='"Pending" if a new approval was launched, or "AlreadyPending" if one was already in progress.'
        )
        public String submissionStatus;
    }
}