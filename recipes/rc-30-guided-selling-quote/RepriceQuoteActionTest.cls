/**
 * Tests for RepriceQuoteAction (the source demo org variant: in-org Place Sales Transaction via QB_SalesTransactionService).
 * Real repricing can't run in tests, so the service is stubbed.
 */
@isTest
private class RepriceQuoteActionTest {

    private static QB_SalesTransactionService.Result stub(Boolean ok, String err) {
        QB_SalesTransactionService.Result r = new QB_SalesTransactionService.Result();
        r.isSuccess = ok; r.errorText = err; r.mode = 'stub';
        return r;
    }

    /** First active open stage: orgs differ (no 'Prospecting' in some QuantumBit orgs). */
    private static String openStage() {
        return [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName;
    }

    private static Quote makeQuote(String status) {
        Account a = new Account(Name = 'ZZ-TEST Reprice Account');
        insert a;
        Opportunity o = new Opportunity(Name = 'ZZ-TEST Reprice Opp', AccountId = a.Id, StageName = openStage(),
            CloseDate = Date.today().addDays(30), Pricebook2Id = Test.getStandardPricebookId());
        insert o;
        Quote q = new Quote(Name = 'ZZ-TEST Reprice Quote', OpportunityId = o.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        if (status != null) { q.Status = status; update q; }
        return q;
    }

    private static RepriceQuoteAction.Result call(String quoteId) {
        RepriceQuoteAction.Request r = new RepriceQuoteAction.Request();
        r.quoteId = quoteId;
        return RepriceQuoteAction.reprice(new List<RepriceQuoteAction.Request>{ r })[0];
    }

    @isTest static void successForcesPricing() {
        Quote q = makeQuote(null);
        QB_SalesTransactionService.stubResult = stub(true, null);
        Test.startTest();
        RepriceQuoteAction.Result res = call(q.Id);
        Test.stopTest();
        System.assertEquals(true, res.success, 'msg: ' + res.errorMessage);
        System.assert(res.message.contains('repriced'), res.message);
        String body = JSON.serialize(QB_SalesTransactionService.lastBody);
        System.assert(body.contains('"pricingPref":"Force"'), body);
        System.assert(body.contains('"method":"PATCH"'), body);
        System.assert(body.contains(String.valueOf(q.Id)), body);
    }

    @isTest static void serviceErrorIsReported() {
        Quote q = makeQuote(null);
        QB_SalesTransactionService.stubResult = stub(false, 'refQuote: INVALID boom');
        RepriceQuoteAction.Result res = call(q.Id);
        System.assertEquals(false, res.success);
        System.assert(res.errorMessage.contains('boom'), res.errorMessage);
    }

    @isTest static void lockedQuoteIsRefused() {
        Quote q = makeQuote('Approved');
        RepriceQuoteAction.Result res = call(q.Id);
        System.assertEquals(false, res.success);
        System.assert(res.errorMessage.contains('cannot be repriced'), res.errorMessage);
    }

    @isTest static void guards() {
        System.assertEquals(false, call(null).success);
        RepriceQuoteAction.Result nf = call('0Q0000000000001AAA');
        System.assertEquals(false, nf.success);
        System.assert(nf.errorMessage.contains('not found'), nf.errorMessage);
    }
}