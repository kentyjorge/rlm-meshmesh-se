@isTest(SeeAllData=true)
private class QB_GuidedQuoteBuilderTest {
    private static void ok() {
        QB_SalesTransactionService.Result r = new QB_SalesTransactionService.Result();
        r.isSuccess = true; r.salesTransactionId = '0Q0000000000001AAA'; r.mode = 'stub';
        QB_SalesTransactionService.stubResult = r;
    }
    private static void fail() {
        QB_SalesTransactionService.Result r = new QB_SalesTransactionService.Result();
        r.isSuccess = false; r.errorText = 'boom'; r.mode = 'stub';
        QB_SalesTransactionService.stubResult = r;
    }
    private static String lastBody() { return JSON.serialize(QB_SalesTransactionService.lastBody); }

    private static QB_GuidedQuoteBuilder.Request req() {
        String corp = UserInfo.isMultiCurrencyOrganization() ? UserInfo.getDefaultCurrency() : null;
        Opportunity o = (Opportunity) Database.query('SELECT Id FROM Opportunity WHERE IsClosed = false'
            + (corp != null ? ' AND CurrencyIsoCode = :corp' : '') + ' LIMIT 1');
        QB_GuidedQuoteBuilder.Request r = new QB_GuidedQuoteBuilder.Request();
        r.opportunityId = o.Id;
        r.startDate = Date.newInstance(2027, 1, 1);
        r.termMonths = 12;
        return r;
    }

    private static List<Map<String, Object>> records(String body) {
        Map<String, Object> b = (Map<String, Object>) JSON.deserializeUntyped(body);
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (Object o : (List<Object>) ((Map<String, Object>) b.get('graph')).get('records')) {
            out.add((Map<String, Object>) ((Map<String, Object>) o).get('record'));
        }
        return out;
    }

    @isTest static void apiQuantityDefaults() {
        System.assertEquals(10, QB_GuidedQuoteBuilder.defaultApiQuantity('High'));
        System.assertEquals(5, QB_GuidedQuoteBuilder.defaultApiQuantity('Medium'));
        System.assertEquals(5, QB_GuidedQuoteBuilder.defaultApiQuantity(null));
        System.assertEquals(1, QB_GuidedQuoteBuilder.defaultApiQuantity('Low'));
    }

    @isTest static void holisticAutomationGovernment() {
        ok();
        QB_GuidedQuoteBuilder.Request r = req();
        r.scope = 'Holistic'; r.automation = true; r.government = true; r.apiUsage = 'High';
        Test.startTest();
        List<QB_GuidedQuoteBuilder.Result> res = QB_GuidedQuoteBuilder.build(new List<QB_GuidedQuoteBuilder.Request>{ r });
        Test.stopTest();
        System.assert(res[0].success, res[0].message);
        Id gov = [SELECT Id FROM Product2 WHERE ProductCode = 'QB-API-GOVT' LIMIT 1].Id;
        Id bundle = [SELECT Id FROM Product2 WHERE ProductCode = 'QB-COMPLETE' LIMIT 1].Id;
        Integer lines = 0, rels = 0; Boolean hasGov = false, hasBundle = false; Decimal govQty;
        for (Map<String, Object> rec : records(lastBody())) {
            String type = (String) ((Map<String, Object>) rec.get('attributes')).get('type');
            if (type == 'QuoteLineItem') {
                lines++;
                if ((String) rec.get('Product2Id') == (String) gov) { hasGov = true; govQty = (Decimal) rec.get('Quantity'); }
                if ((String) rec.get('Product2Id') == (String) bundle) hasBundle = true;
            }
            if (type == 'QuoteLineRelationship') rels++;
        }
        System.assert(hasGov, 'government uses Additional API Gov');
        System.assertEquals(10, govQty, 'High usage defaults to 10');
        System.assert(hasBundle, 'holistic adds the Complete Solution');
        System.assertEquals(0, rels, 'the configurator adds bundle components and links');
        System.assertEquals(3, lines, 'bundle + flows + API');
        System.assert(lastBody().contains('"addDefaultConfiguration":true'), 'default configuration runs');
        System.assert(lastBody().contains('Guided Quote'));
        if (QB_GuidedQuoteBuilder.MULTI_CURRENCY) System.assert(lastBody().contains('"CurrencyIsoCode":"' + UserInfo.getDefaultCurrency() + '"'), 'quote carries the opportunity currency');
        else System.assert(!lastBody().contains('CurrencyIsoCode'), 'no currency field in single-currency orgs');
    }

    @isTest static void specificOnlyAddsApi() {
        ok();
        QB_GuidedQuoteBuilder.Request r = req();
        r.apiQuantity = 3; r.discountPercent = 10;
        Test.startTest();
        QB_GuidedQuoteBuilder.Result res = QB_GuidedQuoteBuilder.buildOne(r);
        Test.stopTest();
        System.assert(res.success, res.message);
        Integer lines = 0;
        for (Map<String, Object> rec : records(lastBody())) {
            if ((String) ((Map<String, Object>) rec.get('attributes')).get('type') == 'QuoteLineItem') {
                lines++;
                System.assertEquals(3, (Decimal) rec.get('Quantity'));
            }
        }
        System.assertEquals(1, lines, 'specific scope without automation adds only the API line');
    }

    @isTest static void discountPayload() {
        QuoteLineItem l = new QuoteLineItem(Id = '0QL000000000001AAA');
        Map<String, Object> body = QB_GuidedQuoteBuilder.discountBody('0Q0000000000001AAA', new List<QuoteLineItem>{ l }, 15);
        String s = JSON.serialize(body);
        System.assert(s.contains('"Discount":15'), s);
        System.assert(s.contains('PATCH'));
    }

    @isTest static void guardsAndFailure() {
        fail();
        Test.startTest();
        QB_GuidedQuoteBuilder.Request infra = req(); infra.solutionArea = 'Infrastructure';
        System.assertEquals(false, QB_GuidedQuoteBuilder.buildOne(infra).success, 'infrastructure not covered');
        QB_GuidedQuoteBuilder.Request bad = req(); bad.discountPercent = 120;
        System.assertEquals(false, QB_GuidedQuoteBuilder.buildOne(bad).success, 'discount range');
        System.assertEquals(false, QB_GuidedQuoteBuilder.buildOne(req()).success, 'service failure reported');
        List<Opportunity> closed = [SELECT Id FROM Opportunity WHERE IsClosed = true LIMIT 1];
        if (!closed.isEmpty()) {
            QB_GuidedQuoteBuilder.Request c = req(); c.opportunityId = closed[0].Id;
            System.assertEquals(false, QB_GuidedQuoteBuilder.buildOne(c).success, 'closed opportunity');
        }
        Test.stopTest();
    }
}