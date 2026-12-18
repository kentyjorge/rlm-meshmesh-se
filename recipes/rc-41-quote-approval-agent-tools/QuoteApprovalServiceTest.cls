/**
 * Tests for QuoteApprovalService and its two invocable action wrappers.
 * The Preview Approval callout is injected through QuoteApprovalService.calloutMock;
 * the submit path is guarded by Test.isRunningTest(), so the orchestration launch is
 * not exercised (only the surrounding logic is).
 */
@IsTest
private class QuoteApprovalServiceTest {

    // ------------------------------------------------------------------
    // test data
    // ------------------------------------------------------------------

    private static Id createQuote() {
        Account acct = new Account(Name = 'Approvals Test Account');
        insert acct;
        Opportunity opp = new Opportunity(
            Name = 'Approvals Test Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            AccountId = acct.Id
        );
        insert opp;
        Quote q = new Quote(Name = 'Approvals Test Quote', OpportunityId = opp.Id);
        insert q;
        return q.Id;
    }

    private class PreviewMock implements HttpCalloutMock {
        private Integer statusCode;
        private String body;
        PreviewMock(Integer statusCode, String body) {
            this.statusCode = statusCode;
            this.body = body;
        }
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(statusCode);
            res.setBody(body);
            return res;
        }
    }

    private static String sampleTwoChainPayload() {
        return JSON.serialize(new Map<String, Object>{
            'status' => 'Success',
            'flowOrchestrationDefinitionVersionId' => '0jEDU0000001nZm',
            'approvalChainItems' => new List<Object>{
                new Map<String, Object>{
                    'approvalChainName' => 'DISCOUNT',
                    'approvalItems' => new List<Object>{
                        new Map<String, Object>{
                            'stepApiName' => 'ManagerApprover',
                            'approvalConditionName' => 'Discount > 15%',
                            'assignedTo' => '005XX000001ABCQYA4',
                            'assigneeType' => 'User',
                            'assigneeDetails' => new Map<String, Object>{
                                'id' => '005XX000001ABCQYA4',
                                'name' => 'Morgan Manager',
                                'type' => 'User',
                                'email' => 'morgan@example.com'
                            },
                            'status' => 'In Progress',
                            'stage' => new Map<String, Object>{ 'apiName' => 's1', 'label' => 'Level 1' }
                        }
                    }
                },
                new Map<String, Object>{
                    'approvalChainName' => 'FINANCE',
                    'approvalItems' => new List<Object>{
                        new Map<String, Object>{
                            'stepApiName' => 'PaymentTerms',
                            'approvalConditionName' => 'Payment Term > 90 Days',
                            'assignedTo' => '00GXX000001XYZA2A4',
                            'assigneeType' => 'Group',
                            'assigneeDetails' => new Map<String, Object>{
                                'id' => '00GXX000001XYZA2A4',
                                'name' => 'Finance Queue',
                                'type' => 'Group',
                                'email' => 'finance@example.com'
                            },
                            'status' => 'Not Started',
                            'stage' => new Map<String, Object>{ 'apiName' => 's1', 'label' => 'Level 1' }
                        }
                    }
                }
            }
        });
    }

    // ------------------------------------------------------------------
    // previewApprovals — happy path via mocked API
    // ------------------------------------------------------------------

    @IsTest
    static void previewReturnsStepsAndApprovers() {
        Id quoteId = createQuote();
        QuoteApprovalService.calloutMock = new PreviewMock(200, sampleTwoChainPayload());

        Test.startTest();
        QuoteApprovalService.PreviewResult result = QuoteApprovalService.previewApprovals(quoteId);
        Test.stopTest();

        System.assertEquals(true, result.success, 'preview should succeed');
        System.assertEquals('preview', result.source, 'should come from the simulate API');
        System.assertEquals(2, result.approverCount, 'two steps expected');
        System.assert(result.summary.contains('Morgan Manager'), 'summary should name the user approver');
        System.assert(result.summary.contains('Finance Queue'), 'summary should name the queue approver');
        System.assert(result.summary.contains('DISCOUNT'), 'summary should list the discount chain');
    }

    // ------------------------------------------------------------------
    // parsePreviewResponse — direct unit coverage
    // ------------------------------------------------------------------

    @IsTest
    static void parseHandlesUserAndGroupAssignees() {
        List<QuoteApprovalService.ApprovalStep> steps =
            QuoteApprovalService.parsePreviewResponse(sampleTwoChainPayload());
        System.assertEquals(2, steps.size(), 'both steps parsed');
        QuoteApprovalService.ApprovalStep first = steps[0];
        System.assertEquals('DISCOUNT', first.chainName);
        System.assertEquals('Morgan Manager', first.assigneeName);
        System.assertEquals('User', first.assigneeType);
        System.assertEquals('Level 1', first.stepLabel);
        System.assertEquals('Discount > 15%', first.condition);
    }

    @IsTest
    static void parseHandlesEmptyAndBlank() {
        System.assertEquals(0, QuoteApprovalService.parsePreviewResponse('').size(), 'blank -> empty');
        System.assertEquals(
            0,
            QuoteApprovalService.parsePreviewResponse('{"status":"Success"}').size(),
            'no chains -> empty'
        );
    }

    // ------------------------------------------------------------------
    // resolveAssigneeNames — bulk name resolution when the source data
    // (preview API assigneeDetails, or ApprovalWorkItem.AssignedTo) omitted
    // a human-readable name, e.g. for Group/Queue assignees.
    // ------------------------------------------------------------------

    @IsTest
    static void resolveAssigneeNamesResolvesRealGroup() {
        Group grp = new Group(Name = 'QA Test Public Group', Type = 'Regular');
        insert grp;

        QuoteApprovalService.ApprovalStep step = new QuoteApprovalService.ApprovalStep();
        step.assigneeId = String.valueOf(grp.Id);
        step.assigneeType = 'Group';

        Test.startTest();
        QuoteApprovalService.resolveAssigneeNames(new List<QuoteApprovalService.ApprovalStep>{ step });
        Test.stopTest();

        System.assertEquals('QA Test Public Group', step.assigneeName, 'should resolve the real Group name, not the raw Id');
    }

    @IsTest
    static void resolveAssigneeNamesFallsBackToRawIdWhenUnresolvable() {
        QuoteApprovalService.ApprovalStep step = new QuoteApprovalService.ApprovalStep();
        step.assigneeId = '00GXX000001XYZA2A4';
        step.assigneeType = 'Queue';

        Test.startTest();
        QuoteApprovalService.resolveAssigneeNames(new List<QuoteApprovalService.ApprovalStep>{ step });
        Test.stopTest();

        System.assertEquals(
            '00GXX000001XYZA2A4',
            step.assigneeName,
            'unresolvable Id (e.g. deleted record) should fall back to the raw Id rather than error'
        );
    }

    @IsTest
    static void resolveAssigneeNamesSkipsStepsThatAlreadyHaveAName() {
        QuoteApprovalService.ApprovalStep step = new QuoteApprovalService.ApprovalStep();
        step.assigneeId = '005XX000001ABCQYA4';
        step.assigneeName = 'Already Resolved';

        Test.startTest();
        QuoteApprovalService.resolveAssigneeNames(new List<QuoteApprovalService.ApprovalStep>{ step });
        Test.stopTest();

        System.assertEquals('Already Resolved', step.assigneeName, 'should not overwrite an already-resolved name');
    }

    // ------------------------------------------------------------------
    // previewApprovals — API error falls back gracefully to "no approvals"
    // ------------------------------------------------------------------

    @IsTest
    static void previewFallsBackWhenApiErrors() {
        Id quoteId = createQuote();
        QuoteApprovalService.calloutMock = new PreviewMock(500, 'Internal Server Error');

        Test.startTest();
        QuoteApprovalService.PreviewResult result = QuoteApprovalService.previewApprovals(quoteId);
        Test.stopTest();

        // No live submission exists in test context, so we get the empty-but-successful result.
        System.assertEquals(true, result.success, 'should not hard-fail on API error');
        System.assertEquals(0, result.approverCount, 'no approvals resolvable');
        System.assert(result.summary.contains('No approvals'), 'summary explains nothing triggered');
    }

    @IsTest
    static void previewRejectsBadId() {
        Test.startTest();
        try {
            QuoteApprovalService.previewApprovals(null);
            System.assert(false, 'should have thrown');
        } catch (QuoteApprovalService.QuoteApprovalException e) {
            System.assert(e.getMessage().contains('valid Quote Id'), 'clear validation message');
        }
        Test.stopTest();
    }

    // ------------------------------------------------------------------
    // submitForApproval — guarded launch, idempotency, validation
    // ------------------------------------------------------------------

    @IsTest
    static void submitLaunchesWhenNoOpenSubmission() {
        Id quoteId = createQuote();

        Test.startTest();
        QuoteApprovalService.SubmitResult result = QuoteApprovalService.submitForApproval(quoteId, 'please approve');
        Test.stopTest();

        System.assertEquals(true, result.success, 'submit should succeed');
        System.assertEquals('Pending', result.submissionStatus, 'new submission -> Pending');
        System.assert(result.summary.contains('RLM_Quote_Smart_Approval'), 'names the orchestration');
    }

    @IsTest
    static void submitRejectsBadId() {
        Test.startTest();
        QuoteApprovalService.SubmitResult result;
        Boolean threw = false;
        try {
            result = QuoteApprovalService.submitForApproval(null, null);
        } catch (QuoteApprovalService.QuoteApprovalException e) {
            threw = true;
        }
        Test.stopTest();
        System.assertEquals(true, threw, 'null id should be rejected');
    }

    // ------------------------------------------------------------------
    // action wrappers
    // ------------------------------------------------------------------

    @IsTest
    static void previewActionWraps() {
        Id quoteId = createQuote();
        QuoteApprovalService.calloutMock = new PreviewMock(200, sampleTwoChainPayload());

        PreviewQuoteApprovalsAction.Request req = new PreviewQuoteApprovalsAction.Request();
        req.quoteId = quoteId;

        Test.startTest();
        List<PreviewQuoteApprovalsAction.Result> results =
            PreviewQuoteApprovalsAction.previewApprovals(new List<PreviewQuoteApprovalsAction.Request>{ req });
        Test.stopTest();

        System.assertEquals(1, results.size());
        System.assertEquals(true, results[0].success);
        System.assertEquals(2, results[0].approverCount);
        System.assert(results[0].approvalsJson.contains('Morgan Manager'), 'json carries the steps');
    }

    @IsTest
    static void previewActionHandlesBlankId() {
        PreviewQuoteApprovalsAction.Request req = new PreviewQuoteApprovalsAction.Request();
        req.quoteId = '';

        List<PreviewQuoteApprovalsAction.Result> results =
            PreviewQuoteApprovalsAction.previewApprovals(new List<PreviewQuoteApprovalsAction.Request>{ req });

        System.assertEquals(false, results[0].success);
        System.assert(results[0].errorMessage.contains('Quote Id is required'));
    }

    @IsTest
    static void submitActionWraps() {
        Id quoteId = createQuote();
        SubmitQuoteForApprovalAction.Request req = new SubmitQuoteForApprovalAction.Request();
        req.quoteId = quoteId;
        req.comments = 'go';

        Test.startTest();
        List<SubmitQuoteForApprovalAction.Result> results =
            SubmitQuoteForApprovalAction.submitForApproval(new List<SubmitQuoteForApprovalAction.Request>{ req });
        Test.stopTest();

        System.assertEquals(1, results.size());
        System.assertEquals(true, results[0].success);
        System.assertEquals('Pending', results[0].submissionStatus);
    }

    @IsTest
    static void submitActionHandlesBlankId() {
        SubmitQuoteForApprovalAction.Request req = new SubmitQuoteForApprovalAction.Request();
        req.quoteId = null;

        List<SubmitQuoteForApprovalAction.Result> results =
            SubmitQuoteForApprovalAction.submitForApproval(new List<SubmitQuoteForApprovalAction.Request>{ req });

        System.assertEquals(false, results[0].success);
        System.assert(results[0].errorMessage.contains('Quote Id is required'));
    }
}