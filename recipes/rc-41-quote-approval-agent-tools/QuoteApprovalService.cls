/**
 * Core approval logic for the Approvals sub-agent of the Revenue Quote Management
 * agent. Two capabilities:
 *
 *  1. previewApprovals(quoteId) — PRIORITY. Simulates which approvals a Quote will
 *     trigger and who the approvers are, WITHOUT creating or modifying any approval
 *     records. Uses the Advanced Approvals "Preview Approval" Connect REST API
 *     (POST /connect/advanced-approvals/approval-submission/preview) against the
 *     active orchestration RLM_Quote_Smart_Approval. Callout is routed through the
 *     org's existing Named Credential SelfOrgNC.
 *
 *  2. submitForApproval(quoteId, comments) — launches the same orchestration for
 *     real via Flow.Interview (the established RLM_AA_Submit_Approval pattern),
 *     with an idempotency guard so a double-submit does not stack submissions.
 *
 * Approval mechanism: Flow-based Approval Orchestration (processType=ApprovalWorkflow),
 * flow RLM_Quote_Smart_Approval. Live state lives in ApprovalSubmission and the
 * FlowOrchestration* / ApprovalWorkItem objects. Preview may under-report steps
 * gated by runtime/background-step evaluation; previewApprovals() falls back to the
 * live-submission object chain when the API returns nothing usable.
 */
