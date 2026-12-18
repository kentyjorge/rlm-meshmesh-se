@IsTest
private class AmendAllAssetsControllerTest {
    private static final String ACCOUNT_NAME = 'Amend All Assets Account';

    @TestSetup
    static void setup() {
        Account account = new Account(Name = ACCOUNT_NAME);
        insert account;
        insert new Contract(AccountId = account.Id, StartDate = Date.today(), ContractTerm = 12, Status = 'Draft');
    }

    /** Captures the assets passed to the amend and returns a fake quote id. */
    private class StubAmender extends AmendAllAssetsController.Amender {
        List<String> received;
        Boolean fail = false;
        public override Id amend(Id contractId, List<String> assetIds, Date amendDate) {
            if (fail) {
                throw new AmendAllAssetsController.AmendException('Platform said no.');
            }
            received = assetIds;
            return Id.valueOf(Quote.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
        }
    }

    private class StubAssets extends AmendAllAssetsController.AssetSource {
        List<Asset> rows;
        Datetime lastAction;
        StubAssets(List<Asset> rows, Datetime lastAction) {
            this.rows = rows;
            this.lastAction = lastAction;
        }
        public override List<Asset> eligible(Id contractId) {
            return rows;
        }
        public override Datetime latestActionDate(Set<Id> assetIds) {
            return lastAction;
        }
    }

    private static Contract contract() {
        return [SELECT Id FROM Contract WHERE Account.Name = :ACCOUNT_NAME LIMIT 1];
    }

