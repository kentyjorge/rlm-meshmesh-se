@IsTest
private class GetQuoteApprovalContextActionTest {

    private class PreviewMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"approvalChainItems":[{"approvalChainName":"Discount","approvalItems":[{"stepApiName":"Manager_Approver",'
                + '"approvalConditionName":"Manager Approver","assigneeType":"User","status":"Not Submitted",'
                + '"stage":{"label":"Quote Approval Level 1"},"assigneeDetails":{"name":"Test Approver","email":"a@example.com"}}]}]}');
            return res;
        }
    }

    private static Id makeQuote() {
        Account a = new Account(Name = 'Approval Context Test');
        insert a;
        Opportunity o = new Opportunity(Name = 'Approval Context Test', AccountId = a.Id, StageName = 'Prospecting', CloseDate = Date.today());
        insert o;
        Quote q = new Quote(Name = 'Approval Context Test', OpportunityId = o.Id);
        insert q;
        return q.Id;
    }

    @IsTest
    static void returnsPreviewFactsAndGuidance() {
        Id quoteId = makeQuote();
        QuoteApprovalService.calloutMock = new PreviewMock();
        GetQuoteApprovalContextAction.Request req = new GetQuoteApprovalContextAction.Request();
        req.quoteId = quoteId;
        req.headerFields = 'Status, Name, Not_A_Real_Field__c';
        req.rulesDigest = 'Lines at 15% or more go to the Manager.';
        Test.startTest();
        GetQuoteApprovalContextAction.Result r = GetQuoteApprovalContextAction.getContext(
            new List<GetQuoteApprovalContextAction.Request>{ req })[0];
        Test.stopTest();
        System.assert(r.success, r.errorMessage);
        System.assertEquals(1, r.approverCount);
        System.assertEquals('preview', r.source);
        System.assert(r.approvalsJson.contains('Manager Approver'));
        System.assert(r.quoteFactsJson.contains('"apiName":"Status"'));
        System.assert(!r.quoteFactsJson.contains('Not_A_Real_Field__c'), 'unknown fields are skipped');
        System.assertEquals('[]', r.linesJson);
        System.assert(r.explainGuidance.contains('Lines at 15% or more'));
    }

    @IsTest
    static void defaultFieldsAndValidation() {
        Id quoteId = makeQuote();
        QuoteApprovalService.calloutMock = new PreviewMock();
        GetQuoteApprovalContextAction.Request req = new GetQuoteApprovalContextAction.Request();
        req.quoteId = quoteId;
        GetQuoteApprovalContextAction.Request blank = new GetQuoteApprovalContextAction.Request();
        Test.startTest();
        List<GetQuoteApprovalContextAction.Result> rs = GetQuoteApprovalContextAction.getContext(
            new List<GetQuoteApprovalContextAction.Request>{ req, blank });
        Test.stopTest();
        System.assert(rs[0].success, rs[0].errorMessage);
        System.assert(rs[0].quoteFactsJson.contains('"apiName":"Name"'));
        System.assertEquals(false, rs[1].success);
        System.assertEquals('Quote Id is required.', rs[1].errorMessage);
    }
}
