@IsTest
private class ExplainQuoteApprovalsActionTest {

    private class PreviewMock implements HttpCalloutMock {
        String body;
        PreviewMock(String body) { this.body = body; }
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody(body);
            return res;
        }
    }

    static final String TWO_STEPS = '{"approvalChainItems":[{"approvalChainName":"Discount","approvalItems":[' +
        '{"stepApiName":"Sales_Leader_Approver","approvalConditionName":"Sales Leader","assigneeType":"Group","status":"Not Submitted","stage":{"label":"Approvals"},"assigneeDetails":{"name":"Sales Leader","type":"Group"}},' +
        '{"stepApiName":"President_Approver","approvalConditionName":"President","assigneeType":"Group","status":"Not Submitted","stage":{"label":"Approvals"},"assigneeDetails":{"name":"President","type":"Group"}}]}]}';
    static final String NO_STEPS = '{"approvalChainItems":[]}';

    @TestSetup
    static void setup() {
        Account acc = new Account(Name = 'Approval Explain Acc');
        insert acc;
        Opportunity opp = new Opportunity(Name = 'Approval Explain Opp', StageName = 'Prospecting',
            CloseDate = Date.today().addMonths(1), AccountId = acc.Id, Type = 'New Business');
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        List<Product2> prods = new List<Product2>{
            new Product2(Name = 'Explain CIAM', ProductCode = 'MSC-001', IsActive = true),
            new Product2(Name = 'Explain Support', ProductCode = 'MSC-SUP', IsActive = true),
            new Product2(Name = 'Explain Generic', ProductCode = 'GEN-1', IsActive = true)
        };
        insert prods;
        List<PricebookEntry> pbes = new List<PricebookEntry>();
        for (Product2 p : prods) pbes.add(new PricebookEntry(Pricebook2Id = stdPb, Product2Id = p.Id, UnitPrice = 1000, IsActive = true));
        insert pbes;
        Quote tx = new Quote(Name = 'Routed Explain Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb, Status = 'Draft');
        Quote gen = new Quote(Name = 'Generic Explain Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb, Status = 'Draft');
        insert new List<Quote>{ tx, gen };
        List<QuoteLineItem> lines = new List<QuoteLineItem>{
            new QuoteLineItem(QuoteId = tx.Id, PricebookEntryId = pbes[0].Id, Product2Id = prods[0].Id, Quantity = 100, UnitPrice = 1000,
                IsPrimarySegment = false, DoesAutomaticallyRenew = false),
            new QuoteLineItem(QuoteId = tx.Id, PricebookEntryId = pbes[1].Id, Product2Id = prods[1].Id, Quantity = 1, UnitPrice = 1000,
                IsPrimarySegment = false, DoesAutomaticallyRenew = false),
            new QuoteLineItem(QuoteId = gen.Id, PricebookEntryId = pbes[2].Id, Product2Id = prods[2].Id, Quantity = 1, UnitPrice = 1000,
                IsPrimarySegment = false, DoesAutomaticallyRenew = false)
        };
        insert lines;
        // Discounts are cleared on insert for ungrouped lines, so set them with an update.
        lines[0].Discount = 30;
        lines[1].Discount = 20;
        lines[2].Discount = 18;
        update lines;
    }

    static Id quoteId(String name) { return [SELECT Id FROM Quote WHERE Name = :name LIMIT 1].Id; }

    static ExplainQuoteApprovalsAction.Result run(Id qid, String proposed, String terms) {
        ExplainQuoteApprovalsAction.Request req = new ExplainQuoteApprovalsAction.Request();
        req.quoteId = qid;
        req.proposedDiscountsJson = proposed;
        req.proposedPaymentTerms = terms;
        return ExplainQuoteApprovalsAction.explain(new List<ExplainQuoteApprovalsAction.Request>{ req })[0];
    }

    @IsTest
    static void approvers_come_from_preview_api() {
        QuoteApprovalService.calloutMock = new PreviewMock(TWO_STEPS);
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Routed Explain Quote'), null, null);
        Test.stopTest();
        System.assertEquals(true, r.success, r.errorMessage);
        System.assertEquals('Sales Leader, President', r.currentLevelLabel);
        System.assert(r.summary.contains('Who approves'), r.summary);
        System.assert(r.summary.contains('President'), r.summary);
        System.assert(r.approversJson.contains('President_Approver'));
        Map<String, Object> drivers = (Map<String, Object>) JSON.deserializeUntyped(r.driversJson);
        System.assertEquals(2, ((List<Object>) drivers.get('discountedLines')).size());
        System.assertEquals(null, r.pathToTargetJson);
        // explain is read-only: the subflow stamp is rolled back (the source org also asserted its reasons field stayed null)
    }

    @IsTest
    static void what_if_is_evaluated_and_rolled_back() {
        QuoteApprovalService.calloutMock = new PreviewMock(TWO_STEPS);
        Id qid = quoteId('Routed Explain Quote');
        List<QuoteLineItem> lines = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :qid ORDER BY Product2.ProductCode];
        String proposed = '{"' + lines[0].Id + '": 0, "' + lines[1].Id + '": 0}';
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(qid, proposed, 'Net 45');
        Test.stopTest();
        System.assertEquals(true, r.success, r.errorMessage);
        System.assertNotEquals(null, r.whatIfJson);
        System.assert(r.summary.contains('What-if'), r.summary);
        for (QuoteLineItem li : [SELECT Discount FROM QuoteLineItem WHERE QuoteId = :qid]) {
            System.assertNotEquals(0, li.Discount, 'what-if must not save discounts');
        }
    }

    @IsTest
    static void no_approvals_and_generic_quote() {
        QuoteApprovalService.calloutMock = new PreviewMock(NO_STEPS);
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Generic Explain Quote'), null, null);
        Test.stopTest();
        System.assertEquals(true, r.success, r.errorMessage);
        System.assertEquals('None', r.currentLevelLabel);
        System.assert(r.summary.contains('No approvals required'), r.summary);
    }

    @IsTest
    static void what_if_with_foreign_line_reports_error() {
        QuoteApprovalService.calloutMock = new PreviewMock(NO_STEPS);
        Id other = [SELECT Id FROM QuoteLineItem WHERE Quote.Name = 'Generic Explain Quote' LIMIT 1].Id;
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Routed Explain Quote'), '{"' + other + '": 5}', null);
        Test.stopTest();
        System.assertEquals(true, r.success, r.errorMessage);
        System.assert(r.whatIfJson.contains('not on this quote'), r.whatIfJson);
        System.assert(r.summary.contains('could not be evaluated'), r.summary);
    }

    @IsTest
    static void errors_and_helpers() {
        System.assertEquals(false, run(null, null, null).success);
        ExplainQuoteApprovalsAction.Result bad = run(quoteId('Routed Explain Quote'), 'not json', null);
        System.assertEquals(false, bad.success);
        System.assert(bad.errorMessage.contains('Proposed Discounts JSON'), bad.errorMessage);

        Id fakeQuote = Id.valueOf(Quote.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
        System.assertEquals(false, run(fakeQuote, null, null).success);

        List<Map<String, Object>> rs = ExplainQuoteApprovalsAction.splitReasons(
            'Deal Desk: Platform Fee removed and annual subscription is $78375, below the $100K minimum. President: subscription discount 30% is above 25%. Sales Leader: term of 12 months is below the 36-month standard.');
        System.assertEquals(3, rs.size());
        System.assertEquals('Deal Desk', rs[0].get('approver'));
        System.assertEquals('President', rs[1].get('approver'));
        System.assertEquals('Sales Leader', rs[2].get('approver'));
        System.assertEquals(0, ExplainQuoteApprovalsAction.splitReasons(null).size());
        System.assertEquals(1, ExplainQuoteApprovalsAction.splitReasons('No prefix here').size());
    }
}