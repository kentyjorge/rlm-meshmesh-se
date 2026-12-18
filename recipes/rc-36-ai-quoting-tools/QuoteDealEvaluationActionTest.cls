@IsTest
private class QuoteDealEvaluationActionTest {

    @TestSetup
    static void setup() {
        Account acc = new Account(Name = 'ZZ Deal Eval Acc');
        insert acc;
        Opportunity opp = new Opportunity(Name = 'ZZ Deal Eval Opp', StageName = 'Prospecting',
            CloseDate = Date.today().addMonths(1), AccountId = acc.Id);
        insert opp;
        Id pb = Test.getStandardPricebookId();

        List<Product2> prods = new List<Product2>();
        for (String code : new List<String>{ 'A', 'B', 'C', 'D', 'E', 'U' }) {
            prods.add(new Product2(Name = 'ZZ Eval ' + code, ProductCode = 'ZZE-' + code, IsActive = true));
        }
        insert prods;
        Map<String, PricebookEntry> pbe = new Map<String, PricebookEntry>();
        for (Product2 p : prods) pbe.put(p.ProductCode, new PricebookEntry(Pricebook2Id = pb, Product2Id = p.Id, UnitPrice = 1000, IsActive = true));
        insert pbe.values();

        List<Quote> quotes = new List<Quote>{
            new Quote(Name = 'ZZ Source', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12),
            new Quote(Name = 'ZZ Hist 1', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12),
            new Quote(Name = 'ZZ Hist 2', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12),
            new Quote(Name = 'ZZ Hist 3', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 24),
            new Quote(Name = 'ZZ Hist 4', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12),
            new Quote(Name = 'ZZ Unique', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12),
            new Quote(Name = 'ZZ Empty', OpportunityId = opp.Id, Pricebook2Id = pb, RLM_TermMonths__c = 12)
        };
        insert quotes;

        List<QuoteLineItem> lines = new List<QuoteLineItem>();
        // Source: A, B, C, D with one aggressive discount and an oversized quantity.
        lines.add(line(quotes[0].Id, pbe.get('ZZE-A'), 10, 55));
        lines.add(line(quotes[0].Id, pbe.get('ZZE-B'), 50, 5));
        lines.add(line(quotes[0].Id, pbe.get('ZZE-C'), 10, 5));
        lines.add(line(quotes[0].Id, pbe.get('ZZE-D'), 10, 0));
        // Historical quotes share A, B, C (and usually E, the complementary product).
        for (Integer i = 1; i <= 4; i++) {
            lines.add(line(quotes[i].Id, pbe.get('ZZE-A'), 10, 10));
            lines.add(line(quotes[i].Id, pbe.get('ZZE-B'), 10, 5));
            lines.add(line(quotes[i].Id, pbe.get('ZZE-C'), 10, 5 + i));
            if (i != 4) lines.add(line(quotes[i].Id, pbe.get('ZZE-E'), 5, 0));
        }
        // Unique: a product nobody else sells.
        lines.add(line(quotes[5].Id, pbe.get('ZZE-U'), 1, 0));
        insert lines;
    }

    static QuoteLineItem line(Id quoteId, PricebookEntry e, Decimal qty, Decimal discount) {
        return new QuoteLineItem(QuoteId = quoteId, PricebookEntryId = e.Id, Product2Id = e.Product2Id,
            Quantity = qty, UnitPrice = 1000, Discount = discount);
    }

    static QuoteDealEvaluationAction.EvaluationResponse evaluate(Id quoteId) {
        QuoteDealEvaluationAction.EvaluationRequest req = new QuoteDealEvaluationAction.EvaluationRequest();
        req.quoteId = quoteId;
        return QuoteDealEvaluationAction.evaluateDeal(new List<QuoteDealEvaluationAction.EvaluationRequest>{ req })[0];
    }

    static Id quoteId(String name) { return [SELECT Id FROM Quote WHERE Name = :name LIMIT 1].Id; }

    @IsTest
    static void scores_source_quote_against_history() {
        Test.startTest();
        QuoteDealEvaluationAction.EvaluationResponse r = evaluate(quoteId('ZZ Source'));
        Test.stopTest();
        System.assertEquals(true, r.isSuccess, 'err: ' + r.errorMessage);
        System.assertEquals(4, r.similarQuotesFound, r.summary);
        System.assertEquals(4, r.linesEvaluated);
        System.assertNotEquals(null, r.healthScore);
        System.assert(r.healthScore >= 0 && r.healthScore <= 100, 'score ' + r.healthScore);
        System.assert(r.linesFlagged >= 1, 'the 55% discount line should be flagged: ' + r.flaggedDetails);
        System.assert(r.flaggedDetails.contains('ZZ Eval A'), r.flaggedDetails);
        System.assertNotEquals(null, r.summary);
        System.assert(String.isNotBlank(r.complementaryProducts) && r.complementaryProducts.contains('ZZ Eval E'),
            'complementary: ' + r.complementaryProducts);
    }

    @IsTest
    static void historical_quote_is_mostly_standard() {
        QuoteDealEvaluationAction.EvaluationResponse r = evaluate(quoteId('ZZ Hist 1'));
        System.assertEquals(true, r.isSuccess, 'err: ' + r.errorMessage);
        System.assert(r.similarQuotesFound >= 3, r.summary);
        System.assertNotEquals(null, r.recommendations);
    }

    @IsTest
    static void unique_and_empty_quotes() {
        QuoteDealEvaluationAction.EvaluationResponse unique = evaluate(quoteId('ZZ Unique'));
        System.assertEquals(true, unique.isSuccess);
        System.assertEquals(0, unique.similarQuotesFound);
        System.assert(unique.summary.contains('No similar quotes'), unique.summary);

        QuoteDealEvaluationAction.EvaluationResponse empty = evaluate(quoteId('ZZ Empty'));
        System.assertEquals(true, empty.isSuccess);
        System.assertEquals(0, empty.linesEvaluated);
        System.assertEquals(100, empty.healthScore);
    }

    @IsTest
    static void missing_quote_fails_gracefully() {
        Id fakeQuote = Id.valueOf(Quote.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
        QuoteDealEvaluationAction.EvaluationResponse r = evaluate(fakeQuote);
        System.assertEquals(false, r.isSuccess);
        System.assertNotEquals(null, r.errorMessage);
    }
}