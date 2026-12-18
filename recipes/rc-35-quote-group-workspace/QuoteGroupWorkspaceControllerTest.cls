/**
 * Tests for the quote group workspace.
 */
@isTest
private class QuoteGroupWorkspaceControllerTest {
    private static final Integer BULK_GROUP_COUNT = 251;
    private static final String QUOTE_NAME = 'Test Quote';
    private static final String ACCOUNT_NAME = 'Test Account';

    @TestSetup
    static void setup() {
        Account account = RLM_WorkspaceTestData.createAccount(ACCOUNT_NAME);
        RLM_WorkspaceTestData.createQuote(account, QUOTE_NAME);
        RLM_WorkspaceTestData.createLinkedRecords(account, 3);
    }

    @isTest
    static void getWorkspace_ReturnsAccountLinkedRecords_WhenQuoteHasAccount() {
        Quote quote = setupQuote();
        List<Linked_Record__c> linkedRecords = setupLinkedRecords();

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.getWorkspace(quote.Id);
        Test.stopTest();

        Assert.areEqual(quote.QuoteAccountId, workspace.accountId, 'Quote account should be the linked record account');
        Assert.areEqual(ACCOUNT_NAME, workspace.accountName, 'Account name should come from the quote account');
        Assert.isTrue(workspace.hasAccount, 'A resolved account should be flagged');
        Assert.areEqual(linkedRecords.size(), workspace.linkedRecords.size(), 'Every account linked record should be listed');
        Assert.areEqual(0, workspace.groups.size(), 'A new quote has no groups');
        Assert.areEqual(0, workspace.lines.size(), 'A new quote has no lines');
    }

    @isTest
    static void getWorkspace_ListsLinkedRecords_ForAccountOnQuote() {
        Account quoteAccount = RLM_WorkspaceTestData.createAccount('Quote Account');
        Account otherAccount = RLM_WorkspaceTestData.createAccount('Other Account');
        RLM_WorkspaceTestData.createLinkedRecords(quoteAccount, 1);
        RLM_WorkspaceTestData.createLinkedRecords(otherAccount, 1);
        Quote quote = RLM_WorkspaceTestData.createQuote(quoteAccount, 'Account Quote');
        quote.QuoteAccountId = otherAccount.Id;
        update quote;
        quote = [SELECT AccountId, QuoteAccountId FROM Quote WHERE Id = :quote.Id];
        Id expectedAccountId = quote.AccountId != null ? quote.AccountId : quote.QuoteAccountId;

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.getWorkspace(quote.Id);
        Test.stopTest();

        Account expectedAccount = [SELECT Name FROM Account WHERE Id = :expectedAccountId];
        Assert.areEqual(expectedAccountId, workspace.accountId, 'The account on the quote should own the linked record list');
        Assert.areEqual(1, workspace.linkedRecords.size(), 'Linked records from another account should be excluded');
        Assert.areEqual(expectedAccount.Name + ' LinkedRecord 0', workspace.linkedRecords[0].name, 'The listed linkedRecord should belong to the quote account');
    }

    @isTest
    static void getWorkspace_Throws_WhenQuoteIdMissing() {
        Test.startTest();
        try {
            QuoteGroupWorkspaceController.getWorkspace(null);
            Assert.fail('A missing quote should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('quote'), 'The message should say a quote is required');
        }
        Test.stopTest();
    }

    @isTest
    static void createGroups_InsertsGroupsAndSharedLinkedRecords_WhenNamesProvided() {
        Quote quote = setupQuote();
        List<Id> linkedRecordIds = new List<Id>{ setupLinkedRecords()[0].Id, setupLinkedRecords()[1].Id };

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North', '  South  ', '' },
            linkedRecordIds
        );
        Test.stopTest();

        Assert.areEqual(2, workspace.groups.size(), 'Blank names should be skipped');
        Assert.areEqual(2, workspace.groups[0].linkedRecords.size(), 'Each new group should receive the shared linkedRecords');
        Assert.areEqual(2, workspace.groups[1].linkedRecords.size(), 'The second group should receive the same linkedRecords');
        Assert.areEqual(2, [
            SELECT COUNT()
            FROM Group_Link__c
            WHERE Quote_Line_Group_Id__c = :String.valueOf(workspace.groups[0].id)
        ], 'Both linked record links should be stored');
    }