    private static Asset fakeAsset(Integer n, Date startDate, Date endDate) {
        Map<String, Object> m = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'Asset' },
            'Id' => Asset.SObjectType.getDescribe().getKeyPrefix() + String.valueOf(n).leftPad(12, '0'),
            'Name' => 'Asset ' + n,
            'LifecycleStartDate' => Datetime.newInstanceGmt(startDate, Time.newInstance(0, 0, 0, 0)),
            'LifecycleEndDate' => Datetime.newInstanceGmt(endDate, Time.newInstance(0, 0, 0, 0))
        };
        return (Asset) JSON.deserialize(JSON.serialize(m), Asset.class);
    }

    private static List<Asset> assets(Integer count, Date startDate, Date endDate) {
        List<Asset> out = new List<Asset>();
        for (Integer i = 1; i <= count; i++) {
            out.add(fakeAsset(i, startDate, endDate));
        }
        return out;
    }

    @IsTest
    static void contextCountsAssetsAndDateWindow() {
        Date s = Date.today().addDays(-30);
        Date e = Date.today().addDays(300);
        AmendAllAssetsController.assetSource = new StubAssets(assets(3, s, e),
            Datetime.newInstanceGmt(Date.today().addDays(-5), Time.newInstance(0, 0, 0, 0)));
        Test.startTest();
        AmendAllAssetsController.AmendContext ctx = AmendAllAssetsController.getAmendContext(contract().Id);
        Test.stopTest();
        Assert.areEqual(3, ctx.totalAssets);
        Assert.areEqual(3, ctx.sampleProducts.size());
        Assert.areEqual(Date.today().addDays(-4), ctx.minDate);
        Assert.areEqual(e.addDays(-1), ctx.maxDate);
        Assert.isNull(ctx.reason);
    }

    @IsTest
    static void contextExplainsEmptyContract() {
        AmendAllAssetsController.assetSource = new StubAssets(new List<Asset>(), null);
        AmendAllAssetsController.AmendContext ctx = AmendAllAssetsController.getAmendContext(contract().Id);
        Assert.areEqual(0, ctx.totalAssets);
        Assert.areEqual('This contract has no active assets to amend.', ctx.reason);
    }

    @IsTest
    static void contextExplainsMissingDateWindow() {
        AmendAllAssetsController.assetSource = new StubAssets(
            assets(1, Date.today().addDays(-30), Date.today().addDays(5)),
            Datetime.newInstanceGmt(Date.today().addDays(10), Time.newInstance(0, 0, 0, 0)));
        AmendAllAssetsController.AmendContext ctx = AmendAllAssetsController.getAmendContext(contract().Id);
        Assert.isTrue(ctx.reason.startsWith('There is no valid amendment date left'));
    }

    @IsTest
    static void createAmendsEveryAsset() {
        AmendAllAssetsController.assetSource = new StubAssets(
            assets(4, Date.today().addDays(-30), Date.today().addDays(300)), null);
        StubAmender stub = new StubAmender();
        AmendAllAssetsController.amender = stub;
        Test.startTest();
        AmendAllAssetsController.CreateResult res =
            AmendAllAssetsController.createAmendment(contract().Id, Date.today().addDays(10));
        Test.stopTest();
        Assert.areEqual(4, res.assetCount);
        Assert.areEqual(4, stub.received.size());
        Assert.isNotNull(res.quoteId);
    }

    @IsTest
    static void createRejectsMissingAndOutOfWindowDates() {
        AmendAllAssetsController.assetSource = new StubAssets(
            assets(1, Date.today().addDays(-30), Date.today().addDays(300)), null);
        AmendAllAssetsController.amender = new StubAmender();
        Id cid = contract().Id;
        try {
            AmendAllAssetsController.createAmendment(cid, null);
            Assert.fail('Expected a missing date error');
        } catch (AuraHandledException ex) {
            Assert.areEqual('Choose an amendment start date.', ex.getMessage());
        }
        try {
            AmendAllAssetsController.createAmendment(cid, Date.today().addDays(400));
            Assert.fail('Expected an out-of-window error');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().startsWith('Choose a start date between'));
        }
    }

    @IsTest
    static void createRejectsEmptyContract() {
        AmendAllAssetsController.assetSource = new StubAssets(new List<Asset>(), null);
        try {
            AmendAllAssetsController.createAmendment(contract().Id, Date.today());
            Assert.fail('Expected an error');
        } catch (AuraHandledException ex) {
            Assert.areEqual('This contract has no active assets to amend.', ex.getMessage());
        }
    }

    @IsTest
    static void createRejectsTooManyAssets() {
        AmendAllAssetsController.assetSource = new StubAssets(
            assets(501, Date.today().addDays(-30), Date.today().addDays(300)), null);
        AmendAllAssetsController.amender = new StubAmender();
        try {
            AmendAllAssetsController.createAmendment(contract().Id, Date.today().addDays(10));
            Assert.fail('Expected a limit error');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().startsWith('Too many assets'));
        }
    }

    @IsTest
    static void createSurfacesAmendFailure() {
        AmendAllAssetsController.assetSource = new StubAssets(
            assets(2, Date.today().addDays(-30), Date.today().addDays(300)), null);
        StubAmender stub = new StubAmender();
        stub.fail = true;
        AmendAllAssetsController.amender = stub;
        try {
            AmendAllAssetsController.createAmendment(contract().Id, Date.today().addDays(10));
            Assert.fail('Expected the amend error');
        } catch (AuraHandledException ex) {
            Assert.areEqual('Platform said no.', ex.getMessage());
        }
    }

    @IsTest
    static void finishSetsQuoteStartDate() {
        Account a = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Opportunity o = new Opportunity(Name = 'Amend All', AccountId = a.Id, StageName = 'Qualification', CloseDate = Date.today());
        insert o;
        Quote q = new Quote(Name = 'Amend All', OpportunityId = o.Id);
        insert q;
        Date d = Date.today().addDays(7);
        AmendAllAssetsController.FinishResult res = AmendAllAssetsController.finishAmendment(q.Id, d);
        Assert.areEqual(0, res.lineCount);
        Assert.areEqual(d, [SELECT StartDate FROM Quote WHERE Id = :q.Id].StartDate);
        try {
            AmendAllAssetsController.finishAmendment(null, d);
            Assert.fail('Expected a missing quote error');
        } catch (AuraHandledException ex) {
            Assert.areEqual('The amendment quote is missing.', ex.getMessage());
        }
    }

    @IsTest
    static void realAssetSourceHandlesEmptyContract() {
        Id cid = contract().Id;
        Assert.areEqual(0, new AmendAllAssetsController.AssetSource().eligible(cid).size());
        Assert.isNull(new AmendAllAssetsController.AssetSource().latestActionDate(new Set<Id>()));
    }

    @IsTest
    static void contextRequiresAContract() {
        try {
            AmendAllAssetsController.getAmendContext(null);
            Assert.fail('Expected an error');
        } catch (AuraHandledException ex) {
            Assert.areEqual('A contract is required.', ex.getMessage());
        }
    }

    @IsTest
    static void formatsAmendDate() {
        Assert.areEqual('2027-01-05T00:00:00', AmendAllAssetsController.amendDateText(Date.newInstance(2027, 1, 5)));
    }
}
