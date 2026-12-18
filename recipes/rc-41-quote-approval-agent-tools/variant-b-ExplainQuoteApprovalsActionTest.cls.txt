// RC-41 VARIANT B test. Rename to ExplainQuoteApprovalsActionTest.cls together with the variant class.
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

    static final String TWO_STEPS = '{"approvalChainItems":[{"approvalChainName":"Quote Approval Level 1","approvalItems":[' +
        '{"stepApiName":"Manager_Approver","approvalConditionName":"Discount level 1+","assigneeType":"Group","status":"Not Submitted","stage":{"label":"Manager Approver"},"assigneeDetails":{"name":"Manager Group","type":"Group"}},' +
        '{"stepApiName":"Director_Approver","approvalConditionName":"Discount level 2+","assigneeType":"Group","status":"Not Submitted","stage":{"label":"Director Approver"},"assigneeDetails":{"name":"Director Group","type":"Group"}}]}]}';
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
            new Product2(Name = 'Explain Platform', ProductCode = 'ZZX-PLAT', IsActive = true),
            new Product2(Name = 'Explain Support', ProductCode = 'ZZX-SUP', IsActive = true),
            new Product2(Name = 'Explain Clean', ProductCode = 'ZZX-CLN', IsActive = true)
        };
        insert prods;
        List<PricebookEntry> pbes = new List<PricebookEntry>();
        for (Product2 p : prods) pbes.add(new PricebookEntry(Pricebook2Id = stdPb, Product2Id = p.Id, UnitPrice = 1000, IsActive = true));
        insert pbes;
        Quote big = new Quote(Name = 'Discounted Explain Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb, Status = 'Draft',
            RLM_Payment_Terms__c = 'Net 45');
        Quote clean = new Quote(Name = 'Clean Explain Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb, Status = 'Draft',
            RLM_Payment_Terms__c = 'Net 30');
        insert new List<Quote>{ big, clean };
        List<QuoteLineItem> lines = new List<QuoteLineItem>{
            new QuoteLineItem(QuoteId = big.Id, PricebookEntryId = pbes[0].Id, Product2Id = prods[0].Id, Quantity = 10, UnitPrice = 1000, Discount = 30),
            new QuoteLineItem(QuoteId = big.Id, PricebookEntryId = pbes[1].Id, Product2Id = prods[1].Id, Quantity = 1, UnitPrice = 1000, Discount = 20),
            new QuoteLineItem(QuoteId = clean.Id, PricebookEntryId = pbes[2].Id, Product2Id = prods[2].Id, Quantity = 1, UnitPrice = 1000, Discount = 10)
        };
        insert lines;
    }

    static Id quoteId(String name) { return [SELECT Id FROM Quote WHERE Name = :name LIMIT 1].Id; }

    static ExplainQuoteApprovalsAction.Result run(Id qid, String proposed, String terms, Integer target) {
        ExplainQuoteApprovalsAction.Request req = new ExplainQuoteApprovalsAction.Request();
        req.quoteId = qid;
        req.proposedDiscountsJson = proposed;
        req.proposedPaymentTerms = terms;
        req.targetLevel = target;
        return ExplainQuoteApprovalsAction.explain(new List<ExplainQuoteApprovalsAction.Request>{ req })[0];
    }

    @IsTest
    static void explains_who_why_and_headroom() {
        QuoteApprovalService.calloutMock = new PreviewMock(TWO_STEPS);
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Discounted Explain Quote'), null, null, null);
        Test.stopTest();
        System.assertEquals(true, r.success, 'err: ' + r.errorMessage);
        System.assertEquals('Manager Group, Director Group', r.currentLevelLabel);
        System.assert(r.summary.contains('Who approves'), r.summary);
        System.assert(r.summary.contains('Director'), r.summary);
        System.assert(r.summary.contains('Net 45'), r.summary);
        Map<String, Object> drivers = (Map<String, Object>) JSON.deserializeUntyped(r.driversJson);
        System.assertEquals(2, ((List<Object>) drivers.get('discountedLines')).size());
        List<Object> reasons = (List<Object>) drivers.get('reasons');
        // Manager (20% and 30%), Director (30%), Payment Terms (Net 45)
        System.assertEquals(3, reasons.size(), r.driversJson);
        System.assertNotEquals(null, r.headroomJson);
        Map<String, Object> path = (Map<String, Object>) JSON.deserializeUntyped(r.pathToTargetJson);
        System.assertEquals(2, ((List<Object>) path.get('changes')).size());
        // Pricing does not run in tests, so the stored level (0) disagrees with the 30% line (2).
        System.assertNotEquals(null, r.thresholdWarning);
        System.assert(r.thresholdWarning.contains('Reprice'), r.thresholdWarning);
    }

    @IsTest
    static void what_if_is_evaluated_without_saving() {
        QuoteApprovalService.calloutMock = new PreviewMock(TWO_STEPS);
        Id qid = quoteId('Discounted Explain Quote');
        List<QuoteLineItem> lines = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :qid ORDER BY Product2.ProductCode];
        String proposed = '{"' + lines[0].Id + '": 10, "' + lines[1].Id + '": 0}';
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(qid, proposed, 'Net 30', null);
        Test.stopTest();
        System.assertEquals(true, r.success, 'err: ' + r.errorMessage);
        Map<String, Object> wi = (Map<String, Object>) JSON.deserializeUntyped(r.whatIfJson);
        System.assertEquals(true, wi.get('evaluated'));
        System.assertEquals(0, wi.get('predictedLevel'));
        System.assertEquals(0, ((List<Object>) wi.get('predictedReasons')).size());
        System.assert(((List<Object>) wi.get('approversRemoved')).contains('Payment Terms'), r.whatIfJson);
        System.assert(r.summary.contains('What-if'), r.summary);
        // nothing saved
        for (QuoteLineItem li : [SELECT Discount FROM QuoteLineItem WHERE QuoteId = :qid]) {
            System.assert(li.Discount == 30 || li.Discount == 20, 'discount must be unchanged');
        }
        System.assertEquals('Net 45', [SELECT RLM_Payment_Terms__c FROM Quote WHERE Id = :qid].RLM_Payment_Terms__c);
    }

    @IsTest
    static void what_if_adds_vp_and_target_level() {
        QuoteApprovalService.calloutMock = new PreviewMock(NO_STEPS);
        Id qid = quoteId('Discounted Explain Quote');
        Id lineId = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :qid AND Discount = 20 LIMIT 1].Id;
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(qid, '{"' + lineId + '": 40}', null, 1);
        Test.stopTest();
        System.assertEquals(true, r.success, 'err: ' + r.errorMessage);
        Map<String, Object> wi = (Map<String, Object>) JSON.deserializeUntyped(r.whatIfJson);
        System.assertEquals(3, wi.get('predictedLevel'));
        System.assert(((List<Object>) wi.get('approversAdded')).contains('VP'), r.whatIfJson);
        Map<String, Object> path = (Map<String, Object>) JSON.deserializeUntyped(r.pathToTargetJson);
        System.assertEquals(1, path.get('targetLevel'));
        System.assertEquals(1, ((List<Object>) path.get('changes')).size(), 'only the 30% line is above Manager');
        System.assertEquals('None', r.currentLevelLabel);
    }

    @IsTest
    static void clean_quote_needs_no_approval() {
        QuoteApprovalService.calloutMock = new PreviewMock(NO_STEPS);
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Clean Explain Quote'), null, null, null);
        Test.stopTest();
        System.assertEquals(true, r.success, 'err: ' + r.errorMessage);
        System.assertEquals(0, r.currentLevel);
        System.assertEquals(null, r.pathToTargetJson);
        System.assertEquals(null, r.thresholdWarning);
        System.assert(r.summary.contains('no approval is needed'), r.summary);
    }

    @IsTest
    static void foreign_line_in_what_if_is_reported() {
        QuoteApprovalService.calloutMock = new PreviewMock(NO_STEPS);
        Id other = [SELECT Id FROM QuoteLineItem WHERE Quote.Name = 'Clean Explain Quote' LIMIT 1].Id;
        Test.startTest();
        ExplainQuoteApprovalsAction.Result r = run(quoteId('Discounted Explain Quote'), '{"' + other + '": 5}', null, null);
        Test.stopTest();
        System.assertEquals(true, r.success, 'err: ' + r.errorMessage);
        System.assert(r.whatIfJson.contains('not on this quote'), r.whatIfJson);
        System.assert(r.summary.contains('could not be evaluated'), r.summary);
    }

    @IsTest
    static void errors_and_helpers() {
        System.assertEquals(false, run(null, null, null, null).success);
        ExplainQuoteApprovalsAction.Result bad = run(quoteId('Discounted Explain Quote'), 'not json', null, null);
        System.assertEquals(false, bad.success);
        System.assert(bad.errorMessage.contains('Proposed Discounts JSON'), bad.errorMessage);
        Id fakeQuote = Id.valueOf(Quote.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
        System.assertEquals(false, run(fakeQuote, null, null, null).success);

        System.assertEquals(0, ExplainQuoteApprovalsAction.levelFor(14.99));
        System.assertEquals(1, ExplainQuoteApprovalsAction.levelFor(15));
        System.assertEquals(2, ExplainQuoteApprovalsAction.levelFor(25));
        System.assertEquals(3, ExplainQuoteApprovalsAction.levelFor(35));
        System.assertEquals(0, ExplainQuoteApprovalsAction.levelFor(null));
        System.assertEquals('VP', ExplainQuoteApprovalsAction.levelName(3));
        System.assertEquals(true, ExplainQuoteApprovalsAction.termsNeedApproval(null));
        System.assertEquals(false, ExplainQuoteApprovalsAction.termsNeedApproval('Net 30'));
        System.assert(ExplainQuoteApprovalsAction.rolesFor(2, 'Net 60').contains('Payment Terms'));
    }
}