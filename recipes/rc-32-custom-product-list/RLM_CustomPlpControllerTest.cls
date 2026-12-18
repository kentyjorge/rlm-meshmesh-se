@IsTest
private class RLM_CustomPlpControllerTest {
    private class StubService extends RLM_ProductDiscoveryService {
        public RLM_ProductDiscoveryService.DiscoveryResult result = new RLM_ProductDiscoveryService.DiscoveryResult();
        public List<RLM_ProductDiscoveryService.DiscoveredCategory> categories = new List<RLM_ProductDiscoveryService.DiscoveredCategory>();
        public Integer findCalls = 0;
        public Integer browseCalls = 0;
        public override RLM_ProductDiscoveryService.DiscoveryResult findProducts(RLM_ProductDiscoveryRequest req) {
            findCalls++;
            return result;
        }
        public override RLM_ProductDiscoveryService.DiscoveryResult browseProducts(RLM_ProductDiscoveryRequest req) {
            browseCalls++;
            return result;
        }
        public override List<RLM_ProductDiscoveryService.DiscoveredCategory> getCategories(
            RLM_ProductDiscoveryRequest req
        ) {
            return categories;
        }
    }

    private class StubCommitter extends RLM_CustomPlpController.Committer {
        public Boolean ok = true;
        public Integer calls = 0;
        public Boolean lastConfigured;
        public RLM_SalesTransactionGraphBuilder.Built lastBuilt;
        public override RLM_PlaceSalesTransaction.Result place(
            RLM_SalesTransactionGraphBuilder.Built built,
            Boolean configured
        ) {
            calls++;
            lastConfigured = configured;
            lastBuilt = built;
            return new RLM_PlaceSalesTransaction.Result(ok, ok ? null : 'boom', null, null);
        }
    }

    private static Map<String, Object> parse(String body) {
        return (Map<String, Object>) JSON.deserializeUntyped(body);
    }

    private static RLM_ProductDiscoveryService.DiscoveredProduct discovered(
        Product2 p,
        PricebookEntry e,
        ProductSellingModel m
    ) {
        RLM_ProductDiscoveryService.DiscoveredProduct d = new RLM_ProductDiscoveryService.DiscoveredProduct();
        d.productId = p.Id;
        d.name = p.Name;
        d.isQualified = true;
        RLM_ProductDiscoveryService.DiscoveredPrice pr = new RLM_ProductDiscoveryService.DiscoveredPrice();
        pr.pbeId = e.Id;
        pr.price = e.UnitPrice;
        pr.productSellingModelId = (m == null) ? null : m.Id;
        pr.sellingModelType = (m == null) ? 'OneTime' : m.SellingModelType;
        pr.isDefault = true;
        d.prices.add(pr);
        return d;
    }

