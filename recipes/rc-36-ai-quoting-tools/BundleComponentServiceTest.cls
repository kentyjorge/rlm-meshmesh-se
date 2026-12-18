@IsTest
private class BundleComponentServiceTest {

    private class PlaceMock implements HttpCalloutMock {
        Integer status;
        String body;
        public String lastBody;
        PlaceMock(Integer status, String body) { this.status = status; this.body = body; }
        public HttpResponse respond(HttpRequest req) {
            lastBody = req.getBody();
            HttpResponse res = new HttpResponse();
            res.setStatusCode(status);
            res.setBody(body);
            return res;
        }
    }

    @TestSetup
    static void setup() {
        ProductRelationshipType prt = new ProductRelationshipType(
            Name = 'Test Bundle Rel', MainProductRoleCat = 'Bundle', AssociatedProductRoleCat = 'BundleComponent');
        insert prt;

        Product2 bundle = new Product2(Name = 'ZZ Test Bundle', ProductCode = 'ZZ-BNDL', IsActive = true, Type = 'Bundle', ConfigureDuringSale = 'Allowed');
        Product2 comp = new Product2(Name = 'ZZ Test Component', ProductCode = 'ZZ-COMP', IsActive = true);
        Product2 solo = new Product2(Name = 'ZZ Test Standalone', ProductCode = 'ZZ-SOLO', IsActive = true);
        insert new List<Product2>{ bundle, comp, solo };

        ProductComponentGroup grp = new ProductComponentGroup(Name = 'ZZ Add-ons', ParentProductId = bundle.Id, Code = 'ZZ-GRP');
        insert grp;
        insert new ProductRelatedComponent(
            ParentProductId = bundle.Id, ChildProductId = comp.Id, ProductRelationshipTypeId = prt.Id, Quantity = 5,
            ProductComponentGroupId = grp.Id);

        Id pb = Test.getStandardPricebookId();
        PricebookEntry eB = new PricebookEntry(Pricebook2Id = pb, Product2Id = bundle.Id, UnitPrice = 0, IsActive = true);
        PricebookEntry eC = new PricebookEntry(Pricebook2Id = pb, Product2Id = comp.Id, UnitPrice = 100, IsActive = true);
        PricebookEntry eS = new PricebookEntry(Pricebook2Id = pb, Product2Id = solo.Id, UnitPrice = 50, IsActive = true);
        insert new List<PricebookEntry>{ eB, eC, eS };

        Account a = new Account(Name = 'ZZ Bundle Test Account');
        insert a;
        Opportunity o = new Opportunity(Name = 'ZZ Bundle Test Opp', AccountId = a.Id, StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30), Pricebook2Id = pb);
        insert o;
        Quote q = new Quote(Name = 'ZZ Bundle Test Quote', OpportunityId = o.Id, Pricebook2Id = pb);
        insert q;
        insert new QuoteLineItem(QuoteId = q.Id, PricebookEntryId = eB.Id, Product2Id = bundle.Id, Quantity = 1, UnitPrice = 0,
            StartDate = Date.today(), EndDate = Date.today().addYears(1).addDays(-1));
    }

    static Quote quote() { return [SELECT Id FROM Quote WHERE Name = 'ZZ Bundle Test Quote' LIMIT 1]; }
    static Product2 prod(String code) { return [SELECT Id FROM Product2 WHERE ProductCode = :code LIMIT 1]; }


    @IsTest
    static void finds_bundle_line_for_component_only() {
        Id qid = quote().Id;
        List<BundleComponentService.BundleMatch> m = BundleComponentService.findBundleLines(qid, prod('ZZ-COMP').Id, null);
        System.assertEquals(1, m.size());
        System.assertEquals(false, m[0].alreadyHasComponent);
        System.assertEquals(5, m[0].component.Quantity);
        System.assert(BundleComponentService.describe(m).contains('ZZ Test Bundle'));
        System.assertEquals(0, BundleComponentService.findBundleLines(qid, prod('ZZ-SOLO').Id, null).size());
        System.assertEquals(1, BundleComponentService.firstMatchByGroup(m).size());
    }





    @IsTest
    static void validates_inputs_and_product_lookup() {
        PricebookEntry e = [SELECT Id, Product2Id FROM PricebookEntry WHERE Product2.ProductCode = 'ZZ-COMP' LIMIT 1];
        System.assertEquals(e.Product2Id, BundleComponentService.resolveProduct(e.Id).Id);
        System.assertEquals(e.Product2Id, BundleComponentService.resolveProduct(e.Product2Id).Id);
        System.assertEquals(e.Id, BundleComponentService.resolvePbe(e.Product2Id, Test.getStandardPricebookId()).Id);
    }

    @IsTest
    static void ramp_payload_links_each_segment_to_its_bundle() {
        Quote q = quote();
        QuoteLineItem bundleLine = [SELECT Id, Product2Id, Product2.Name, QuoteLineGroupId, QuoteLineGroup.Name, StartDate, EndDate,
            PeriodBoundary, BillingFrequency, Quantity FROM QuoteLineItem WHERE Product2.ProductCode = 'ZZ-BNDL' LIMIT 1];
        ProductRelatedComponent prc = [SELECT Id, ParentProductId, ChildProductId, ProductRelationshipTypeId, Quantity, QuantityScaleMethod, DoesBundlePriceIncludeChild FROM ProductRelatedComponent LIMIT 1];
        PricebookEntry e = BundleComponentService.resolvePbe(prod('ZZ-COMP').Id, Test.getStandardPricebookId());

        QuoteLineGroup g1 = new QuoteLineGroup(Id = fakeId(QuoteLineGroup.SObjectType, 1), Name = 'Year 1',
            StartDate = Date.newInstance(2026, 1, 1), EndDate = Date.newInstance(2026, 12, 31));
        QuoteLineGroup g2 = new QuoteLineGroup(Id = fakeId(QuoteLineGroup.SObjectType, 2), Name = 'Year 2');
        BundleComponentService.BundleMatch bm = new BundleComponentService.BundleMatch();
        bm.bundleLine = bundleLine;
        bm.component = prc;

        String payload = BundleComponentService.buildRampPayload(q.Id, e, 2, new List<QuoteLineGroup>{ g1, g2 },
            new Map<Id, BundleComponentService.BundleMatch>{ g1.Id => bm });
        System.assert(payload.contains('"groupRampAction":"AddProducts"'));
        System.assertEquals(1, payload.countMatches('"QuoteLineRelationship"'), 'only Year 1 has a bundle');
        System.assertEquals(2, payload.countMatches('"type":"QuoteLineItem"'));
        System.assert(payload.contains('@{addLine_0.id}'));

        List<QuoteLineGroup> ordered = new List<QuoteLineGroup>{ g1, g2 };
        System.assertEquals(2, BundleComponentService.selectSegments(ordered, null).size());
        System.assertEquals(g2.Id, BundleComponentService.selectSegments(ordered, '[2, 2, 9]')[0].Id);
        try {
            BundleComponentService.selectSegments(ordered, 'not json');
            System.assert(false, 'expected exception');
        } catch (BundleComponentService.BundleException ex) {
            System.assert(ex.getMessage().contains('JSON array'));
        }
    }

    @IsTest
    static void ramp_service_not_handled_without_ramp_and_assertOk() {
        BundleComponentService.RampAddResult r = BundleComponentService.addToRampSegments(quote().Id, 'ZZ-COMP', null, null);
        System.assertEquals(false, r.handled);

        HttpResponse ok = new HttpResponse();
        ok.setStatusCode(200);
        ok.setBody('not json');
        BundleComponentService.assertOk(ok);
        HttpResponse bad = new HttpResponse();
        bad.setStatusCode(400);
        bad.setBody('boom');
        try {
            BundleComponentService.assertOk(bad);
            System.assert(false, 'expected exception');
        } catch (BundleComponentService.BundleException ex) {
            System.assert(ex.getMessage().contains('boom'));
        }
    }

    @IsTest
    static void ramp_action_falls_back_and_validates() {
        AddProductToRampSegmentsAction.Request r = new AddProductToRampSegmentsAction.Request();
        r.quoteId = quote().Id;
        r.product = 'ZZ-COMP';
        r.quantity = 'abc';
        AddProductToRampSegmentsAction.Result res = AddProductToRampSegmentsAction.addProduct(new List<AddProductToRampSegmentsAction.Request>{ r })[0];
        System.assertEquals(false, res.success, 'quote is not ramped');
        System.assert(res.errorMessage.contains('ramp'), res.errorMessage);

        AddProductToRampSegmentsAction.Request blank = new AddProductToRampSegmentsAction.Request();
        System.assertEquals(false, AddProductToRampSegmentsAction.addProduct(new List<AddProductToRampSegmentsAction.Request>{ blank })[0].success);
        AddProductToRampSegmentsAction.Request noProd = new AddProductToRampSegmentsAction.Request();
        noProd.quoteId = quote().Id;
        noProd.addAsBundleComponent = false;
        noProd.quantity = '2';
        System.assertEquals(false, AddProductToRampSegmentsAction.addProduct(new List<AddProductToRampSegmentsAction.Request>{ noProd })[0].success);
    }

    @IsTest
    static void relationship_copies_catalog_scaling_and_bundle_price() {
        ProductRelatedComponent prc = (ProductRelatedComponent) JSON.deserialize(
            '{"attributes":{"type":"ProductRelatedComponent"},"QuantityScaleMethod":"Proportional","DoesBundlePriceIncludeChild":true}',
            ProductRelatedComponent.class);
        Id bundleLine = fakeId(QuoteLineItem.SObjectType, 7);
        Map<String, Object> rec = (Map<String, Object>) ((Map<String, Object>) JSON.deserializeUntyped(
            BundleComponentService.relationshipRecordJson('r1', bundleLine, 'line1', prc))).get('record');
        System.assertEquals('Proportional', rec.get('AssociatedQuantScaleMethod'));
        System.assertEquals('IncludedInBundlePrice', rec.get('AssociatedQuoteLinePricing'));
    }

    @IsTest
    static void oneTime_children_skip_proportional_scaling_on_ramped_adds() {
        ProductRelatedComponent prc = (ProductRelatedComponent) JSON.deserialize(
            '{"attributes":{"type":"ProductRelatedComponent"},"QuantityScaleMethod":"Proportional"}', ProductRelatedComponent.class);
        Id bundleLine = fakeId(QuoteLineItem.SObjectType, 8);
        Map<String, Object> rec = (Map<String, Object>) ((Map<String, Object>) JSON.deserializeUntyped(
            BundleComponentService.relationshipRecordJson('r1', bundleLine, 'line1', prc, true))).get('record');
        System.assert(!rec.containsKey('AssociatedQuantScaleMethod'));
        PricebookEntry oneTime = (PricebookEntry) JSON.deserialize(
            '{"attributes":{"type":"PricebookEntry"},"ProductSellingModel":{"attributes":{"type":"ProductSellingModel"},"SellingModelType":"OneTime"}}', PricebookEntry.class);
        System.assertEquals(true, BundleComponentService.isOneTimeOrEvergreen(oneTime));
        System.assertEquals(false, BundleComponentService.isOneTimeOrEvergreen(null));
    }

    static Id fakeId(Schema.SObjectType t, Integer n) {
        String prefix = t.getDescribe().getKeyPrefix();
        return Id.valueOf(prefix + '0'.repeat(12 - String.valueOf(n).length()) + String.valueOf(n));
    }
}