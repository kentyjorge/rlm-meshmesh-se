@isTest
private class AssetGroupReplayServiceTest {

    @TestSetup
    static void setup() {
        Account a = new Account(Name = 'Replay Co');
        insert a;
        Product2 p = new Product2(Name = 'Replay Product', IsActive = true);
        insert p;
        insert new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id,
                                  UnitPrice = 100, IsActive = true);
        Asset_Group__c parent = new Asset_Group__c(Name = 'Solution', Group_Key__c = 'K-PARENT', Account__c = a.Id,
                                                   Sort_Order__c = 1, Status__c = 'Active');
        insert parent;
        insert new List<Asset_Group__c>{
            new Asset_Group__c(Name = 'Core Platform', Group_Key__c = 'K-CORE', Account__c = a.Id, Sort_Order__c = 2,
                               Discount__c = 10, Description__c = 'Core', Parent_Asset_Group__c = parent.Id,
                               Group_Type__c = 'CPQOrderGroup', Status__c = 'Active'),
            new Asset_Group__c(Name = 'Add-Ons', Group_Key__c = 'K-ADDON', Account__c = a.Id, Sort_Order__c = 3,
                               Group_Type__c = 'NotARealType', Status__c = 'Active') };
        Map<String, Id> agByKey = new Map<String, Id>();
        for (Asset_Group__c g : [SELECT Id, Group_Key__c FROM Asset_Group__c]) { agByKey.put(g.Group_Key__c, g.Id); }
        insert new List<Asset>{
            new Asset(Name = 'Core Asset', AccountId = a.Id, Product2Id = p.Id, Asset_Group__c = agByKey.get('K-CORE')),
            new Asset(Name = 'Addon Asset', AccountId = a.Id, Product2Id = p.Id, Asset_Group__c = agByKey.get('K-ADDON')),
            new Asset(Name = 'Ungrouped Asset', AccountId = a.Id, Product2Id = p.Id) };
    }

    private static Quote newQuote() {
        Account a = [SELECT Id FROM Account LIMIT 1];
        Opportunity o = new Opportunity(Name = 'Replay Opp', AccountId = a.Id, StageName = 'Prospecting',
                                        CloseDate = Date.today().addDays(30), Pricebook2Id = Test.getStandardPricebookId());
        insert o;
        Quote q = new Quote(Name = 'Replay Quote', OpportunityId = o.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        return q;
    }

    private static QuoteLineItem lineFor(Quote q, String assetName, String actionType) {
        PricebookEntry pbe = [SELECT Id FROM PricebookEntry LIMIT 1];
        Id actionId = null;
        if (assetName != null) {
            QuoteAction qa = new QuoteAction(QuoteId = q.Id, Type = actionType,
                                             SourceAssetId = [SELECT Id FROM Asset WHERE Name = :assetName].Id);
            insert qa;
            actionId = qa.Id;
        }
        // Revenue Cloud quantity rules per action type.
        QuoteLineItem l = new QuoteLineItem(QuoteId = q.Id, PricebookEntryId = pbe.Id, Quantity = 1, UnitPrice = 100,
                                            QuoteActionId = actionId);
        if (actionType == 'Amend') { l.StartQuantity = 1; }
        if (actionType == 'No Change') { l.StartQuantity = 1; l.Quantity = 0; }
        return l;
    }

    @isTest
    static void rebuildsGroupsAndPlacesLines() {
        Quote q = newQuote();
        List<QuoteLineItem> lines = new List<QuoteLineItem>{
            lineFor(q, 'Core Asset', 'Amend'),
            lineFor(q, 'Addon Asset', 'No Change'),
            lineFor(q, null, null) };
        Test.startTest();
        insert lines;          // queueable runs at stopTest
        Test.stopTest();

        Map<String, QuoteLineGroup> byKey = new Map<String, QuoteLineGroup>();
        for (QuoteLineGroup g : [SELECT Id, Name, Group_Key__c, Discount, Description, SortOrder, Type,
                                        ParentQuoteLineGroupId FROM QuoteLineGroup WHERE QuoteId = :q.Id]) {
            byKey.put(g.Group_Key__c, g);
        }
        System.assert(byKey.containsKey('K-CORE'));
        System.assert(byKey.containsKey('K-ADDON'));
        System.assert(byKey.containsKey('K-PARENT'), 'Parent group recreated');
        System.assertEquals(byKey.get('K-PARENT').Id, byKey.get('K-CORE').ParentQuoteLineGroupId);
        System.assertEquals(10, byKey.get('K-CORE').Discount);
        System.assertEquals('Core', byKey.get('K-CORE').Description);
        QuoteLineGroup def = byKey.get(AssetGroupKeys.DEFAULT_PREFIX + q.Id);
        System.assertNotEquals(null, def, 'Default group created for net-new line');
        System.assertEquals('New This Amendment', def.Name);
        System.assertEquals('CPQQuoteGroup', byKey.get('K-CORE').Type, 'Order-side type translated');
        System.assertEquals('CPQQuoteGroup', byKey.get('K-ADDON').Type, 'Unknown type falls back');
        System.assertEquals('CPQQuoteGroup', def.Type);
        System.assertEquals(0, [SELECT COUNT() FROM QuoteLineItem WHERE QuoteId = :q.Id AND QuoteLineGroupId = null]);
        System.assertEquals(byKey.get('K-CORE').Id,
            [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE Id = :lines[0].Id].QuoteLineGroupId);
    }

    @isTest
    static void renewalNamesDefaultGroupAndRerunIsIdempotent() {
        Quote q = newQuote();
        AssetGroupReplayService.forceSync = true;
        insert new List<QuoteLineItem>{ lineFor(q, 'Core Asset', 'Renew'), lineFor(q, 'Ungrouped Asset', 'Renew') };
        Integer groupsAfterFirst = [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :q.Id];

        Test.startTest();
        List<Integer> placed = AssetGroupReplayService.replayFromFlow(new List<Id>{ q.Id });
        Test.stopTest();

        System.assertEquals(0, placed[0], 'Nothing left to place on re-run');
        System.assertEquals(groupsAfterFirst, [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :q.Id]);
        String diag = 'groups=' + [SELECT Name, Group_Key__c FROM QuoteLineGroup WHERE QuoteId = :q.Id]
            + ' lines=' + [SELECT QuoteLineGroupId, QuoteAction.Type, QuoteAction.SourceAssetId, SegmentType, RampIdentifier FROM QuoteLineItem WHERE QuoteId = :q.Id]
            + ' assets=' + [SELECT Id, Name, Asset_Group__c FROM Asset];
        List<QuoteLineGroup> defs = [SELECT Name FROM QuoteLineGroup WHERE QuoteId = :q.Id AND Group_Key__c LIKE 'DEFAULT-%'];
        System.assertEquals(1, defs.size(), diag);
        System.assertEquals('New This Renewal', defs[0].Name);
    }

    @isTest
    static void leavesNewBusinessAndRampLinesAlone() {
        Quote q = newQuote();
        AssetGroupReplayService.forceSync = true;
        PricebookEntry pbe = [SELECT Id FROM PricebookEntry LIMIT 1];
        Test.startTest();
        insert new QuoteLineItem(QuoteId = q.Id, PricebookEntryId = pbe.Id, Quantity = 1, UnitPrice = 100);
        QuoteLineItem ramp = lineFor(q, 'Core Asset', 'Amend');
        ramp.RampIdentifier = 'RAMP-TEST-1';
        insert ramp;
        Test.stopTest();
        System.assertEquals(null, [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE Id = :ramp.Id].QuoteLineGroupId,
            'Ramp segment lines are left for Revenue Cloud');
        System.assertEquals(0, [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :q.Id AND Group_Key__c LIKE 'DEFAULT-%'],
            'No default group when no rebuilt group is in use');
        System.assertEquals(0, AssetGroupReplayService.replay(null));
        System.assertEquals(0, AssetGroupReplayService.replay(new Set<Id>()));
    }

    @isTest
    static void quoteGroupTypeMapping() {
        System.assertEquals('CPQQuoteGroup', AssetGroupReplayService.quoteGroupType('CPQOrderGroup'));
        System.assertEquals('CPQQuoteGroup', AssetGroupReplayService.quoteGroupType(null));
        System.assertEquals('CPQQuoteGroup', AssetGroupReplayService.quoteGroupType('Bogus'));
        System.assertEquals('AssetSwap', AssetGroupReplayService.quoteGroupType('AssetSwap'));
        System.assertEquals(0, AssetGroupReplayService.replayEachSafely(null));
    }
}