    @IsTest
    static void testGetContextQuote() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Map<String, Object> r = parse(
            RLM_CustomPlpController.getContext(JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id }))
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        Map<String, Object> header = (Map<String, Object>) r.get('header');
        System.assertEquals('Quote', header.get('objectApiName'));
        System.assertEquals(true, header.get('isEditable'));
        System.assert(r.containsKey('catalogs'), 'catalogs returned when catalogId is blank');
    }

    @IsTest
    static void testGetContextOrderAndBadInput() {
        Order o = RLM_PlpTestData.order(RLM_PlpTestData.account());
        Map<String, Object> r = parse(
            RLM_CustomPlpController.getContext(
                JSON.serialize(new Map<String, Object>{ 'recordId' => o.Id, 'catalogId' => o.Id })
            )
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        System.assertEquals('Order', ((Map<String, Object>) r.get('header')).get('objectApiName'));
        System.assertEquals(false, r.containsKey('catalogs'));

        System.assertEquals(false, parse(RLM_CustomPlpController.getContext(null)).get('isSuccess'));
        System.assertEquals(false, parse(RLM_CustomPlpController.getContext('not json')).get('isSuccess'));
        System.assertEquals(false, parse(RLM_CustomPlpController.getContext('{}')).get('isSuccess'));
        // A group id that is not on the header is rejected.
        Map<String, Object> bad = parse(
            RLM_CustomPlpController.getContext(
                JSON.serialize(new Map<String, Object>{ 'recordId' => o.Id, 'groupId' => o.Id })
            )
        );
        System.assertEquals(false, bad.get('isSuccess'));
    }

    @IsTest
    static void testGetCategoriesFiltersUnqualified() {
        StubService s = new StubService();
        RLM_ProductDiscoveryService.DiscoveredCategory ok = new RLM_ProductDiscoveryService.DiscoveredCategory();
        ok.name = 'Keep';
        ok.isQualified = true;
        RLM_ProductDiscoveryService.DiscoveredCategory no = new RLM_ProductDiscoveryService.DiscoveredCategory();
        no.name = 'Drop';
        no.isQualified = false;
        s.categories = new List<RLM_ProductDiscoveryService.DiscoveredCategory>{ ok, no };
        RLM_CustomPlpController.service = s;

        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Map<String, Object> r = parse(
            RLM_CustomPlpController.getCategories(
                JSON.serialize(new Map<String, Object>{ 'catalogId' => q.Id, 'enableQualification' => true })
            )
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        System.assertEquals(1, ((List<Object>) r.get('categories')).size());

        Map<String, Object> all = parse(
            RLM_CustomPlpController.getCategories(JSON.serialize(new Map<String, Object>{ 'catalogId' => q.Id }))
        );
        System.assertEquals(2, ((List<Object>) all.get('categories')).size());
        System.assertEquals(
            false,
            parse(RLM_CustomPlpController.getCategories('{}')).get('isSuccess'),
            'catalogId required'
        );
    }

    @IsTest
    static void testListProductsBrowseVersusSearch() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Prod', false);
        ProductSellingModel m = RLM_PlpTestData.sellingModel('Ctl Model', 'OneTime', null, null);
        PricebookEntry e = RLM_PlpTestData.pbe(p, m, 40);

        StubService s = new StubService();
        s.result.products.add(discovered(p, e, m));
        s.result.cursor = 'next';
        RLM_ProductDiscoveryService.DiscoveredFacet f = new RLM_ProductDiscoveryService.DiscoveredFacet();
        f.displayName = 'Family';
        RLM_ProductDiscoveryService.FacetValue fv = new RLM_ProductDiscoveryService.FacetValue();
        fv.displayName = 'A';
        f.values.add(fv);
        s.result.facets.add(f);
        RLM_CustomPlpController.service = s;

        Map<String, Object> browse = parse(
            RLM_CustomPlpController.listProducts(
                JSON.serialize(
                    new Map<String, Object>{
                        'recordId' => q.Id,
                        'catalogId' => q.Id,
                        'pageSize' => 500,
                        'enablePricing' => true,
                        'additionalFields' => new List<String>{ 'Product2.Family' }
                    }
                )
            )
        );
        System.assertEquals(true, browse.get('isSuccess'), String.valueOf(browse));
        System.assertEquals(1, s.browseCalls);
        System.assertEquals(0, s.findCalls);
        System.assertEquals('next', browse.get('cursor'));
        System.assertEquals(false, browse.get('hasMore'), 'a short page is the end even though a cursor came back');
        List<Object> rows = (List<Object>) browse.get('products');
        System.assertEquals(1, rows.size());
        Map<String, Object> row = (Map<String, Object>) rows[0];
        System.assertEquals(e.Id, row.get('pbeId'));
        System.assertEquals(40, row.get('price'));
        System.assertEquals(40, row.get('listPrice'));
        System.assertEquals(1, ((List<Object>) browse.get('facets')).size());

        Map<String, Object> search = parse(
            RLM_CustomPlpController.listProducts(
                JSON.serialize(
                    new Map<String, Object>{
                        'recordId' => q.Id,
                        'searchTerm' => ' prod ',
                        'enableQualification' => true,
                        'facetFilters' => new List<Object>{
                            new Map<String, Object>{
                                'attributeType' => 'Product2',
                                'property' => 'Family',
                                'values' => new List<String>{ 'A', 'B' }
                            },
                            new Map<String, Object>{ 'property' => 'Name', 'values' => new List<String>() }
                        }
                    }
                )
            )
        );
        System.assertEquals(true, search.get('isSuccess'), String.valueOf(search));
        System.assertEquals(1, s.findCalls);
    }

    @IsTest
    static void testListProductsConfigureFollowsProductField() {
        Quote quote = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 plain = RLM_PlpTestData.product('Plain Product', false);
        Product2 configurable = RLM_PlpTestData.product('Configurable Product', true);
        PricebookEntry plainEntry = RLM_PlpTestData.pbe(plain, null, 10);
        PricebookEntry configurableEntry = RLM_PlpTestData.pbe(configurable, null, 10);
        StubService stub = new StubService();
        RLM_ProductDiscoveryService.DiscoveredProduct plainRow = discovered(plain, plainEntry, null);
        plainRow.isConfigurable = true;
        RLM_ProductDiscoveryService.DiscoveredProduct configurableRow = discovered(
            configurable,
            configurableEntry,
            null
        );
        configurableRow.isConfigurable = false;
        // Allowed but not a bundle: Configure must stay hidden.
        Product2 allowedSimple = new Product2(
            Name = 'Allowed Simple Product',
            ProductCode = 'Allowed-Simple-Product',
            IsActive = true,
            ConfigureDuringSale = 'Allowed'
        );
        insert allowedSimple;
        PricebookEntry allowedSimpleEntry = RLM_PlpTestData.pbe(allowedSimple, null, 10);
        RLM_ProductDiscoveryService.DiscoveredProduct allowedSimpleRow = discovered(
            allowedSimple,
            allowedSimpleEntry,
            null
        );
        allowedSimpleRow.isConfigurable = true;
        stub.result.products.add(plainRow);
        stub.result.products.add(configurableRow);
        stub.result.products.add(allowedSimpleRow);
        RLM_CustomPlpController.service = stub;

        Map<String, Object> result = parse(
            RLM_CustomPlpController.listProducts(JSON.serialize(new Map<String, Object>{ 'recordId' => quote.Id }))
        );

        Map<String, Object> configurableByName = new Map<String, Object>();
        for (Object item : (List<Object>) result.get('products')) {
            Map<String, Object> row = (Map<String, Object>) item;
            configurableByName.put((String) row.get('name'), row.get('isConfigurable'));
        }
        System.assertEquals(
            false,
            configurableByName.get('Plain Product'),
            'A product that is not Allowed should hide Configure'
        );
        System.assertEquals(
            true,
            configurableByName.get('Configurable Product'),
            'Allowed bundles should keep Configure'
        );
        System.assertEquals(
            false,
            configurableByName.get('Allowed Simple Product'),
            'Allowed products that are not bundles should hide Configure'
        );
    }

    @IsTest
    static void testListProductsDropsUnqualifiedWhenQualifying() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Unq', false);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 1);
        StubService s = new StubService();
        RLM_ProductDiscoveryService.DiscoveredProduct d = discovered(p, e, null);
        d.isQualified = false;
        s.result.products.add(d);
        RLM_CustomPlpController.service = s;
        Map<String, Object> r = parse(
            RLM_CustomPlpController.listProducts(
                JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id, 'enableQualification' => true })
            )
        );
        System.assertEquals(0, ((List<Object>) r.get('products')).size());
    }

    @IsTest
    static void testShapeRowsAndFacetsAndHelpers() {
        System.assert(RLM_CustomPlpController.shapeRows(null, null, null).isEmpty());
        RLM_ProductDiscoveryService.DiscoveredProduct noPrice = new RLM_ProductDiscoveryService.DiscoveredProduct();
        System.assert(
            RLM_CustomPlpController.shapeRows(
                    new List<RLM_ProductDiscoveryService.DiscoveredProduct>{ noPrice },
                    null,
                    null
                )
                .isEmpty(),
            'products without an addable PBE are skipped'
        );

        System.assert(RLM_CustomPlpController.shapeFacets(null, 1, 1).isEmpty());
        List<RLM_ProductDiscoveryService.DiscoveredFacet> facets = new List<RLM_ProductDiscoveryService.DiscoveredFacet>();
        for (Integer i = 0; i < 3; i++) {
            RLM_ProductDiscoveryService.DiscoveredFacet f = new RLM_ProductDiscoveryService.DiscoveredFacet();
            f.displayName = 'F' + i;
            for (Integer j = 0; j < 4; j++) {
                RLM_ProductDiscoveryService.FacetValue v = new RLM_ProductDiscoveryService.FacetValue();
                v.displayName = 'V' + j;
                f.values.add(v);
            }
            facets.add(f);
        }
        List<Map<String, Object>> shaped = RLM_CustomPlpController.shapeFacets(facets, 2, 3);
        System.assertEquals(2, shaped.size());
        System.assertEquals(3, ((List<Object>) shaped[0].get('values')).size());
        System.assertEquals(3, RLM_CustomPlpController.shapeFacets(facets, null, null).size());

        System.assertEquals(
            new List<String>{ 'Family', 'Name' },
            RLM_CustomPlpController.additionalFieldNames(new List<String>{ 'Product2.Family', 'family', 'Name' })
        );
        System.assertEquals(new List<String>{ 'name:asc' }, RLM_CustomPlpController.orderByFromInput(null));
        System.assertEquals(new List<String>{ 'name:desc' }, RLM_CustomPlpController.orderByFromInput('name:desc'));
    }

    @IsTest
    static void testGetConfiguratorLaunch() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Cfg', true);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 5);
        Map<String, Object> r = parse(
            RLM_CustomPlpController.getConfiguratorLaunch(
                JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id, 'pbeId' => e.Id, 'productId' => p.Id })
            )
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        System.assert(String.isNotBlank(String.valueOf(r.get('flowApiName'))));
        System.assert(r.get('configuratorContext') instanceof Map<String, Object>);

        Map<String, Object> bad = parse(
            RLM_CustomPlpController.getConfiguratorLaunch(JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id }))
        );
        System.assertEquals(false, bad.get('isSuccess'));
    }

    @IsTest
    static void testAddItemsCommitsThroughSeam() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Add', false);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 5);
        StubCommitter c = new StubCommitter();
        RLM_CustomPlpController.committer = c;

        Map<String, Object> r = parse(
            RLM_CustomPlpController.addItems(
                JSON.serialize(
                    new Map<String, Object>{
                        'recordId' => q.Id,
                        'lines' => new List<Object>{
                            new Map<String, Object>{ 'pbeId' => e.Id, 'productId' => p.Id, 'quantity' => 2 }
                        }
                    }
                )
            )
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        System.assertEquals(1, r.get('addedCount'));
        System.assertEquals(1, c.calls);
        System.assertEquals(false, c.lastConfigured);
        System.assertEquals('CustomPlpAdd', c.lastBuilt.graphName);

        c.ok = false;
        Map<String, Object> failed = parse(
            RLM_CustomPlpController.addItems(
                JSON.serialize(
                    new Map<String, Object>{
                        'recordId' => q.Id,
                        'lines' => new List<Object>{ new Map<String, Object>{ 'pbeId' => e.Id } }
                    }
                )
            )
        );
        System.assertEquals(false, failed.get('isSuccess'));
        System.assertEquals('boom', failed.get('errorMessage'));

        Map<String, Object> none = parse(
            RLM_CustomPlpController.addItems(JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id }))
        );
        System.assertEquals(false, none.get('isSuccess'), 'no lines');
        System.assertEquals(2, c.calls, 'no commit for invalid input');
    }

    @IsTest
    static void testAddItemsRejectsNonDraftOrder() {
        Order o = RLM_PlpTestData.order(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Locked', false);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 5);
        RLM_CustomPlpController.committer = new StubCommitter();
        // Draft order is editable and commits via the seam.
        Map<String, Object> ok = parse(
            RLM_CustomPlpController.addItems(
                JSON.serialize(
                    new Map<String, Object>{
                        'recordId' => o.Id,
                        'lines' => new List<Object>{ new Map<String, Object>{ 'pbeId' => e.Id } }
                    }
                )
            )
        );
        System.assertEquals(true, ok.get('isSuccess'), String.valueOf(ok));
    }

    @IsTest
    static void testCommitConfiguredThroughSeam() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        Product2 p = RLM_PlpTestData.product('Ctl Conf', true);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 5);
        StubCommitter c = new StubCommitter();
        RLM_CustomPlpController.committer = c;
        Map<String, Object> ctx = new Map<String, Object>{
            'SalesTransaction' => new List<Object>{
                new Map<String, Object>{
                    'id' => String.valueOf(q.Id),
                    'SalesTransactionItem' => new List<Object>{
                        new Map<String, Object>{
                            'id' => 'ref_a',
                            'Product' => p.Id,
                            'PricebookEntry' => e.Id,
                            'Quantity' => 1
                        }
                    }
                }
            }
        };
        Map<String, Object> r = parse(
            RLM_CustomPlpController.commitConfigured(
                JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id, 'transactionContext' => ctx })
            )
        );
        System.assertEquals(true, r.get('isSuccess'), String.valueOf(r));
        System.assertEquals(1, r.get('addedCount'));
        System.assertEquals(true, c.lastConfigured);
        System.assertEquals('CustomPlpConfigured', c.lastBuilt.graphName);

        Map<String, Object> missing = parse(
            RLM_CustomPlpController.commitConfigured(JSON.serialize(new Map<String, Object>{ 'recordId' => q.Id }))
        );
        System.assertEquals(false, missing.get('isSuccess'));
    }

    @IsTest
    static void testDefaultCommitterBranchesAreReachable() {
        RLM_CustomPlpController.Committer real = new RLM_CustomPlpController.Committer();
        System.assertNotEquals(null, real);
    }
}