public with sharing class QuoteApprovalService {

    @TestVisible
    private static final String FLOW_API_NAME = 'RLM_Quote_Smart_Approval';
    private static final String OBJECT_API_NAME = 'Quote';
    private static final String NAMED_CREDENTIAL = 'callout:SelfOrgNC';
    private static final String PREVIEW_PATH =
        '/services/data/v67.0/connect/advanced-approvals/approval-submission/preview';
    private static final Set<String> OPEN_SUBMISSION_STATUSES =
        new Set<String>{ 'InProgress', 'Suspended' };

    /** HttpCalloutMock in tests injects the preview response through this hook. */
    @TestVisible
    private static HttpCalloutMock calloutMock;

    public class QuoteApprovalException extends Exception {}

    // ---------------------------------------------------------------------
    // DTOs (serialized to JSON for the agent / returned to callers)
    // ---------------------------------------------------------------------

    public class PreviewResult {
        public Boolean success;
        public String errorMessage;
        public String source;                 // 'preview' | 'liveSubmission'
        public Integer approverCount;
        public String summary;                 // human-readable overview
        public List<ApprovalStep> steps = new List<ApprovalStep>();
    }

    public class ApprovalStep {
        public String chainName;
        public String stepApiName;
        public String stepLabel;               // stage label when available
        public String condition;               // approvalConditionName
        public String assigneeId;              // raw Id, used to resolve assigneeName
        public String assigneeName;
        public String assigneeType;            // User | Group | Queue
        public String assigneeEmail;
        public String status;
    }

    public class SubmitResult {
        public Boolean success;
        public String errorMessage;
        public String submissionStatus;        // Pending | AlreadyPending
        public String summary;
    }

    // ---------------------------------------------------------------------
    // 1. PREVIEW (priority)
    // ---------------------------------------------------------------------

    public static PreviewResult previewApprovals(Id quoteId) {
        PreviewResult result = new PreviewResult();
        validateQuoteId(quoteId);

        // Primary path: simulate via the Preview Approval Connect API (no side effects).
        try {
            List<ApprovalStep> steps = callPreviewApi(quoteId);
            if (steps != null && !steps.isEmpty()) {
                resolveAssigneeNames(steps);
                result.success = true;
                result.source = 'preview';
                result.steps = steps;
                result.approverCount = steps.size();
                result.summary = buildSummary(steps, 'simulated preview');
                return result;
            }
        } catch (Exception e) {
            // Fall through to the live-submission fallback rather than failing hard;
            // the preview API can under-report flows with background-step conditions.
            result.errorMessage = 'Preview API unavailable (' + e.getMessage() + ').';
        }

        // Fallback: report the approvers of an in-flight submission, if any.
        List<ApprovalStep> liveSteps = readLiveSubmissionSteps(quoteId);
        if (!liveSteps.isEmpty()) {
            resolveAssigneeNames(liveSteps);
            result.success = true;
            result.source = 'liveSubmission';
            result.steps = liveSteps;
            result.approverCount = liveSteps.size();
            result.summary = buildSummary(liveSteps, 'in-flight submission');
            return result;
        }

        // Nothing to report either way.
        result.success = true;
        result.source = 'preview';
        result.approverCount = 0;
        result.summary = 'No approvals would be triggered for this quote based on its current values'
            + (String.isBlank(result.errorMessage) ? '.' : ' (' + result.errorMessage + ').');
        result.errorMessage = null;
        return result;
    }

    private static List<ApprovalStep> callPreviewApi(Id quoteId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(NAMED_CREDENTIAL + PREVIEW_PATH);
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setTimeout(30000);
        Map<String, Object> body = new Map<String, Object>{
            'flowApiName' => FLOW_API_NAME,
            'objectApiName' => OBJECT_API_NAME,
            'recordId' => String.valueOf(quoteId)
        };
        req.setBody(JSON.serialize(body));

        HttpResponse res = (calloutMock != null)
            ? calloutMock.respond(req)
            : new Http().send(req);

        if (res.getStatusCode() < 200 || res.getStatusCode() >= 300) {
            throw new QuoteApprovalException(
                'HTTP ' + res.getStatusCode() + ': ' + res.getBody());
        }
        return parsePreviewResponse(res.getBody());
    }

    @TestVisible
    @SuppressWarnings('PMD.ApexDoc')
    private static List<ApprovalStep> parsePreviewResponse(String jsonBody) {
        List<ApprovalStep> steps = new List<ApprovalStep>();
        if (String.isBlank(jsonBody)) {
            return steps;
        }
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        List<Object> chains = (List<Object>) root.get('approvalChainItems');
        if (chains == null) {
            return steps;
        }
        for (Object chainObj : chains) {
            Map<String, Object> chain = (Map<String, Object>) chainObj;
            String chainName = (String) chain.get('approvalChainName');
            List<Object> items = (List<Object>) chain.get('approvalItems');
            if (items == null) {
                continue;
            }
            for (Object itemObj : items) {
                Map<String, Object> item = (Map<String, Object>) itemObj;
                ApprovalStep step = new ApprovalStep();
                step.chainName = chainName;
                step.stepApiName = (String) item.get('stepApiName');
                step.condition = (String) item.get('approvalConditionName');
                step.assigneeType = (String) item.get('assigneeType');
                step.status = (String) item.get('status');

                Map<String, Object> stage = (Map<String, Object>) item.get('stage');
                if (stage != null) {
                    step.stepLabel = (String) stage.get('label');
                }
                step.assigneeId = (String) item.get('assignedTo');
                Map<String, Object> assignee = (Map<String, Object>) item.get('assigneeDetails');
                if (assignee != null) {
                    step.assigneeName = (String) assignee.get('name');
                    step.assigneeEmail = (String) assignee.get('email');
                    if (String.isBlank(step.assigneeType)) {
                        step.assigneeType = (String) assignee.get('type');
                    }
                }
                if (String.isBlank(step.assigneeType) && String.isNotBlank(step.assigneeId)) {
                    step.assigneeType = describeAssigneeType((Id) step.assigneeId);
                }
                // assigneeName is left blank here (rather than falling back to the raw
                // Id) when assigneeDetails is missing; resolveAssigneeNames() bulk-looks
                // it up below so the agent never has to present a raw record Id.
                steps.add(step);
            }
        }
        return steps;
    }

    /**
     * Fallback: derive approvers from the most recent open submission's work items.
     * Reflects an actual in-flight run, not a pure simulation.
     */
    private static List<ApprovalStep> readLiveSubmissionSteps(Id quoteId) {
        List<ApprovalStep> steps = new List<ApprovalStep>();

        List<ApprovalSubmission> submissions = [
            SELECT Id, FlowOrchestrationInstanceId
            FROM ApprovalSubmission
            WHERE RelatedRecordId = :quoteId AND Status IN :OPEN_SUBMISSION_STATUSES
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
        if (submissions.isEmpty()) {
            return steps;
        }

        List<ApprovalWorkItem> workItems = [
            SELECT Id, Status, AssignedToId, AssignedTo.Name,
                   FlowOrchestrationWorkItem.StepInstance.Label,
                   FlowOrchestrationWorkItem.StepInstance.OrchestrationStageName
            FROM ApprovalWorkItem
            WHERE ApprovalSubmissionId = :submissions[0].Id
            ORDER BY CreatedDate ASC
        ];
        for (ApprovalWorkItem wi : workItems) {
            ApprovalStep step = new ApprovalStep();
            step.status = wi.Status;
            if (wi.FlowOrchestrationWorkItem != null && wi.FlowOrchestrationWorkItem.StepInstance != null) {
                step.chainName = wi.FlowOrchestrationWorkItem.StepInstance.OrchestrationStageName;
                step.stepLabel = wi.FlowOrchestrationWorkItem.StepInstance.Label;
            }
            step.assigneeId = String.valueOf(wi.AssignedToId);
            // AssignedTo only resolves for User assignees; Group/Queue assignees are
            // left blank here and picked up by resolveAssigneeNames() below.
            step.assigneeName = (wi.AssignedTo != null) ? wi.AssignedTo.Name : null;
            step.assigneeType = describeAssigneeType(wi.AssignedToId);
            steps.add(step);
        }
        return steps;
    }

    private static String describeAssigneeType(Id assigneeId) {
        if (assigneeId == null) {
            return null;
        }
        String prefix = String.valueOf(assigneeId).substring(0, 3);
        if (prefix == '005') {
            return 'User';
        }
        if (prefix == '00G') {
            return 'Queue';
        }
        return 'Group';
    }

    /**
     * Bulk-resolves human-readable names for any step whose assigneeName wasn't
     * already populated by its source (Preview API assigneeDetails, or the
     * ApprovalWorkItem.AssignedTo relationship, which only covers Users). Without
     * this, Group/Queue assignees — and Users omitted from a preview payload —
     * would surface as raw record Ids to the agent/end user.
     */
    @TestVisible
    private static void resolveAssigneeNames(List<ApprovalStep> steps) {
        Set<Id> userIds = new Set<Id>();
        Set<Id> groupIds = new Set<Id>();
        for (ApprovalStep step : steps) {
            if (String.isNotBlank(step.assigneeName) || String.isBlank(step.assigneeId)) {
                continue;
            }
            Id assigneeId;
            try {
                assigneeId = (Id) step.assigneeId;
            } catch (Exception e) {
                continue;
            }
            if (String.valueOf(assigneeId).startsWith('005')) {
                userIds.add(assigneeId);
            } else {
                groupIds.add(assigneeId);
            }
        }
        if (userIds.isEmpty() && groupIds.isEmpty()) {
            return;
        }

        Map<Id, String> namesById = new Map<Id, String>();
        if (!userIds.isEmpty()) {
            for (User u : [SELECT Id, Name FROM User WHERE Id IN :userIds]) {
                namesById.put(u.Id, u.Name);
            }
        }
        if (!groupIds.isEmpty()) {
            for (Group g : [SELECT Id, Name FROM Group WHERE Id IN :groupIds]) {
                namesById.put(g.Id, g.Name);
            }
        }

        for (ApprovalStep step : steps) {
            if (String.isNotBlank(step.assigneeName) || String.isBlank(step.assigneeId)) {
                continue;
            }
            String resolved = namesById.get(step.assigneeId);
            // Fall back to the raw Id only if the record truly couldn't be resolved
            // (e.g. deleted user/group), rather than silently leaving it blank.
            step.assigneeName = String.isNotBlank(resolved) ? resolved : step.assigneeId;
        }
    }

    private static String buildSummary(List<ApprovalStep> steps, String sourceLabel) {
        if (steps == null || steps.isEmpty()) {
            return 'No approvals would be triggered for this quote (' + sourceLabel + ').';
        }
        // Group steps by chain for a readable overview.
        Map<String, List<ApprovalStep>> byChain = new Map<String, List<ApprovalStep>>();
        for (ApprovalStep step : steps) {
            String key = String.isBlank(step.chainName) ? 'Approval' : step.chainName;
            if (!byChain.containsKey(key)) {
                byChain.put(key, new List<ApprovalStep>());
            }
            byChain.get(key).add(step);
        }

        List<String> parts = new List<String>();
        parts.add(
            'Based on this quote (' + sourceLabel + '), ' + steps.size()
            + ' approval step(s) will be triggered across ' + byChain.size() + ' chain(s):'
        );
        for (String chain : byChain.keySet()) {
            parts.add('\n' + chain + ':');
            for (ApprovalStep step : byChain.get(chain)) {
                String who = String.isBlank(step.assigneeName) ? 'Unassigned' : step.assigneeName;
                String typeSuffix = String.isBlank(step.assigneeType) ? '' : ' (' + step.assigneeType + ')';
                String label = String.isNotBlank(step.stepLabel) ? step.stepLabel
                    : (String.isNotBlank(step.stepApiName) ? step.stepApiName : 'Step');
                String condition = String.isNotBlank(step.condition) ? ' — when: ' + step.condition : '';
                parts.add('  - ' + label + ' → ' + who + typeSuffix + condition);
            }
        }
        return String.join(parts, '\n');
    }

    // ---------------------------------------------------------------------
    // 2. SUBMIT
    // ---------------------------------------------------------------------

    public static SubmitResult submitForApproval(Id quoteId, String comments) {
        SubmitResult result = new SubmitResult();
        validateQuoteId(quoteId);
        try {
            if (hasOpenSubmission(quoteId)) {
                result.success = true;
                result.submissionStatus = 'AlreadyPending';
                result.summary = 'This quote already has an approval in progress; no new submission was created.';
                return result;
            }

            // Orchestration approval steps cannot execute inside Apex tests, so the
            // launch is guarded.
            if (!Test.isRunningTest()) {
                Map<String, Object> inputs = new Map<String, Object>{
                    'recordId' => String.valueOf(quoteId),
                    'submitter' => UserInfo.getUserId(),
                    'submissionComments' => String.isBlank(comments)
                        ? 'Submitted for approval by the Revenue Quote Management agent.'
                        : comments
                };
                Flow.Interview orchestration = Flow.Interview.createInterview(FLOW_API_NAME, inputs);
                orchestration.start();
            }

            result.success = true;
            result.submissionStatus = 'Pending';
            result.summary = 'Quote submitted into the ' + FLOW_API_NAME
                + ' approval orchestration. Approvers will be notified.';
        } catch (Exception e) {
            result.success = false;
            result.errorMessage = 'Could not submit quote for approval: ' + e.getMessage();
        }
        return result;
    }

    // ---------------------------------------------------------------------
    // helpers
    // ---------------------------------------------------------------------

    private static void validateQuoteId(Id quoteId) {
        if (quoteId == null || quoteId.getSobjectType() != Quote.SObjectType) {
            throw new QuoteApprovalException('A valid Quote Id is required.');
        }
    }

    private static Boolean hasOpenSubmission(Id quoteId) {
        return [
            SELECT COUNT()
            FROM ApprovalSubmission
            WHERE RelatedRecordId = :quoteId AND Status IN :OPEN_SUBMISSION_STATUSES
        ] > 0;
    }
}