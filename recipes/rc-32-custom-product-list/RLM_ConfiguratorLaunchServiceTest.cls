@IsTest
private class RLM_ConfiguratorLaunchServiceTest {
    @IsTest
    static void testBuildLaunchForConfigurableProduct() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        RLM_SalesTransactionHeader h = RLM_PlpTestData.header('Quote', q.Id, Test.getStandardPricebookId());
        h.name = 'PLP Quote';
        Product2 p = RLM_PlpTestData.product('Cl Cfg', true);
        ProductSellingModel m = RLM_PlpTestData.sellingModel('Cl Term', 'TermDefined', 'Annual', 1);
        PricebookEntry e = RLM_PlpTestData.pbe(p, m, 50);

        RLM_ConfiguratorLaunchService.Launch l = RLM_ConfiguratorLaunchService.buildLaunch(h, e.Id, p.Id, m.Id);
        System.assert(String.isNotBlank(l.flowApiName));
        Map<String, Object> ctx = l.configuratorContext;
        System.assertEquals(String.valueOf(q.Id), ctx.get('transactionId'));
        System.assertEquals('Quote', ctx.get('origin'));
        List<Object> nodes = (List<Object>) ctx.get('addedNodes');
        Map<String, Object> node = (Map<String, Object>) nodes[0];
        System.assertEquals(p.Id, node.get('product'));
        System.assertEquals('TermDefined', node.get('sellingModelType'));
        System.assertEquals('Annual', node.get('pricingTermUnit'));
        System.assert(String.valueOf(node.get('id')).startsWith('ref_'));
        System.assertEquals(ctx.get('transactionLineId'), node.get('id'));
    }

    @IsTest
    static void testRejectsNonConfigurableAndTamperedClaims() {
        Quote q = RLM_PlpTestData.quote(RLM_PlpTestData.account());
        RLM_SalesTransactionHeader h = RLM_PlpTestData.header('Quote', q.Id, Test.getStandardPricebookId());
        Product2 plain = RLM_PlpTestData.product('Cl Plain', false);
        PricebookEntry pe = RLM_PlpTestData.pbe(plain, null, 5);
        try {
            RLM_ConfiguratorLaunchService.buildLaunch(h, pe.Id, plain.Id, null);
            System.assert(false, 'not configurable');
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            System.assert(ex.getMessage().contains('not configurable'));
        }
        Product2 cfg = RLM_PlpTestData.product('Cl Cfg2', true);
        PricebookEntry ce = RLM_PlpTestData.pbe(cfg, null, 5);
        try {
            RLM_ConfiguratorLaunchService.buildLaunch(h, ce.Id, plain.Id, null);
            System.assert(false, 'product tamper');
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            System.assert(ex.getMessage().contains('does not match'));
        }
        try {
            RLM_ConfiguratorLaunchService.buildLaunch(h, null, null, null);
            System.assert(false, 'no pbe');
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            System.assert(ex.getMessage().contains('required'));
        }
        try {
            RLM_ConfiguratorLaunchService.buildLaunch(h, q.Id, null, null);
            System.assert(false, 'unknown pbe');
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            System.assert(ex.getMessage().contains('not valid'));
        }
    }

    @IsTest
    static void testFlowResolutionFallsBackToShippedDefault() {
        Product2 p = RLM_PlpTestData.product('Cl Flow', true);
        String flow = RLM_ConfiguratorLaunchService.resolveConfiguratorFlowApiName(p.Id, null);
        System.assert(String.isNotBlank(flow));
    }

    @IsTest
    static void testBuildContextOrderOrigin() {
        Order o = RLM_PlpTestData.order(RLM_PlpTestData.account());
        RLM_SalesTransactionHeader h = RLM_PlpTestData.header('Order', o.Id, Test.getStandardPricebookId());
        Product2 p = RLM_PlpTestData.product('Cl OrderCfg', true);
        PricebookEntry e = RLM_PlpTestData.pbe(p, null, 7);
        PricebookEntry loaded = [
            SELECT Id, Product2Id, ProductSellingModelId, UnitPrice, Product2.Name, Product2.ProductCode, Product2.BasedOnId,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTerm, ProductSellingModel.PricingTermUnit
            FROM PricebookEntry WHERE Id = :e.Id
        ];
        Map<String, Object> ctx = RLM_ConfiguratorLaunchService.buildContext(h, loaded, 'ref_x');
        System.assertEquals(h.schema.originType, ctx.get('origin'));
        System.assertEquals('ref_x', ctx.get('transactionLineId'));
        System.assert(RLM_ConfiguratorLaunchService.generateSyntheticLineId().startsWith('ref_'));
    }
}