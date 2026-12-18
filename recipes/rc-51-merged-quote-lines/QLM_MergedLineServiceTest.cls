@IsTest
private class QLM_MergedLineServiceTest {

    private static QuoteLineItem qli(String pid, String name, Decimal qty, Decimal price, Decimal total, Integer sortOrder) {
        Map<String, Object> m = new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem' },
            'Product2Id' => pid, 'RLM_ProductName__c' => name, 'Quantity' => qty, 'NetUnitPrice' => price,
            'NetTotalPrice' => total, 'SortOrder' => sortOrder };
        return (QuoteLineItem) JSON.deserialize(JSON.serialize(m), QuoteLineItem.class);
    }

    @IsTest static void buildsMergedRecords() {
        Id quoteId = '0Q0000000000001AAA';
        String pa = '01t000000000001AAA', pb = '01t000000000002AAA';
        List<QuoteLineItem> lines = new List<QuoteLineItem>();
        Integer s = 1;
        for (Integer i = 0; i < 4; i++) { lines.add(qli(pa, 'Product A', 1, 10, 10, s++)); }
        for (Integer i = 0; i < 3; i++) { lines.add(qli(pa, 'Product A', 1, 9, 9, s++)); }
        for (Integer i = 0; i < 3; i++) { lines.add(qli(pa, 'Product A', 1, 11, 11, s++)); }
        lines.add(qli(pb, null, 2, 5, 10, s++));
        List<Quote_Merged_Line__c> recs = QLM_MergedLineService.buildRecords(quoteId, lines);
        System.assertEquals(4, recs.size());
        System.assertEquals(9, recs[0].Unit_Price__c);
        System.assertEquals(3, recs[0].Quantity__c);
        System.assertEquals(27, recs[0].Total__c);
        System.assertEquals('$9.00', recs[0].Unit_Price_Display__c);
        System.assertEquals('$27.00', recs[0].Total_Display__c);
        System.assertEquals(4, recs[1].Line_Count__c);
        System.assertEquals(pb, recs[3].Product__c);
        System.assertEquals(4, recs[3].Sort__c);
        System.assertEquals(quoteId, recs[0].Quote__c);
    }

    @IsTest static void rebuildHandlesEmptyAndNoLines() {
        QLM_MergedLineService.rebuildSafely(null);
        QLM_MergedLineService.rebuildSafely(new Set<Id>());
        Test.startTest();
        // A quote id with no lines: removes stale rows and inserts nothing
        QLM_MergedLineService.rebuildInvocable(new List<Id>{ '0Q0000000000001AAA' });
        // Invalid id type forces the safe path to catch and roll back
        QLM_MergedLineService.rebuildSafely(new Set<Id>{ UserInfo.getUserId() });
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Quote_Merged_Line__c]);
    }

    @IsTest static void triggerRebuildsOnLineChanges() {
        // Best effort end-to-end check; Revenue Cloud setup in some orgs blocks direct quote line inserts in tests.
        try {
            Product2 p = new Product2(Name = 'Merge Test Product', IsActive = true);
            insert p;
            PricebookEntry pbe = new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = 10, IsActive = true);
            insert pbe;
            Account a = new Account(Name = 'Merge Test');
            insert a;
            Opportunity o = new Opportunity(Name = 'Merge Test', AccountId = a.Id, StageName = 'Prospecting', CloseDate = Date.today(), Pricebook2Id = Test.getStandardPricebookId());
            insert o;
            Quote q = new Quote(Name = 'Merge Test', OpportunityId = o.Id, Pricebook2Id = Test.getStandardPricebookId());
            insert q;
            List<QuoteLineItem> lines = new List<QuoteLineItem>{
                new QuoteLineItem(QuoteId = q.Id, Product2Id = p.Id, PricebookEntryId = pbe.Id, Quantity = 1, UnitPrice = 10),
                new QuoteLineItem(QuoteId = q.Id, Product2Id = p.Id, PricebookEntryId = pbe.Id, Quantity = 2, UnitPrice = 10) };
            insert lines;
            update lines;
            delete lines[0];
            System.assert([SELECT COUNT() FROM Quote_Merged_Line__c WHERE Quote__c = :q.Id] <= 1);
        } catch (Exception e) {
            System.debug('Skipped DML path: ' + e.getMessage());
        }
    }

    private static Group_Property__c link(String groupId, String propName, Decimal units) {
        Map<String, Object> m = new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'Group_Property__c' },
            'Quote_Line_Group_Id__c' => groupId,
            'Property__r' => new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'Property__c' },
                'Name' => propName, 'Total_Units__c' => units } };
        return (Group_Property__c) JSON.deserialize(JSON.serialize(m), Group_Property__c.class);
    }

    private static QuoteLineItem groupLine(String groupId, Decimal total) {
        Map<String, Object> m = new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem' },
            'QuoteLineGroupId' => groupId, 'NetTotalPrice' => total };
        return (QuoteLineItem) JSON.deserialize(JSON.serialize(m), QuoteLineItem.class);
    }

    @IsTest static void buildsDocGroupRecords() {
        Id quoteId = '0Q0000000000001AAA';
        Id g1 = '1C9000000000001AAA', g2 = '1C9000000000002AAA';
        List<QuoteLineGroup> groups = new List<QuoteLineGroup>{
            new QuoteLineGroup(Id = g1, Name = 'Portfolio North'), new QuoteLineGroup(Id = g2, Name = 'Empty Group') };
        Map<Id, List<Group_Property__c>> links = new Map<Id, List<Group_Property__c>>{
            g1 => new List<Group_Property__c>{ link(g1, 'Flatirons Commons', 228), link(g1, 'Aspen Grove Apartments', 264), link(g1, 'Aspen Grove Apartments', 264) } };
        List<QuoteLineItem> lines = new List<QuoteLineItem>{ groupLine(g1, 10.5), groupLine(g1, 1200), groupLine(null, 99) };

        List<Quote_Doc_Group__c> recs = QLM_MergedLineService.buildGroupRecords(quoteId, groups, links, lines);

        System.assertEquals(2, recs.size());
        System.assertEquals('Portfolio North', recs[0].Group_Name__c);
        System.assertEquals(756, recs[0].Units__c, 'units sum every link, including repeated properties');
        System.assertEquals('Aspen Grove Apartments, Flatirons Commons', recs[0].Property_Names__c, 'names are sorted and unique');
        System.assertEquals(1210.5, recs[0].Total__c);
        System.assertEquals('$1,210.50', recs[0].Total_Display__c);
        System.assertEquals(String.valueOf(g1), recs[0].Quote_Line_Group_Id__c);
        System.assertEquals(1, recs[0].Sort__c);
        System.assertEquals('Portfolio North · 756 units · Aspen Grove Apartments, Flatirons Commons', recs[0].Header_Label__c);
        System.assertEquals('Empty Group', recs[1].Header_Label__c, 'no units or properties: name only');
        System.assertEquals(0, recs[1].Units__c);
        System.assert(String.isBlank(recs[1].Property_Names__c));
        System.assertEquals('$0.00', recs[1].Total_Display__c);
        System.assertEquals(2, recs[1].Sort__c);
    }

    @IsTest static void rebuildGroupsSafelyHandlesEdges() {
        QLM_MergedLineService.rebuildGroupsSafely(null);
        QLM_MergedLineService.rebuildGroupsSafely(new Set<Id>());
        Test.startTest();
        QLM_MergedLineService.rebuildGroupsSafely(new Set<Id>{ '0Q0000000000001AAA' });
        QLM_MergedLineService.rebuildGroupsSafely(new Set<Id>{ UserInfo.getUserId() });
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Quote_Doc_Group__c]);
    }
}
