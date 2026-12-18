@isTest
private class AssetGroupCaptureServiceTest {

    private class Fixture {
        Account acct; Order ord; PricebookEntry pbe;
        List<OrderItem> items = new List<OrderItem>();
        List<Asset> assets = new List<Asset>();
    }

    private static Fixture build(Map<String, Integer> linesPerGroup, Boolean addRamp) {
        Fixture f = new Fixture();
        f.acct = new Account(Name = 'Asset Group Test Co');
        insert f.acct;
        Product2 p = new Product2(Name = 'AG Test Product', IsActive = true);
        insert p;
        f.pbe = new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id,
                                   UnitPrice = 100, IsActive = true);
        insert f.pbe;
        f.ord = new Order(AccountId = f.acct.Id, EffectiveDate = Date.today(), Status = 'Draft',
                          Pricebook2Id = Test.getStandardPricebookId());
        insert f.ord;

        Map<String, OrderItemGroup> groups = new Map<String, OrderItemGroup>();
        Integer s = 1;
        for (String name : linesPerGroup.keySet()) {
            groups.put(name, new OrderItemGroup(OrderId = f.ord.Id, Name = name, SortOrder = s++,
                                                Description = name + ' description', Discount = 10));
        }
        if (addRamp) {
            groups.put('Ramp Schedule', new OrderItemGroup(OrderId = f.ord.Id, Name = 'Ramp Schedule', SortOrder = 90));
        }
        insert groups.values();
        if (addRamp) {
            insert new OrderItemGroup(OrderId = f.ord.Id, Name = 'Year 1', SortOrder = 91, IsRamped = true,
                                      SegmentType = 'Yearly',
                                      ParentOrderItemGroupId = groups.get('Ramp Schedule').Id);
        }

        for (String name : linesPerGroup.keySet()) {
            for (Integer i = 0; i < linesPerGroup.get(name); i++) {
                f.items.add(new OrderItem(OrderId = f.ord.Id, PricebookEntryId = f.pbe.Id, Quantity = 1,
                                          UnitPrice = 100, OrderItemGroupId = groups.get(name).Id));
            }
        }
        insert f.items;

        for (OrderItem oi : f.items) {
            f.assets.add(new Asset(Name = 'AG Asset', AccountId = f.acct.Id, Product2Id = p.Id));
        }
        insert f.assets;

