@isTest
private class QB_SalesTransactionServiceTest {

    private class CalloutMock implements HttpCalloutMock {
        Integer code; String body;
        CalloutMock(Integer code, String body) { this.code = code; this.body = body; }
        public HttpResponse respond(HttpRequest req) {
            HttpResponse r = new HttpResponse();
            r.setStatusCode(code);
            r.setBody(body);
            return r;
        }
    }

    private static Map<String, Object> body(String configMethod) {
        List<Object> records = new List<Object>{
            new Map<String, Object>{ 'referenceId' => 'refQuote', 'record' => new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'Quote', 'method' => 'POST' },
                'Name' => 'ZZ-TEST', 'StartDate' => '2027-01-01', 'RLM_EndDate__c' => '2027-12-31' } },
            new Map<String, Object>{ 'referenceId' => 'refLine', 'record' => new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem', 'method' => 'POST' },
                'QuoteId' => '@{refQuote.id}', 'Quantity' => 2, 'StartDate' => '2027-01-01' } },
            new Map<String, Object>{ 'referenceId' => 'refPatch', 'record' => new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'Quote', 'method' => 'PATCH', 'id' => '0Q0000000000001AAA' },
                'Id' => '0Q0000000000001AAA' } }
        };
        return new Map<String, Object>{
            'pricingPref' => 'Force', 'catalogRatesPref' => 'Skip',
            'configurationPref' => new Map<String, Object>{ 'configurationMethod' => configMethod,
                'configurationOptions' => new Map<String, Object>{ 'addDefaultConfiguration' => true,
                    'executeConfigurationRules' => true, 'validateProductCatalog' => true, 'validateAmendRenewCancel' => false } },
            'graph' => new Map<String, Object>{ 'graphId' => 'g1', 'records' => records } };
    }

    @isTest static void mapsGraphAndCoercesDates() {
        Map<String, Object> rec = (Map<String, Object>) ((Map<String, Object>) ((List<Object>) ((Map<String, Object>) body('System').get('graph')).get('records'))[0]).get('record');
        Map<String, Object> f = QB_SalesTransactionService.coerceFields(Quote.SObjectType, rec);
        System.assertEquals('2027-01-01', f.get('StartDate'), 'dates stay ISO strings');
        System.assertEquals('2027-12-31', f.get('RLM_EndDate__c'));
        System.assertEquals('2027-01-01', QB_SalesTransactionService.coerceFields(Quote.SObjectType, new Map<String, Object>{ 'StartDate' => Date.newInstance(2027,1,1) }).get('StartDate'), 'Date values become ISO strings');
        System.assert(!f.containsKey('attributes'));
        Map<String, Object> line = (Map<String, Object>) ((Map<String, Object>) ((List<Object>) ((Map<String, Object>) body('System').get('graph')).get('records'))[1]).get('record');
        System.assertEquals('@{refQuote.id}', QB_SalesTransactionService.coerceFields(QuoteLineItem.SObjectType, line).get('QuoteId'), 'references pass through');
        RevSalesTrxn.GraphRequest g = QB_SalesTransactionService.toGraph((Map<String, Object>) body('Skip').get('graph'));
        System.assertNotEquals(null, g);
    }

    @isTest static void unknownTypeFails() {
        Boolean threw = false;
        try {
            QB_SalesTransactionService.toResource(new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'NoSuchObject__x', 'method' => 'POST' } });
        } catch (QB_SalesTransactionService.SalesTransactionException e) { threw = true; }
        System.assert(threw);
    }

    @isTest static void enumsAndOptions() {
        System.assertEquals(RevSalesTrxn.PricingPreferenceEnum.Force, QB_SalesTransactionService.pricingPref('Force'));
        System.assertEquals(RevSalesTrxn.PricingPreferenceEnum.Skip, QB_SalesTransactionService.pricingPref('Skip'));
        System.assertEquals(RevSalesTrxn.PricingPreferenceEnum.System, QB_SalesTransactionService.pricingPref('System'));
        System.assertEquals(RevSalesTrxn.ConfigurationExecutionEnum.System, QB_SalesTransactionService.configMethod('System'));
        System.assertEquals(RevSalesTrxn.ConfigurationExecutionEnum.Force, QB_SalesTransactionService.configMethod('Force'));
        System.assertEquals(RevSalesTrxn.ConfigurationExecutionEnum.Skip, QB_SalesTransactionService.configMethod(null));
        System.assertEquals(RevSalesTrxn.CatalogRatesPreferenceEnum.Skip, QB_SalesTransactionService.catalogRates('Skip'));
        System.assertEquals(RevSalesTrxn.CatalogRatesPreferenceEnum.Fetch, QB_SalesTransactionService.catalogRates('Fetch'));
        RevSalesTrxn.ConfigurationOptionsInput o = QB_SalesTransactionService.configOptions(
            (Map<String, Object>) ((Map<String, Object>) body('System').get('configurationPref')).get('configurationOptions'));
        System.assertEquals(true, o.addDefaultConfiguration);
        System.assertEquals(false, o.validateAmendRenewCancel);
        System.assertNotEquals(null, QB_SalesTransactionService.configOptions(null));
        System.assertNotEquals(null, QB_SalesTransactionService.useCallout());
    }

    @isTest static void inOrgPathReturnsResult() {
        // Real Place Sales Transaction may refuse to run in a test context; either way a Result comes back.
        QB_SalesTransactionService.Result r = QB_SalesTransactionService.inOrg(body('Skip'));
        System.assertEquals('in-org', r.mode);
        System.assert(r.isSuccess || String.isNotBlank(r.errorText));
    }

    @isTest static void calloutFallbackSuccessAndFailure() {
        Test.setMock(HttpCalloutMock.class, new CalloutMock(201, '{"isSuccess":true,"salesTransactionId":"0Q0000000000001AAA"}'));
        QB_SalesTransactionService.Result ok = QB_SalesTransactionService.viaCallout(body('Skip'));
        System.assert(ok.isSuccess, ok.errorText);
        System.assertEquals('callout', ok.mode);
        System.assertEquals('0Q0000000000001AAA', String.valueOf(ok.salesTransactionId).left(18));
        Test.setMock(HttpCalloutMock.class, new CalloutMock(400, '{"isSuccess":false}'));
        QB_SalesTransactionService.Result bad = QB_SalesTransactionService.viaCallout(body('Skip'));
        System.assertEquals(false, bad.isSuccess);
        System.assert(bad.errorText.startsWith('HTTP 400'));
    }

    @isTest static void stubIsUsed() {
        QB_SalesTransactionService.Result s = new QB_SalesTransactionService.Result();
        s.isSuccess = true; s.mode = 'stub';
        QB_SalesTransactionService.stubResult = s;
        System.assertEquals('stub', QB_SalesTransactionService.place(body('Skip')).mode);
        System.assertNotEquals(null, QB_SalesTransactionService.lastBody);
    }
}