    @isTest
    static void createGroups_InsertsGroups_WhenNoLinkedRecordsSelected() {
        Quote quote = setupQuote();

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'Unlinked' },
            new List<Id>()
        );
        Test.stopTest();

        Assert.areEqual(1, workspace.groups.size(), 'A group should be created without linked records');
        Assert.areEqual(0, workspace.groups[0].linkedRecords.size(), 'No junction rows should be created');
    }

    @isTest
    static void createGroups_Throws_WhenNamesNull() {
        Quote quote = setupQuote();

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.createGroups(quote.Id, null, new List<Id>());
            Assert.fail('Null names should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('group name'), 'The message should ask for a group name');
        }
        Test.stopTest();
    }

    @isTest
    static void createGroups_Throws_WhenNamesBlank() {
        Quote quote = setupQuote();

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.createGroups(quote.Id, new List<String>{ '  ' }, null);
            Assert.fail('Blank names should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('group name'), 'The message should ask for a group name');
        }
        Test.stopTest();
    }

    @isTest
    static void createGroups_Throws_WhenLinkedRecordRepeated() {
        Quote quote = setupQuote();
        Id linkedRecordId = setupLinkedRecords()[0].Id;

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.createGroups(
                quote.Id,
                new List<String>{ 'North' },
                new List<Id>{ linkedRecordId, linkedRecordId }
            );
            Assert.fail('A repeated linked record should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('only once'), 'The message should reject a duplicate linked record');
        }
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :quote.Id], 'No group should be saved');
    }

    @isTest
    static void createGroups_Throws_WhenLinkedRecordFromAnotherAccount() {
        Quote quote = setupQuote();
        Account otherAccount = RLM_WorkspaceTestData.createAccount('Outside Management');
        Linked_Record__c outside = RLM_WorkspaceTestData.createLinkedRecords(otherAccount, 1)[0];

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.createGroups(
                quote.Id,
                new List<String>{ 'North' },
                new List<Id>{ outside.Id }
            );
            Assert.fail('A linked record from another account should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('quote account'), 'The message should require the quote account');
        }
        Test.stopTest();
    }

    @isTest
    static void createGroups_InsertsGroups_WhenBulkNames() {
        Quote quote = setupQuote();
        Id linkedRecordId = setupLinkedRecords()[0].Id;
        List<String> names = new List<String>();
        for (Integer index = 0; index < BULK_GROUP_COUNT; index++) {
            names.add('Group ' + index);
        }

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            names,
            new List<Id>{ linkedRecordId }
        );
        Test.stopTest();

        Assert.areEqual(BULK_GROUP_COUNT, workspace.groups.size(), 'Every bulk name should become a group');
        Assert.areEqual(BULK_GROUP_COUNT, [
            SELECT COUNT()
            FROM Group_Link__c
            WHERE Quote_Id__c = :String.valueOf(quote.Id)
        ], 'Each bulk group should have the shared linked record');
    }

    @isTest
    static void saveGroupLinkedRecords_ReplacesLinks_WhenLinkedRecordSetChanges() {
        Quote quote = setupQuote();
        List<Linked_Record__c> linkedRecords = setupLinkedRecords();
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>{ linkedRecords[0].Id, linkedRecords[1].Id }
        );

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace = QuoteGroupWorkspaceController.saveGroupLinkedRecords(
            created.groups[0].id,
            new List<Id>{ linkedRecords[1].Id, linkedRecords[2].Id }
        );
        Test.stopTest();

        Set<Id> linked = new Set<Id>();
        for (QuoteGroupWorkspaceController.LinkedRecordOption option : workspace.groups[0].linkedRecords) {
            linked.add(option.id);
        }
        Assert.areEqual(2, linked.size(), 'The group should keep two linked records');
        Assert.isFalse(linked.contains(linkedRecords[0].Id), 'The removed linkedRecord should be unlinked');
        Assert.isTrue(linked.contains(linkedRecords[1].Id), 'The shared linkedRecord should stay linked');
        Assert.isTrue(linked.contains(linkedRecords[2].Id), 'The added linkedRecord should be linked');
    }

    @isTest
    static void saveGroupLinkedRecords_Throws_WhenLinkedRecordRepeated() {
        Quote quote = setupQuote();
        Id linkedRecordId = setupLinkedRecords()[0].Id;
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>()
        );

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.saveGroupLinkedRecords(
                created.groups[0].id,
                new List<Id>{ linkedRecordId, linkedRecordId }
            );
            Assert.fail('A repeated linked record should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('only once'), 'The message should reject a duplicate linked record');
        }
        Test.stopTest();

        Assert.areEqual(0, [
            SELECT COUNT()
            FROM Group_Link__c
            WHERE Quote_Line_Group_Id__c = :String.valueOf(created.groups[0].id)
        ], 'A rejected save should not insert a link');
    }

    @isTest
    static void getWorkspace_DeletesLinks_WhenGroupIsGone() {
        Quote quote = setupQuote();
        Id linkedRecordId = setupLinkedRecords()[0].Id;
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>{ linkedRecordId }
        );
        delete [SELECT Id FROM QuoteLineGroup WHERE Id = :created.groups[0].id];

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.getWorkspace(quote.Id);
        Test.stopTest();

        Assert.areEqual(0, workspace.groups.size(), 'The deleted group should not be listed');
        Assert.areEqual(0, [
            SELECT COUNT()
            FROM Group_Link__c
            WHERE Quote_Id__c = :String.valueOf(quote.Id)
        ], 'Links for a deleted group should be removed');
    }

    @isTest
    static void assignNewLines_MovesNewLine_WhenLineWasAdded() {
        Quote quote = setupQuote();
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>()
        );
        QuoteLineItem added = insertQuoteLine(quote.Id, null);

        Test.startTest();
        QuoteGroupWorkspaceController.assignNewLines(
            quote.Id,
            created.groups[0].id,
            new List<Id>()
        );
        Test.stopTest();

        QuoteLineItem saved = [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE Id = :added.Id];
        Assert.areEqual(created.groups[0].id, saved.QuoteLineGroupId, 'The new line should move onto the selected group');
    }

    @isTest
    static void assignNewLines_LeavesExistingLine_WhenLineWasAlreadyThere() {
        Quote quote = setupQuote();
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North', 'South' },
            new List<Id>()
        );
        Id northId = created.groups[0].id;
        Id southId = created.groups[1].id;
        QuoteLineItem existing = insertQuoteLine(quote.Id, southId);

        Test.startTest();
        QuoteGroupWorkspaceController.assignNewLines(
            quote.Id,
            northId,
            new List<Id>{ existing.Id }
        );
        Test.stopTest();

        QuoteLineItem saved = [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE Id = :existing.Id];
        Assert.areEqual(southId, saved.QuoteLineGroupId, 'A line that already existed should stay on its group');
    }

    @isTest
    static void assignNewLines_LeavesOtherQuote_WhenLineIsElsewhere() {
        Quote quote = setupQuote();
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>()
        );
        Account otherAccount = RLM_WorkspaceTestData.createAccount('Other Quote Account');
        Quote otherQuote = RLM_WorkspaceTestData.createQuote(otherAccount, 'Other Quote');
        QuoteLineItem otherLine = insertQuoteLine(otherQuote.Id, null);

        Test.startTest();
        QuoteGroupWorkspaceController.assignNewLines(
            quote.Id,
            created.groups[0].id,
            new List<Id>()
        );
        Test.stopTest();

        QuoteLineItem saved = [SELECT QuoteLineGroupId FROM QuoteLineItem WHERE Id = :otherLine.Id];
        Assert.areEqual(null, saved.QuoteLineGroupId, 'A line on another quote should stay ungrouped');
    }

    @isTest
    static void deleteGroup_RemovesGroupLinesAndLinks() {
        Account account = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Id linkedRecordId = setupLinkedRecords()[0].Id;
        Quote quote = createGroupedQuoteThroughApi(account, linkedRecordId);
        QuoteLineGroup groupRow = [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :quote.Id LIMIT 1];
        Id groupId = groupRow.Id;
        QuoteLineItem line = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :quote.Id LIMIT 1];

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.deleteGroup(groupId);
        Test.stopTest();

        Assert.areEqual(0, workspace.groups.size(), 'The deleted group should not be listed');
        Assert.areEqual(0, [SELECT COUNT() FROM QuoteLineGroup WHERE Id = :groupId], 'The group should be deleted');
        Assert.areEqual(0, [SELECT COUNT() FROM QuoteLineItem WHERE Id = :line.Id], 'The group quote line should be deleted');
        Assert.areEqual(0, [
            SELECT COUNT()
            FROM Group_Link__c
            WHERE Quote_Line_Group_Id__c = :String.valueOf(groupId)
        ], 'LinkedRecord links for the group should be deleted');
    }

    @isTest
    static void resolveCatalogId_ReturnsId_WhenValueIsCatalogId() {
        ProductCatalog catalog = new ProductCatalog(Name = 'Id Catalog');
        insert catalog;

        Test.startTest();
        Id resolved = QuoteGroupWorkspaceController.resolveCatalogId(String.valueOf(catalog.Id));
        Test.stopTest();

        Assert.areEqual(catalog.Id, resolved, 'A catalog Id setting should resolve to that catalog');
    }

    @isTest
    static void resolveCatalogId_ReturnsId_WhenValueIsCatalogName() {
        ProductCatalog catalog = new ProductCatalog(Name = 'Named Catalog');
        insert catalog;

        Test.startTest();
        Id resolved = QuoteGroupWorkspaceController.resolveCatalogId('Named Catalog');
        Test.stopTest();

        Assert.areEqual(catalog.Id, resolved, 'A catalog name setting should resolve to that catalog');
    }

    @isTest
    static void resolveCatalogId_ReturnsNull_WhenValueIsBlank() {
        Test.startTest();
        Id resolved = QuoteGroupWorkspaceController.resolveCatalogId('   ');
        Test.stopTest();

        Assert.areEqual(null, resolved, 'A blank default catalog should leave the chooser in place');
    }

    @isTest
    static void getDefaultCatalogId_ResolvesName_FromSettings() {
        ProductCatalog catalog = new ProductCatalog(Name = 'Settings Catalog');
        insert catalog;
        Test.setMock(HttpCalloutMock.class, new CatalogSettingsMock(catalog.Name));

        Test.startTest();
        Id resolved = QuoteGroupWorkspaceController.getDefaultCatalogId();
        Test.stopTest();

        Assert.areEqual(catalog.Id, resolved, 'The Product Discovery default catalog name should resolve');
    }

    @isTest
    static void getWorkspace_ReturnsLineColumns_WhenQuoteHasLine() {
        Quote quote = setupQuote();
        QuoteGroupWorkspaceController.Workspace created = QuoteGroupWorkspaceController.createGroups(
            quote.Id,
            new List<String>{ 'North' },
            new List<Id>()
        );
        QuoteLineItem line = insertQuoteLine(quote.Id, created.groups[0].id);

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.getWorkspace(quote.Id);
        Test.stopTest();

        Assert.areEqual(1, workspace.groups[0].lineCount, 'The group line count should include the inserted line');
        Assert.areEqual(1, workspace.lines.size(), 'The line should be returned');
        Assert.areEqual(line.Id, workspace.lines[0].id, 'The returned line should be the inserted line');
        Assert.areEqual('Workspace Product', workspace.lines[0].productName, 'Product name should be returned');
        Assert.areEqual(3, workspace.lines[0].quantity, 'Quantity should be returned');
        Assert.areEqual(Date.today(), workspace.lines[0].startDate, 'Start date should be returned');
        Assert.areEqual(Date.today().addDays(30), workspace.lines[0].endDate, 'End date should be returned');
        Assert.areEqual(10, workspace.lines[0].discount, 'Discount should be returned');
        Assert.areEqual(created.groups[0].id, workspace.lines[0].groupId, 'The line should stay on its group');
    }

    @isTest
    static void updateLines_AppliesQuantityAndDiscount_WhenLinesEdited() {
        Account account = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Quote quote = createGroupedQuoteThroughApi(account, setupLinkedRecords()[0].Id);
        QuoteLineItem line = [SELECT Id, ListPrice FROM QuoteLineItem WHERE QuoteId = :quote.Id LIMIT 1];
        Assert.areEqual(25, line.ListPrice, 'The catalog price should be the list price');
        Decimal editedQuantity = 4;
        Decimal editedDiscount = 10;
        Decimal expectedSalesPrice = (line.ListPrice * (1 - editedDiscount / 100)).setScale(2);
        String payload = JSON.serialize(new List<Object>{
            new Map<String, Object>{
                'id' => line.Id,
                'quantity' => editedQuantity,
                'discount' => editedDiscount
            }
        });

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.updateLines(quote.Id, payload);
        Test.stopTest();

        QuoteLineItem saved = [SELECT Quantity, Discount, UnitPrice FROM QuoteLineItem WHERE Id = :line.Id];
        Assert.areEqual(editedQuantity, saved.Quantity, 'Quantity should be saved');
        Assert.areEqual(editedDiscount, saved.Discount, 'Discount should be saved');
        Assert.areEqual(expectedSalesPrice, saved.UnitPrice, 'Discount should set the sales price from list price');
        Assert.areEqual(1, workspace.lines.size(), 'The edited line should still be on the quote');
        Assert.areEqual(editedQuantity, workspace.lines[0].quantity, 'The workspace should return the new quantity');
        Assert.areEqual(editedDiscount, workspace.lines[0].discount, 'The workspace should return the new discount');
        Assert.areEqual(expectedSalesPrice, workspace.lines[0].salesPrice, 'The workspace should return the derived sales price');
    }

    @isTest
    static void updateLines_Throws_WhenLineIsNotOnQuote() {
        Quote quote = setupQuote();
        Account account = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Quote otherQuote = createGroupedQuoteThroughApi(account, setupLinkedRecords()[0].Id);
        QuoteLineItem line = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :otherQuote.Id LIMIT 1];
        String payload = JSON.serialize(new List<Object>{
            new Map<String, Object>{ 'id' => line.Id, 'quantity' => 2 }
        });

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.updateLines(quote.Id, payload);
            Assert.fail('A line from another quote should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('not on this quote'), 'The message should reject the other quote line');
        }
        Test.stopTest();
    }

    private static Quote createGroupedQuoteThroughApi(Account account, Id linkedRecordId) {
        Opportunity opportunity = new Opportunity(
            Name = 'API Quote Opportunity',
            AccountId = account.Id,
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30)
        );
        insert opportunity;
        Product2 product = new Product2(Name = 'Delete Product', IsActive = true);
        insert product;
        PricebookEntry entry = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(),
            Product2Id = product.Id,
            UnitPrice = 25,
            IsActive = true
        );
        insert entry;

        RevSalesTrxn.RecordResource quoteRecord = new RevSalesTrxn.RecordResource(Quote.SObjectType, 'POST');
        quoteRecord.fieldValues = new Map<String, Object>{
            'Name' => 'API Quote',
            'Pricebook2Id' => Test.getStandardPricebookId(),
            'OpportunityId' => opportunity.Id,
            'Status' => 'Draft',
            'QuoteAccountId' => account.Id
        };
        RevSalesTrxn.RecordResource groupRecord = new RevSalesTrxn.RecordResource(QuoteLineGroup.SObjectType, 'POST');
        groupRecord.fieldValues = new Map<String, Object>{
            'Name' => 'North',
            'QuoteId' => '@{refQuote.id}',
            'Type' => 'CPQQuoteGroup'
        };
        RevSalesTrxn.RecordResource lineRecord = new RevSalesTrxn.RecordResource(QuoteLineItem.SObjectType, 'POST');
        lineRecord.fieldValues = new Map<String, Object>{
            'QuoteId' => '@{refQuote.id}',
            'QuoteLineGroupId' => '@{refGroup.id}',
            'Product2Id' => product.Id,
            'PricebookEntryId' => entry.Id,
            'Quantity' => 1,
            'UnitPrice' => 25
        };
        RevSalesTrxn.PlaceSalesTransactionResponse response = RevSalesTrxn.PlaceSalesTransactionExecutor.execute(
            new RevSalesTrxn.GraphRequest(
                'createGroupedQuote',
                new List<RevSalesTrxn.RecordWithReferenceRequest>{
                    new RevSalesTrxn.RecordWithReferenceRequest('refQuote', quoteRecord),
                    new RevSalesTrxn.RecordWithReferenceRequest('refGroup', groupRecord),
                    new RevSalesTrxn.RecordWithReferenceRequest('refLine', lineRecord)
                }
            ),
            RevSalesTrxn.PricingPreferenceEnum.Skip,
            RevSalesTrxn.ConfigurationExecutionEnum.Skip,
            new RevSalesTrxn.ConfigurationOptionsInput(),
            null
        );
        Assert.isTrue(
            response != null && response.isSuccess,
            'The grouped quote should be created through Place Sales Transaction: ' +
                (response == null ? 'no response' : String.valueOf(response.errorResponse))
        );
        Quote quote = [SELECT Id FROM Quote WHERE Id = :response.salesTransactionId];
        QuoteLineGroup groupRow = [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :quote.Id LIMIT 1];
        insert new Group_Link__c(
            Quote_Id__c = String.valueOf(quote.Id),
            Quote_Line_Group_Id__c = String.valueOf(groupRow.Id),
            Linked_Record__c = linkedRecordId,
            Link_Key__c = String.valueOf(groupRow.Id) + '-' + String.valueOf(linkedRecordId)
        );
        return quote;
    }

    private class CatalogSettingsMock implements HttpCalloutMock {
        private String catalogValue;

        CatalogSettingsMock(String catalogValue) {
            this.catalogValue = catalogValue;
        }

        public HttpResponse respond(HttpRequest request) {
            HttpResponse response = new HttpResponse();
            response.setStatusCode(200);
            response.setBody(
                '<prodDiscDefaultCatalogOrgValue>' + catalogValue + '</prodDiscDefaultCatalogOrgValue>'
            );
            return response;
        }
    }

    private static Quote setupQuote() {
        return [SELECT Id, QuoteAccountId FROM Quote WHERE Name = :QUOTE_NAME LIMIT 1];
    }

    private static List<Linked_Record__c> setupLinkedRecords() {
        return [
            SELECT Id, Name
            FROM Linked_Record__c
            WHERE Account__r.Name = :ACCOUNT_NAME
            ORDER BY Name
        ];
    }

    @isTest
    static void getWorkspace_FlagsConfigurable_OnlyForBundleLines() {
        Quote quote = setupQuote();
        QuoteLineItem plainLine = insertQuoteLine(quote.Id, null);
        QuoteLineItem bundleLine = insertBundleQuoteLine(quote.Id);

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace = QuoteGroupWorkspaceController.getWorkspace(quote.Id);
        Test.stopTest();

        Map<Id, QuoteGroupWorkspaceController.LineRow> byId = new Map<Id, QuoteGroupWorkspaceController.LineRow>();
        for (QuoteGroupWorkspaceController.LineRow row : workspace.lines) {
            byId.put(row.id, row);
        }
        Assert.areEqual(false, byId.get(plainLine.Id).isConfigurable, 'A non-bundle line should not offer Configure');
        Assert.areEqual(true, byId.get(bundleLine.Id).isConfigurable, 'A bundle line should offer Configure');
        Assert.areEqual(false, byId.get(bundleLine.Id).isComponent, 'A bundle root is not a component');
    }

    @isTest
    static void getReconfigureLaunch_Throws_WhenLineIsNotABundle() {
        Quote quote = setupQuote();
        QuoteLineItem plainLine = insertQuoteLine(quote.Id, null);

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.getReconfigureLaunch(quote.Id, plainLine.Id);
            Assert.fail('A non-bundle line should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('not configurable'), 'The message should say the product is not configurable');
        }
        Test.stopTest();
    }

    @isTest
    static void getReconfigureLaunch_ReturnsFlow_ForBundleLine() {
        Quote quote = setupQuote();
        QuoteLineItem bundleLine = insertBundleQuoteLine(quote.Id);

        Test.startTest();
        Map<String, Object> launch = (Map<String, Object>) JSON.deserializeUntyped(
            QuoteGroupWorkspaceController.getReconfigureLaunch(quote.Id, bundleLine.Id)
        );
        Test.stopTest();

        Assert.isTrue(String.isNotBlank((String) launch.get('flowApiName')), 'A configurator flow should be resolved');
        Map<String, Object> context = (Map<String, Object>) launch.get('configuratorContext');
        Assert.areEqual(String.valueOf(quote.Id), context.get('transactionId'), 'The context should carry the quote');
        Assert.areEqual(String.valueOf(bundleLine.Id), context.get('transactionLineId'), 'The context should carry the bundle line');
    }

    @isTest
    static void commitReconfigured_Throws_WhenTreeOmitsTheBundle() {
        Quote quote = setupQuote();
        QuoteLineItem bundleLine = insertBundleQuoteLine(quote.Id);
        String payload = JSON.serialize(new Map<String, Object>{
            'SalesTransaction' => new List<Object>{
                new Map<String, Object>{
                    'id' => quote.Id,
                    'SalesTransactionItem' => new List<Object>{
                        new Map<String, Object>{ 'id' => 'ref_other', 'Quantity' => 1 }
                    }
                }
            }
        });

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.commitReconfigured(quote.Id, bundleLine.Id, payload);
            Assert.fail('A tree without the bundle root should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('did not return this bundle'), 'The message should reject the mismatched tree');
        }
        Test.stopTest();
    }

    @isTest
    static void commitReconfigured_MakesNoChange_WhenTreeMatchesTheQuote() {
        Quote quote = setupQuote();
        QuoteLineItem bundleLine = insertBundleQuoteLine(quote.Id);
        String payload = JSON.serialize(new Map<String, Object>{
            'SalesTransaction' => new List<Object>{
                new Map<String, Object>{
                    'id' => quote.Id,
                    'SalesTransactionItem' => new List<Object>{
                        new Map<String, Object>{ 'id' => bundleLine.Id, 'Quantity' => 1 }
                    }
                }
            }
        });

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.commitReconfigured(quote.Id, bundleLine.Id, payload);
        Test.stopTest();

        Assert.areEqual(1, workspace.lines.size(), 'The bundle line should still be on the quote');
        Assert.areEqual(1, [SELECT COUNT() FROM QuoteLineItem WHERE QuoteId = :quote.Id], 'No line should be added or removed');
    }

    @isTest
    static void deleteLine_RemovesStandaloneLine() {
        Account account = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Quote quote = createGroupedQuoteThroughApi(account, setupLinkedRecords()[0].Id);
        QuoteLineItem line = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :quote.Id LIMIT 1];

        Test.startTest();
        QuoteGroupWorkspaceController.Workspace workspace =
            QuoteGroupWorkspaceController.deleteLine(quote.Id, line.Id);
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM QuoteLineItem WHERE Id = :line.Id], 'The line should be deleted');
        Assert.areEqual(0, workspace.lines.size(), 'The workspace should no longer list the line');
    }

    @isTest
    static void deleteLineRecords_DeletesComponentsAndRelationships_RootLast() {
        Quote quote = setupQuote();
        QuoteLineItem root = insertBundleQuoteLine(quote.Id);
        QuoteLineItem child = insertQuoteLine(quote.Id, null);
        QuoteLineRelationship rel = relate(root.Id, child.Id);

        Test.startTest();
        List<RevSalesTrxn.RecordWithReferenceRequest> records =
            QuoteGroupWorkspaceController.deleteLineRecords(quote.Id, root.Id);
        Test.stopTest();

        Assert.areEqual(4, records.size(), 'Header patch, one relationship and two lines are expected');
        Assert.areEqual('PATCH', records[0].record.method, 'The header is patched first');
        Assert.areEqual(rel.Id, records[1].record.id, 'Relationships are deleted before lines');
        Assert.areEqual(child.Id, records[2].record.id, 'Components are deleted before the root');
        Assert.areEqual(root.Id, records[3].record.id, 'The root is deleted last');
        Assert.areEqual('DELETE', records[3].record.method, 'The root is deleted');
    }

    @isTest
    static void deleteLine_Throws_WhenLineIsComponent() {
        Quote quote = setupQuote();
        QuoteLineItem root = insertBundleQuoteLine(quote.Id);
        QuoteLineItem child = insertQuoteLine(quote.Id, null);
        relate(root.Id, child.Id);

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.deleteLine(quote.Id, child.Id);
            Assert.fail('A component line should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('parent and standalone'), 'The message should explain the rule');
        }
        Test.stopTest();
    }

    @isTest
    static void deleteLine_Throws_WhenLineIsNotOnQuote() {
        Quote quote = setupQuote();
        Account account = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME LIMIT 1];
        Quote otherQuote = createGroupedQuoteThroughApi(account, setupLinkedRecords()[0].Id);
        QuoteLineItem line = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :otherQuote.Id LIMIT 1];

        Test.startTest();
        try {
            QuoteGroupWorkspaceController.deleteLine(quote.Id, line.Id);
            Assert.fail('A line from another quote should be rejected');
        } catch (AuraHandledException ex) {
            Assert.isTrue(ex.getMessage().contains('not on this quote'), 'The message should reject the other quote line');
        }
        Test.stopTest();
    }

    private static QuoteLineRelationship relate(Id mainId, Id associatedId) {
        ProductRelationshipType relType = new ProductRelationshipType(
            Name = 'Workspace Bundle Component',
            AssociatedProductRoleCat = 'BundleComponent',
            MainProductRoleCat = 'Bundle'
        );
        insert relType;
        QuoteLineRelationship rel = new QuoteLineRelationship(
            MainQuoteLineId = mainId,
            AssociatedQuoteLineId = associatedId,
            ProductRelationshipTypeId = relType.Id,
            AssociatedQuoteLinePricing = 'NotIncludedInBundlePrice'
        );
        insert rel;
        return rel;
    }

    private static QuoteLineItem insertBundleQuoteLine(Id quoteId) {
        Product2 bundle = new Product2(
            Name = 'Workspace Bundle',
            IsActive = true,
            Type = 'Bundle',
            ConfigureDuringSale = 'Allowed'
        );
        insert bundle;
        PricebookEntry entry = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(),
            Product2Id = bundle.Id,
            UnitPrice = 40,
            IsActive = true
        );
        insert entry;
        QuoteLineItem line = new QuoteLineItem(
            QuoteId = quoteId,
            PricebookEntryId = entry.Id,
            Product2Id = bundle.Id,
            Quantity = 1,
            UnitPrice = 40,
            StartDate = Date.today(),
            EndDate = Date.today().addDays(30)
        );
        insert line;
        return line;
    }

    private static QuoteLineItem insertQuoteLine(Id quoteId, Id groupId) {
        Product2 product = new Product2(Name = 'Workspace Product', IsActive = true);
        insert product;
        PricebookEntry entry = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(),
            Product2Id = product.Id,
            UnitPrice = 25,
            IsActive = true
        );
        insert entry;
        QuoteLineItem line = new QuoteLineItem(
            QuoteId = quoteId,
            PricebookEntryId = entry.Id,
            Product2Id = product.Id,
            Quantity = 3,
            UnitPrice = 25,
            Discount = 10,
            StartDate = Date.today(),
            EndDate = Date.today().addDays(30),
            QuoteLineGroupId = groupId
        );
        insert line;
        return line;
    }
}