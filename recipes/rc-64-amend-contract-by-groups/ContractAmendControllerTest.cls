@IsTest
private class ContractAmendControllerTest {
    private static final String ACCOUNT_NAME = 'Amend Contract Account';

    @TestSetup
    static void setup() {
        Account account = TestDataFactory.createAccount(ACCOUNT_NAME);
        Contract c = new Contract(AccountId = account.Id, StartDate = Date.today(), ContractTerm = 12, Status = 'Draft');
        Contract other = new Contract(AccountId = account.Id, StartDate = Date.today(), ContractTerm = 12, Status = 'Draft');
        insert new List<Contract>{ c, other };
        insert new List<Asset_Group__c>{
            new Asset_Group__c(Name = 'Group A', Contract__c = c.Id, Account__c = account.Id, Group_Key__c = 'amend-test-a', Status__c = 'Active', Sort_Order__c = 1),
            new Asset_Group__c(Name = 'Group B', Contract__c = c.Id, Account__c = account.Id, Group_Key__c = 'amend-test-b', Status__c = 'Active', Sort_Order__c = 2),
            new Asset_Group__c(Name = 'Other Contract Group', Contract__c = other.Id, Account__c = account.Id, Group_Key__c = 'amend-test-x', Status__c = 'Active', Sort_Order__c = 1)
        };
    }

    /** Captures the assets passed to the amend and returns a fake quote id. */
    private class StubAmender extends ContractAmendController.Amender {
        List<String> received;
        Date receivedDate;
        Boolean fail = false;
        public override Id amend(Id contractId, List<String> assetIds, Date amendDate) {
            if (fail) {
                throw new ContractAmendController.AmendException('Platform said no.');
            }
            received = assetIds;
            receivedDate = amendDate;
            return '0Q0000000000001AAA';
        }
    }

    /** In-memory eligible assets: 2 in Group A, 1 in Group B, 1 ungrouped, 1 stamped with another contract's group. */
    private class StubAssets extends ContractAmendController.AssetSource {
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
        return [SELECT Id FROM Contract WHERE Account.Name = :ACCOUNT_NAME ORDER BY CreatedDate, Id LIMIT 1];
    }

    private static Map<String, Asset_Group__c> groups() {
        Map<String, Asset_Group__c> out = new Map<String, Asset_Group__c>();
        for (Asset_Group__c g : [SELECT Id, Name, Contract__c FROM Asset_Group__c]) {
            out.put(g.Name, g);
        }
        return out;
    }

