@IsTest(SeeAllData=true)
private class RI_RevenueInsightsControllerTest {
    // Uses the org's real lifecycle data: asset state periods can only be produced by order activation.

    @IsTest
    static void filterOptions() {
        RI_RevenueInsightsController.FilterOptions f = RI_RevenueInsightsController.getFilterOptions();
        System.assertNotEquals(null, f);
        System.assertNotEquals(null, f.products);
        System.assertNotEquals(null, f.families);
    }

    @IsTest
    static void revenueAllAndFiltered() {
        RI_RevenueInsightsController.Revenue r = RI_RevenueInsightsController.getRevenue(null, null, 12);
        System.assertEquals(13, r.series.size(), '12 months + starting point');
        System.assert(r.arrNow >= 0);
        System.assertEquals(r.mrrNow * 12, r.arrNow);
        Decimal bridge = r.bridgeNewBusiness + r.bridgeNewProduct + r.bridgeExpansion + r.bridgeContraction + r.bridgeChurn;
        System.assertEquals(r.netNewArr.setScale(2), bridge.setScale(2), 'Bridge reconciles to net new ARR');

        RI_RevenueInsightsController.Revenue small = RI_RevenueInsightsController.getRevenue(null, null, 1);
        System.assertEquals(13, small.series.size(), 'Fewer than 3 months falls back to 12');

        RI_RevenueInsightsController.FilterOptions f = RI_RevenueInsightsController.getFilterOptions();
        if (!f.products.isEmpty()) {
            RI_RevenueInsightsController.Revenue p = RI_RevenueInsightsController.getRevenue(f.products[0].value, null, 24);
            System.assert(p.arrNow <= r.arrNow || r.arrNow == 0);
        }
        if (!f.families.isEmpty()) {
            RI_RevenueInsightsController.getRevenue(null, f.families[0].value, 6);
        }
    }

    @IsTest
    static void pipelineAllAndFiltered() {
        RI_RevenueInsightsController.Pipeline p = RI_RevenueInsightsController.getPipeline(null, null);
        Decimal byProduct = 0;
        for (RI_RevenueInsightsController.Bucket b : p.byProduct) byProduct += b.amount;
        Decimal byStage = 0;
        for (RI_RevenueInsightsController.Bucket b : p.byStage) byStage += b.amount;
        System.assertEquals(p.total.setScale(2), byStage.setScale(2), 'Stages reconcile to total');
        System.assertEquals(p.total.setScale(2), byProduct.setScale(2), 'Products + no products reconcile to total');
        System.assert(p.topOpps.size() <= 6);

        RI_RevenueInsightsController.FilterOptions f = RI_RevenueInsightsController.getFilterOptions();
        if (!f.products.isEmpty()) {
            RI_RevenueInsightsController.Pipeline fp = RI_RevenueInsightsController.getPipeline(f.products[0].value, null);
            System.assert(fp.total <= p.total);
        }
        if (!f.families.isEmpty()) {
            RI_RevenueInsightsController.getPipeline(null, f.families[0].value);
        }
    }
}