        List<AssetAction> actions = new List<AssetAction>();
        for (Asset a : f.assets) {
            actions.add(new AssetAction(AssetId = a.Id, Type = 'Generate', CategoryEnum = 'Initial Sale',
                                        ActionDate = Datetime.now(), QuantityChange = 1, MrrChange = 0, Amount = 100));
        }
        insert actions;
        List<AssetActionSource> srcs = new List<AssetActionSource>();
        for (Integer i = 0; i < actions.size(); i++) {
            srcs.add(new AssetActionSource(AssetActionId = actions[i].Id, ReferenceEntityItemId = f.items[i].Id));
        }
        insert srcs;
        return f;
    }

    @isTest
    static void capturesGroupsAndStampsAssets() {
        Fixture f = build(new Map<String, Integer>{ 'Core Platform' => 2, 'Add-Ons' => 1 }, false);

        Test.startTest();
        AssetGroupCaptureService.CaptureResult r = AssetGroupCaptureService.capture(new Set<Id>{ f.ord.Id });
        Test.stopTest();

        System.assertEquals(2, r.groupsUpserted);
        System.assertEquals(3, r.assetsStamped);
        Map<String, Asset_Group__c> byName = new Map<String, Asset_Group__c>();
        for (Asset_Group__c g : [SELECT Name, Account__c, Discount__c, Current_Asset_Count__c, Status__c,
                                        Description__c, Group_Key__c FROM Asset_Group__c]) {
            byName.put(g.Name, g);
        }
        System.assertEquals(2, byName.size());
        System.assertEquals(2, byName.get('Core Platform').Current_Asset_Count__c);
        System.assertEquals(1, byName.get('Add-Ons').Current_Asset_Count__c);
        System.assertEquals(f.acct.Id, byName.get('Core Platform').Account__c);
        System.assertEquals(10, byName.get('Core Platform').Discount__c);
        System.assertEquals('Active', byName.get('Core Platform').Status__c);
        System.assertEquals(0, [SELECT COUNT() FROM Asset WHERE Asset_Group__c = null]);
    }

    @isTest
    static void isIdempotent() {
        Fixture f = build(new Map<String, Integer>{ 'Core Platform' => 2 }, false);
        Test.startTest();
        AssetGroupCaptureService.capture(new Set<Id>{ f.ord.Id });
        AssetGroupCaptureService.CaptureResult second = AssetGroupCaptureService.capture(new Set<Id>{ f.ord.Id });
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Asset_Group__c]);
        System.assertEquals(0, second.assetsStamped, 'Second run should not restamp');
    }

    @isTest
    static void skipsRampGroupsAndInvocableWorks() {
        Fixture f = build(new Map<String, Integer>{ 'Services' => 1 }, true);
        Test.startTest();
        AssetGroupCaptureService.captureFromFlow(new List<String>{ String.valueOf(f.ord.Id), '' });
        Test.stopTest();
        List<Asset_Group__c> ags = [SELECT Name FROM Asset_Group__c];
        System.assertEquals(1, ags.size(), 'Ramp Schedule and Year 1 must be skipped');
        System.assertEquals('Services', ags[0].Name);
    }

    @isTest
    static void nestedGroupsKeepHierarchyAndEmptyInputIsSafe() {
        Fixture f = build(new Map<String, Integer>{ 'Parent' => 1, 'Child' => 1 }, false);
        OrderItemGroup parent = [SELECT Id FROM OrderItemGroup WHERE Name = 'Parent'];
        OrderItemGroup child = [SELECT Id FROM OrderItemGroup WHERE Name = 'Child'];
        child.ParentOrderItemGroupId = parent.Id;
        update child;
        Test.startTest();
        AssetGroupCaptureService.capture(new Set<Id>());
        AssetGroupCaptureService.capture(null);
        AssetGroupCaptureService.capture(new Set<Id>{ f.ord.Id });
        Test.stopTest();
        Asset_Group__c c = [SELECT Parent_Asset_Group__r.Name FROM Asset_Group__c WHERE Name = 'Child'];
        System.assertEquals('Parent', c.Parent_Asset_Group__r.Name);
    }

    @isTest
    static void quoteLineGroupKeysAreMinted() {
        List<QuoteLineGroup> gs = new List<QuoteLineGroup>{
            new QuoteLineGroup(Name = 'A'), new QuoteLineGroup(Name = 'B', Group_Key__c = 'KEEP-ME') };
        AssetGroupKeys.stampQuoteLineGroups(gs);
        System.assert(String.isNotBlank(gs[0].Group_Key__c));
        System.assertEquals('KEEP-ME', gs[1].Group_Key__c);
    }

    @isTest
    static void quoteLineGroupTriggerMintsKeyOnInsert() {
        Account a = new Account(Name = 'QLG Key Co');
        insert a;
        Opportunity o = new Opportunity(Name = 'QLG Key Opp', AccountId = a.Id, StageName = 'Prospecting',
                                        CloseDate = Date.today().addDays(30), Pricebook2Id = Test.getStandardPricebookId());
        insert o;
        Quote q = new Quote(Name = 'QLG Key Quote', OpportunityId = o.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        QuoteLineGroup g = new QuoteLineGroup(QuoteId = q.Id, Name = 'Core', SortOrder = 1);
        Test.startTest();
        insert g;
        Test.stopTest();
        System.assert(String.isNotBlank([SELECT Group_Key__c FROM QuoteLineGroup WHERE Id = :g.Id].Group_Key__c));
    }
}