    private static Asset fakeAsset(Integer n, Asset_Group__c g, Date startDate, Date endDate) {
        Map<String, Object> m = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'Asset' },
            'Id' => '02i00000000000' + String.valueOf(n).leftPad(1, '0') + 'AAA',
            'Name' => 'Asset ' + n,
            'LifecycleStartDate' => Datetime.newInstanceGmt(startDate, Time.newInstance(0, 0, 0, 0)),
            'LifecycleEndDate' => Datetime.newInstanceGmt(endDate, Time.newInstance(0, 0, 0, 0))
        };
        if (g != null) {
            m.put('Asset_Group__c', g.Id);
            m.put('Asset_Group__r', new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'Asset_Group__c' },
                'Id' => g.Id,
                'Contract__c' => g.Contract__c
            });
        }
        return (Asset) JSON.deserialize(JSON.serialize(m), Asset.class);
    }

    private static void useStandardFixture(Datetime lastAction) {
        Map<String, Asset_Group__c> g = groups();
        Date s = Date.today().addDays(-30);
        Date e = Date.today().addDays(300);
        ContractAmendController.assetSource = new StubAssets(new List<Asset>{
            fakeAsset(1, g.get('Group A'), s, e),
            fakeAsset(2, g.get('Group A'), s, e),
            fakeAsset(3, g.get('Group B'), s, e.addDays(10)),
            fakeAsset(4, null, s, e),
            fakeAsset(5, g.get('Other Contract Group'), s, e)
        }, lastAction);
    }

    @IsTest
    static void getAmendContext_CountsGroupsAndDateWindow() {
        useStandardFixture(Datetime.newInstanceGmt(Date.today().addDays(-5), Time.newInstance(0, 0, 0, 0)));

        Test.startTest();
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contract().Id);
        Test.stopTest();

        Assert.isNull(ctx.reason, 'Contract should be amendable');
        Assert.areEqual(4, ctx.totalAssets, 'Asset from another contract group is excluded');
        Assert.areEqual(1, ctx.ungroupedAssets, 'One asset has no group');
        Assert.areEqual(2, ctx.groups.size(), 'Only this contract\'s groups are offered');
        Assert.areEqual('Group A', ctx.groups[0].name, 'Groups follow sort order');
        Assert.areEqual(2, ctx.groups[0].assetCount, 'Group A has two assets');
        Assert.areEqual(Date.today().addDays(-4), ctx.minDate, 'Day after the latest asset action');
        Assert.areEqual(Date.today().addDays(299), ctx.maxDate, 'Day before the first asset ends');
    }

    @IsTest
    static void createAmendment_AllScope_SendsEveryEligibleAsset() {
        useStandardFixture(null);
        StubAmender stub = new StubAmender();
        ContractAmendController.amender = stub;
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contract().Id);

        Test.startTest();
        ContractAmendController.CreateResult res =
            ContractAmendController.createAmendment(contract().Id, 'ALL', null, ctx.minDate);
        Test.stopTest();

        Assert.areEqual(4, stub.received.size(), 'All four eligible assets amended');
        Assert.areEqual(4, res.assetCount, 'Asset count reported');
        Assert.areEqual(2, res.groupCount, 'Two groups involved');
        Assert.areEqual(ctx.minDate, stub.receivedDate, 'Chosen date passed through');
        Assert.isNotNull(res.quoteId, 'Quote id returned');
    }

    @IsTest
    static void createAmendment_GroupScope_SendsOnlyThoseGroupsAssets() {
        useStandardFixture(null);
        StubAmender stub = new StubAmender();
        ContractAmendController.amender = stub;
        Id groupA = groups().get('Group A').Id;
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contract().Id);

        ContractAmendController.CreateResult res =
            ContractAmendController.createAmendment(contract().Id, 'GROUPS', new List<Id>{ groupA }, ctx.minDate);

        Assert.areEqual(2, stub.received.size(), 'Only Group A assets amended');
        Assert.areEqual(1, res.groupCount, 'One group involved');
    }

    @IsTest
    static void createAmendment_Validation() {
        useStandardFixture(null);
        ContractAmendController.amender = new StubAmender();
        Id contractId = contract().Id;
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contractId);
        Id foreign = groups().get('Other Contract Group').Id;

        assertThrows(contractId, 'GROUPS', new List<Id>(), ctx.minDate, 'at least one asset group');
        assertThrows(contractId, 'GROUPS', new List<Id>{ foreign }, ctx.minDate, 'not on this contract');
        assertThrows(contractId, 'ALL', null, ctx.maxDate.addDays(1), 'Choose a start date between');
        assertThrows(contractId, 'ALL', null, null, 'Choose an amendment start date');
        assertThrows(contractId, 'SOME', null, ctx.minDate, 'All related assets or Select asset groups');
    }

    @IsTest
    static void createAmendment_PlatformError_Surfaces() {
        useStandardFixture(null);
        StubAmender stub = new StubAmender();
        stub.fail = true;
        ContractAmendController.amender = stub;
        Id contractId = contract().Id;
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contractId);
        assertThrows(contractId, 'ALL', null, ctx.minDate, 'Platform said no');
    }

    @IsTest
    static void getAmendContext_NoAssets_ReturnsReason() {
        ContractAmendController.assetSource = new StubAssets(new List<Asset>(), null);
        ContractAmendController.AmendContext ctx = ContractAmendController.getAmendContext(contract().Id);
        Assert.isTrue(ctx.reason.contains('no active assets'), ctx.reason);
        try {
            ContractAmendController.createAmendment(contract().Id, 'ALL', null, Date.today());
            Assert.fail('No assets should block the amendment');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('no active assets'), ex.getMessage());
        }
    }

    @IsTest
    static void defaultAssetSource_RunsAgainstRealContract() {
        List<Asset> rows = new ContractAmendController.AssetSource().eligible(contract().Id);
        Assert.areEqual(0, rows.size(), 'Fixture contract has no related assets');
        Assert.isNull(new ContractAmendController.AssetSource().latestActionDate(new Set<Id>()), 'No actions');
    }

    @IsTest
    static void finishAmendment_SetsQuoteStartDate() {
        Account account = [SELECT Id, Name FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Quote q = TestDataFactory.createQuote(account, 'Amend Finish Quote');
        Date d = Date.today().addDays(3);

        Test.startTest();
        ContractAmendController.FinishResult res = ContractAmendController.finishAmendment(q.Id, d);
        Test.stopTest();

        Assert.areEqual(d, [SELECT StartDate FROM Quote WHERE Id = :q.Id].StartDate, 'Start date set');
        Assert.areEqual(0, res.lineCount, 'Fixture quote has no lines');
        try {
            ContractAmendController.finishAmendment(null, d);
            Assert.fail('Missing quote should throw');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('missing'), ex.getMessage());
        }
    }

    @IsTest
    static void amendDateText_IsIsoString() {
        Assert.areEqual('2027-01-05T00:00:00', ContractAmendController.amendDateText(Date.newInstance(2027, 1, 5)), 'Format');
    }

    private static void assertThrows(Id contractId, String scope, List<Id> groupIds, Date d, String expected) {
        try {
            ContractAmendController.createAmendment(contractId, scope, groupIds, d);
            Assert.fail('Expected error: ' + expected);
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains(expected), ex.getMessage());
        }
    }
}