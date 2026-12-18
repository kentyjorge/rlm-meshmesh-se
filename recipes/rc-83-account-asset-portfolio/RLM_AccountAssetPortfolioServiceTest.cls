@isTest
private class RLM_AccountAssetPortfolioServiceTest {
    @testSetup
    static void setup() {
        Account acct = new Account(Name = 'Portfolio Test Account');
        insert acct;

        Asset assetA = new Asset(Name = 'Asset A', AccountId = acct.Id);
        Asset assetB = new Asset(Name = 'Asset B', AccountId = acct.Id);
        insert new List<Asset>{ assetA, assetB };

        Datetime t0 = Datetime.newInstance(2026, 1, 1, 0, 0, 0);
        // Asset A gets two state periods (a change over time); Asset B gets one.
        // Asset B's second period is open-ended (null EndDate) to exercise that path.
        // Amount is required on insert in this org.
        insert new List<AssetStatePeriod>{
            new AssetStatePeriod(
                AssetId = assetA.Id, StartDate = t0, EndDate = t0.addMonths(6),
                Mrr = 100, Quantity = 1, Amount = 600),
            new AssetStatePeriod(
                AssetId = assetA.Id, StartDate = t0.addMonths(6), EndDate = t0.addMonths(12),
                Mrr = 150, Quantity = 2, Amount = 900),
            new AssetStatePeriod(
                AssetId = assetB.Id, StartDate = t0.addMonths(3), EndDate = t0.addMonths(9),
                Mrr = 50, Quantity = 1, Amount = 300),
            new AssetStatePeriod(
                AssetId = assetB.Id, StartDate = t0.addMonths(9), EndDate = null,
                Mrr = 75, Quantity = 1, Amount = 450)
        };
    }

    @isTest
    static void testTimelinePopulated() {
        Account acct = [SELECT Id FROM Account WHERE Name = 'Portfolio Test Account' LIMIT 1];

        Test.startTest();
        RLM_AccountAssetPortfolioService.PortfolioResponse resp =
            RLM_AccountAssetPortfolioService.getAccountAssetTimeline(acct.Id);
        Test.stopTest();

        System.assertEquals(2, resp.assets.size(), 'Two assets expected on the account');
        System.assertEquals(4, resp.points.size(), 'Four state-period points expected');

        // Every point maps to a known asset and carries an ISO yyyy-MM-dd start date.
        // EndDate is populated as yyyy-MM-dd for bounded periods and null for open-ended ones.
        Set<Id> assetIds = new Set<Id>();
        for (RLM_AccountAssetPortfolioService.AssetWrapper aw : resp.assets) {
            assetIds.add(aw.id);
        }
        Integer openEndedCount = 0;
        for (RLM_AccountAssetPortfolioService.PointWrapper pt : resp.points) {
            System.assert(assetIds.contains(pt.assetId), 'Point must reference a returned asset');
            System.assertNotEquals(null, pt.startDate, 'Point should carry a start date');
            System.assertEquals(10, pt.startDate.length(), 'Start date should be yyyy-MM-dd');
            if (pt.endDate == null) {
                openEndedCount++;
            } else {
                System.assertEquals(10, pt.endDate.length(), 'End date should be yyyy-MM-dd when present');
            }
        }
        System.assertEquals(1, openEndedCount, 'Exactly one open-ended (null EndDate) period expected');
    }

    @isTest
    static void testEmptyAccount() {
        Account acct = new Account(Name = 'No Assets Account');
        insert acct;

        Test.startTest();
        RLM_AccountAssetPortfolioService.PortfolioResponse resp =
            RLM_AccountAssetPortfolioService.getAccountAssetTimeline(acct.Id);
        Test.stopTest();

        System.assert(resp.assets.isEmpty(), 'No assets expected');
        System.assert(resp.points.isEmpty(), 'No points expected');
    }

    @isTest
    static void testNullAccountReturnsEmpty() {
        Test.startTest();
        RLM_AccountAssetPortfolioService.PortfolioResponse resp =
            RLM_AccountAssetPortfolioService.getAccountAssetTimeline(null);
        Test.stopTest();

        System.assertNotEquals(null, resp, 'Response should not be null for a null accountId');
        System.assert(resp.assets.isEmpty(), 'No assets for a null accountId');
        System.assert(resp.points.isEmpty(), 'No points for a null accountId');
    }
}