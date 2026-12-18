/**
 * Quote workspace for quote line groups and the records linked to each group.
 */
public with sharing class QuoteGroupWorkspaceController {
    private static final String GROUP_TYPE = 'CPQQuoteGroup';
    private static final Integer NAME_LIMIT = 255;

    /**
     * Loads the quote account, its linked records, quote line groups, and quote lines.
     * @param quoteId Quote record the workspace is opened on
     * @return Workspace payload for the component
     */
    @AuraEnabled
    public static Workspace getWorkspace(Id quoteId) {
        try {
            return loadWorkspace(quoteId);
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Creates one quote line group per name and links each group to the same linked records.
     * @param quoteId Quote that owns the new groups
     * @param names Group names, one entry per group. Blank entries are skipped.
     * @param linkedRecordIds Linked records to link to every new group. May be empty.
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace createGroups(Id quoteId, List<String> names, List<Id> linkedRecordIds) {
        try {
            List<String> cleanedNames = groupNames(names);
            List<Id> uniqueLinkedRecordIds = uniqueLinkedRecordIds(linkedRecordIds);
            Quote quoteRecord = requireQuote(quoteId);
            assertLinkedRecordsBelong(resolveAccountId(quoteRecord), uniqueLinkedRecordIds);

            Integer sortOrder = nextSortOrder(quoteId);
            List<QuoteLineGroup> groups = new List<QuoteLineGroup>();
            for (String name : cleanedNames) {
                groups.add(new QuoteLineGroup(
                    Name = name,
                    QuoteId = quoteId,
                    Type = GROUP_TYPE,
                    SortOrder = sortOrder
                ));
                sortOrder++;
            }
            insertAsUser(groups);

            List<Group_Link__c> links = new List<Group_Link__c>();
            for (QuoteLineGroup groupRow : groups) {
                for (Id linkedRecordId : uniqueLinkedRecordIds) {
                    links.add(linkRecord(quoteId, groupRow.Id, linkedRecordId));
                }
            }
            insertAsUser(links);
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Replaces the records linked to one quote line group.
     * @param groupId Quote line group to update
     * @param linkedRecordIds Linked records that should remain linked. May be empty.
     * @return Refreshed workspace for the group's quote
     */
    @AuraEnabled
    public static Workspace saveGroupLinkedRecords(Id groupId, List<Id> linkedRecordIds) {
        try {
            if (groupId == null) {
                throw handled('A group is required.');
            }
            List<Id> uniqueLinkedRecordIds = uniqueLinkedRecordIds(linkedRecordIds);
            List<QuoteLineGroup> groups = [
                SELECT Id, QuoteId
                FROM QuoteLineGroup
                WHERE Id = :groupId
                WITH USER_MODE
                LIMIT 1
            ];
            if (groups.isEmpty()) {
                throw handled('That group is no longer on this quote.');
            }
            Quote quoteRecord = requireQuote(groups[0].QuoteId);
            assertLinkedRecordsBelong(resolveAccountId(quoteRecord), uniqueLinkedRecordIds);

            String groupKey = String.valueOf(groupId);
            List<Group_Link__c> existing = [
                SELECT Id, Linked_Record__c
                FROM Group_Link__c
                WHERE Quote_Line_Group_Id__c = :groupKey
                WITH USER_MODE
            ];
            Set<Id> desired = new Set<Id>(uniqueLinkedRecordIds);
            Set<Id> alreadyLinked = new Set<Id>();
            List<Group_Link__c> toDelete = new List<Group_Link__c>();
            for (Group_Link__c link : existing) {
                if (desired.contains(link.Linked_Record__c)) {
                    alreadyLinked.add(link.Linked_Record__c);
                } else {
                    toDelete.add(link);
                }
            }
            deleteAsUser(toDelete);

            List<Group_Link__c> toInsert = new List<Group_Link__c>();
            for (Id linkedRecordId : uniqueLinkedRecordIds) {
                if (!alreadyLinked.contains(linkedRecordId)) {
                    toInsert.add(linkRecord(groups[0].QuoteId, groupId, linkedRecordId));
                }
            }
            insertAsUser(toInsert);
            return loadWorkspace(groups[0].QuoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Puts quote lines created while Browse Catalogs was open onto the selected group.
     * @param quoteId Quote that owns the lines
     * @param groupId Group that should receive the new lines
     * @param existingLineIds Line Ids that were already on the quote before the catalog opened
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace assignNewLines(Id quoteId, Id groupId, List<Id> existingLineIds) {
        try {
            if (groupId == null) {
                throw handled('A group is required.');
            }
            requireQuote(quoteId);
            List<QuoteLineGroup> groups = [
                SELECT Id, QuoteId
                FROM QuoteLineGroup
                WHERE Id = :groupId AND QuoteId = :quoteId
                WITH USER_MODE
                LIMIT 1
            ];
            if (groups.isEmpty()) {
                throw handled('That group is no longer on this quote.');
            }
            Set<Id> existing = existingLineIds == null ? new Set<Id>() : new Set<Id>(existingLineIds);
            List<QuoteLineItem> toAssign = new List<QuoteLineItem>();
            for (QuoteLineItem line : [
                SELECT Id, QuoteLineGroupId
                FROM QuoteLineItem
                WHERE QuoteId = :quoteId
                WITH USER_MODE
            ]) {
                if (!existing.contains(line.Id) && line.QuoteLineGroupId != groupId) {
                    line.QuoteLineGroupId = groupId;
                    toAssign.add(line);
                }
            }
            updateAsUser(toAssign);
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Id of the Default Catalog from Product Discovery settings.
     * @return Catalog Id, or null when no default catalog is configured
     */
    @AuraEnabled
    public static Id getDefaultCatalogId() {
        try {
            return resolveCatalogId(readDefaultCatalogSetting());
        } catch (Exception ex) {
            return null;
        }
    }

    /**
     * Resolves a Product Discovery default-catalog setting value to a catalog Id.
     * @param settingValue Catalog Id or catalog name from prodDiscDefaultCatalogOrgValue
     * @return Matching catalog Id, or null
     */
    @TestVisible
    private static Id resolveCatalogId(String settingValue) {
        if (String.isBlank(settingValue)) {
            return null;
        }
        String trimmed = settingValue.trim();
        Id catalogId;
        try {
            catalogId = Id.valueOf(trimmed);
            if (catalogId.getSobjectType() == ProductCatalog.SObjectType) {
                List<ProductCatalog> byId = [
                    SELECT Id
                    FROM ProductCatalog
                    WHERE Id = :catalogId
                    WITH USER_MODE
                    LIMIT 1
                ];
                if (!byId.isEmpty()) {
                    return byId[0].Id;
                }
            }
        } catch (Exception ex) {
            // The setting stored a catalog name rather than an Id.
            catalogId = null;
        }
        List<ProductCatalog> byName = [
            SELECT Id
            FROM ProductCatalog
            WHERE Name = :trimmed
            WITH USER_MODE
            LIMIT 1
        ];
        return byName.isEmpty() ? null : byName[0].Id;
    }

    private static String readDefaultCatalogSetting() {
        String sessionId = currentSessionId();
        if (String.isBlank(sessionId)) {
            return null;
        }
        HttpRequest request = new HttpRequest();
        request.setEndpoint(URL.getOrgDomainUrl().toExternalForm() + '/services/Soap/m/68.0');
        request.setMethod('POST');
        request.setHeader('Content-Type', 'text/xml; charset=UTF-8');
        request.setHeader('SOAPAction', '""');
        request.setBody(
            '<?xml version="1.0" encoding="UTF-8"?>' +
            '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:met="http://soap.sforce.com/2006/04/metadata">' +
            '<soapenv:Header><met:SessionHeader><met:sessionId>' + sessionId + '</met:sessionId></met:SessionHeader></soapenv:Header>' +
            '<soapenv:Body><met:readMetadata><met:type>ProductDiscoverySettings</met:type>' +
            '<met:fullNames>ProductDiscovery</met:fullNames></met:readMetadata></soapenv:Body></soapenv:Envelope>'
        );
        HttpResponse response = new Http().send(request);
        if (response.getStatusCode() != 200) {
            return null;
        }
        Matcher matcher = Pattern.compile('prodDiscDefaultCatalogOrgValue>([^<]*)').matcher(response.getBody());
        return matcher.find() ? matcher.group(1) : null;
    }

    private static String currentSessionId() {
        String sessionId = UserInfo.getSessionId();
        if (String.isNotBlank(sessionId) || Test.isRunningTest()) {
            return sessionId;
        }
        return Page.RLM_SessionId.getContent().toString().trim();
    }

    /**
     * Deletes a quote line group and its lines through Place Sales Transaction.
     * @param groupId Quote line group to delete
     * @return Refreshed workspace for the group's quote
     */
    @AuraEnabled
    public static Workspace deleteGroup(Id groupId) {
        try {
            if (groupId == null) {
                throw handled('A group is required.');
            }
            List<QuoteLineGroup> groups = [
                SELECT Id, QuoteId
                FROM QuoteLineGroup
                WHERE Id = :groupId
                WITH USER_MODE
                LIMIT 1
            ];
            if (groups.isEmpty()) {
                throw handled('That group is no longer on this quote.');
            }
            Id quoteId = groups[0].QuoteId;
            deleteGroupThroughSalesTransaction(quoteId, groupId);
            deleteAsUser([
                SELECT Id
                FROM Group_Link__c
                WHERE Quote_Line_Group_Id__c = :String.valueOf(groupId)
                WITH USER_MODE
            ]);
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    private static void deleteGroupThroughSalesTransaction(Id quoteId, Id groupId) {
        RevSalesTrxn.RecordResource quoteRecord = new RevSalesTrxn.RecordResource(
            Quote.SObjectType,
            'PATCH',
            quoteId
        );
        RevSalesTrxn.RecordResource groupRecord = new RevSalesTrxn.RecordResource(
            QuoteLineGroup.SObjectType,
            'DELETE',
            groupId
        );
        groupRecord.groupAction = 'DeleteGroup';
        List<RevSalesTrxn.RecordWithReferenceRequest> records = new List<RevSalesTrxn.RecordWithReferenceRequest>{
            new RevSalesTrxn.RecordWithReferenceRequest('refQuote', quoteRecord)
        };
        Integer lineIndex = 0;
        for (QuoteLineItem line : [
            SELECT Id
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND QuoteLineGroupId = :groupId
            WITH USER_MODE
        ]) {
            records.add(new RevSalesTrxn.RecordWithReferenceRequest(
                'refLine' + lineIndex,
                new RevSalesTrxn.RecordResource(QuoteLineItem.SObjectType, 'DELETE', line.Id)
            ));
            lineIndex++;
        }
        records.add(new RevSalesTrxn.RecordWithReferenceRequest('refGroup', groupRecord));
        RevSalesTrxn.GraphRequest graph = new RevSalesTrxn.GraphRequest('deleteGroup', records);
        RevSalesTrxn.PlaceSalesTransactionResponse response = RevSalesTrxn.PlaceSalesTransactionExecutor.execute(
            graph,
            RevSalesTrxn.PricingPreferenceEnum.Skip,
            RevSalesTrxn.ConfigurationExecutionEnum.Skip,
            new RevSalesTrxn.ConfigurationOptionsInput(),
            null
        );
        if (response == null || !response.isSuccess) {
            String detail = response != null && response.errorResponse != null
                ? String.valueOf(response.errorResponse)
                : 'Delete group failed';
            throw handled(detail);
        }
    }

    /**
     * Saves edited quote lines and reprices them through Place Sales Transaction.
     * @param quoteId Quote that owns the lines
     * @param linesJson JSON array of dirty lines. Each object includes id and only the fields that changed.
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace updateLines(Id quoteId, String linesJson) {
        try {
            requireQuote(quoteId);
            List<LineEdit> edits = parseLineEdits(linesJson);
            if (edits.isEmpty()) {
                return loadWorkspace(quoteId);
            }
            Map<Id, QuoteLineItem> linesById = linesForEdits(quoteId, edits);
            List<RevSalesTrxn.RecordWithReferenceRequest> records = new List<RevSalesTrxn.RecordWithReferenceRequest>{
                quotePatch(quoteId)
            };
            Integer lineIndex = 0;
            for (LineEdit edit : edits) {
                if (!linesById.containsKey(edit.lineId)) {
                    throw handled('That line is not on this quote.');
                }
                RevSalesTrxn.RecordResource lineRecord = new RevSalesTrxn.RecordResource(
                    QuoteLineItem.SObjectType,
                    'PATCH',
                    edit.lineId
                );
                lineRecord.fieldValues = fieldValuesForEdit(edit, linesById.get(edit.lineId));
                records.add(new RevSalesTrxn.RecordWithReferenceRequest('refLine' + lineIndex, lineRecord));
                lineIndex++;
            }
            placeWithPricing('updateLines', records);
            return loadWorkspace(quoteId);
        } catch (JSONException ex) {
            throw handled('The line edits could not be read.');
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Reprices the quote through Place Sales Transaction without changing line fields.
     * @param quoteId Quote to reprice
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace recalc(Id quoteId) {
        try {
            requireQuote(quoteId);
            placeWithPricing(
                'recalc',
                new List<RevSalesTrxn.RecordWithReferenceRequest>{ quotePatch(quoteId) }
            );
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Builds the Product Configurator launch for an existing bundle root line.
     * @param quoteId Quote that owns the line
     * @param lineId Bundle root quote line
     * @return JSON {flowApiName, configuratorContext}
     */
    @AuraEnabled
    public static String getReconfigureLaunch(Id quoteId, Id lineId) {
        try {
            requireQuote(quoteId);
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            RLM_ConfiguratorLaunchService.Launch launch = RLM_ConfiguratorLaunchService.buildReconfigureLaunch(header, lineId);
            return JSON.serialize(new Map<String, Object>{
                'flowApiName' => launch.flowApiName,
                'configuratorContext' => launch.configuratorContext
            });
        } catch (RLM_ConfiguratorLaunchService.LaunchException ex) {
            throw handled(ex.getMessage());
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Saves the configurator's result for an existing bundle: updates kept lines, adds new components,
     * removes dropped ones, and reprices, all in one Place Sales Transaction.
     * @param quoteId Quote that owns the bundle
     * @param lineId Bundle root quote line
     * @param transactionContextJson Configurator save payload (detail.transactionContext)
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace commitReconfigured(Id quoteId, Id lineId, String transactionContextJson) {
        try {
            requireQuote(quoteId);
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            Object parsed = JSON.deserializeUntyped(transactionContextJson);
            if (!(parsed instanceof Map<String, Object>)) {
                throw handled('The configuration could not be read.');
            }
            System.debug(LoggingLevel.INFO, 'QuoteGroupWorkspace.commitReconfigured context = ' + transactionContextJson);
            RLM_SalesTransactionGraphBuilder.Built built = RLM_SalesTransactionGraphBuilder.forReconfiguredTree(
                header,
                (Map<String, Object>) parsed,
                lineId
            );
            if (built.lineCount > 0) {
                RLM_PlaceSalesTransaction.Result res = RLM_PlaceSalesTransaction.commitConfigured(built.graphName, built.records);
                if (!res.isSuccess) {
                    throw handled(res.errorMessage);
                }
            }
            return loadWorkspace(quoteId);
        } catch (RLM_SalesTransactionGraphBuilder.GraphException ex) {
            throw handled(ex.getMessage());
        } catch (JSONException ex) {
            throw handled('The configuration could not be read.');
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Deletes a parent or standalone quote line, with any configured components and their
     * relationships, in one Place Sales Transaction, then reprices.
     * @param quoteId Quote that owns the line
     * @param lineId Parent or standalone quote line
     * @return Refreshed workspace
     */
    @AuraEnabled
    public static Workspace deleteLine(Id quoteId, Id lineId) {
        try {
            requireQuote(quoteId);
            if (lineId == null) {
                throw handled('A line is required.');
            }
            RLM_SalesTransactionHeader header = RLM_SalesTransactionHeader.load(quoteId);
            if (header.isEditable == false) {
                throw handled(String.isNotBlank(header.notEditableReason) ? header.notEditableReason : 'This quote cannot be edited.');
            }
            Integer onQuote = [SELECT COUNT() FROM QuoteLineItem WHERE Id = :lineId AND QuoteId = :quoteId WITH USER_MODE];
            if (onQuote == 0) {
                throw handled('That line is not on this quote.');
            }
            Integer asComponent = [
                SELECT COUNT() FROM QuoteLineRelationship WHERE AssociatedQuoteLineId = :lineId WITH USER_MODE
            ];
            if (asComponent > 0) {
                throw handled('Delete is only available for parent and standalone lines.');
            }
            placeWithPricing('deleteLine', deleteLineRecords(quoteId, lineId));
            return loadWorkspace(quoteId);
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        } catch (QueryException ex) {
            throw handled(ex.getMessage());
        }
    }

    /** Header PATCH, relationship DELETEs, then line DELETEs deepest first with the root last. */
    @TestVisible
    private static List<RevSalesTrxn.RecordWithReferenceRequest> deleteLineRecords(Id quoteId, Id rootLineId) {
        Map<Id, Integer> depthByLine = new Map<Id, Integer>{ rootLineId => 0 };
        Set<Id> frontier = new Set<Id>{ rootLineId };
        for (Integer depth = 1; depth <= 5 && !frontier.isEmpty(); depth++) {
            Set<Id> next = new Set<Id>();
            for (QuoteLineRelationship rel : [
                SELECT AssociatedQuoteLineId
                FROM QuoteLineRelationship
                WHERE MainQuoteLineId IN :frontier
                WITH USER_MODE
            ]) {
                Id child = rel.AssociatedQuoteLineId;
                if (child != null && !depthByLine.containsKey(child)) {
                    depthByLine.put(child, depth);
                    next.add(child);
                }
            }
            frontier = next;
        }
        Set<Id> lineIds = depthByLine.keySet();
        List<RevSalesTrxn.RecordWithReferenceRequest> records = new List<RevSalesTrxn.RecordWithReferenceRequest>{
            quotePatch(quoteId)
        };
        Integer idx = 0;
        for (QuoteLineRelationship rel : [
            SELECT Id
            FROM QuoteLineRelationship
            WHERE MainQuoteLineId IN :lineIds OR AssociatedQuoteLineId IN :lineIds
            WITH USER_MODE
        ]) {
            records.add(new RevSalesTrxn.RecordWithReferenceRequest(
                'refDelRel' + idx,
                new RevSalesTrxn.RecordResource(QuoteLineRelationship.SObjectType, 'DELETE', rel.Id)
            ));
            idx++;
        }
        for (Integer depth = 5; depth >= 0; depth--) {
            for (Id lid : lineIds) {
                if (depthByLine.get(lid) == depth) {
                    records.add(new RevSalesTrxn.RecordWithReferenceRequest(
                        'refDelLine' + idx,
                        new RevSalesTrxn.RecordResource(QuoteLineItem.SObjectType, 'DELETE', lid)
                    ));
                    idx++;
                }
            }
        }
        return records;
    }

    private static Workspace loadWorkspace(Id quoteId) {
        Quote quoteRecord = requireQuote(quoteId);
        Id accountId = resolveAccountId(quoteRecord);

        Workspace workspace = new Workspace();
        workspace.quoteId = quoteRecord.Id;
        workspace.accountId = accountId;
        workspace.accountName = accountName(quoteRecord, accountId);
        workspace.hasAccount = accountId != null;
        workspace.linkedRecords = linkedRecordsForAccount(accountId);
        workspace.groups = groupsForQuote(quoteId, accountId);
        workspace.lines = linesForQuote(quoteId);
        return workspace;
    }

    private static Quote requireQuote(Id quoteId) {
        if (quoteId == null) {
            throw handled('A quote is required.');
        }
        List<Quote> quotes = [
            SELECT Id,
                QuoteAccountId,
                QuoteAccount.Name,
                AccountId,
                Account.Name,
                Opportunity.AccountId,
                Opportunity.Account.Name
            FROM Quote
            WHERE Id = :quoteId
            WITH USER_MODE
            LIMIT 1
        ];
        if (quotes.isEmpty()) {
            throw handled('Quote not found.');
        }
        return quotes[0];
    }

    private static Id resolveAccountId(Quote quoteRecord) {
        if (quoteRecord.AccountId != null) {
            return quoteRecord.AccountId;
        }
        if (quoteRecord.QuoteAccountId != null) {
            return quoteRecord.QuoteAccountId;
        }
        return null;
    }

    private static String accountName(Quote quoteRecord, Id accountId) {
        if (accountId == null) {
            return null;
        }
        if (quoteRecord.AccountId == accountId && quoteRecord.Account != null) {
            return quoteRecord.Account.Name;
        }
        if (quoteRecord.QuoteAccountId == accountId && quoteRecord.QuoteAccount != null) {
            return quoteRecord.QuoteAccount.Name;
        }
        return null;
    }

    private static List<LinkedRecordOption> linkedRecordsForAccount(Id accountId) {
        List<LinkedRecordOption> options = new List<LinkedRecordOption>();
        if (accountId == null) {
            return options;
        }
        for (Linked_Record__c linkedRecord : [
            SELECT Id, Name
            FROM Linked_Record__c
            WHERE Account__c = :accountId
            WITH USER_MODE
            ORDER BY Name
        ]) {
            options.add(linkedRecordOption(linkedRecord.Id, linkedRecord.Name));
        }
        return options;
    }

    private static List<GroupRow> groupsForQuote(Id quoteId, Id accountId) {
        List<QuoteLineGroup> groups = [
            SELECT Id, Name, SortOrder
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId
            WITH USER_MODE
            ORDER BY SortOrder, Name
        ];
        Map<Id, Integer> lineCounts = lineCounts(quoteId);
        Map<Id, List<LinkedRecordOption>> linkedRecordsByGroup = linkedRecordsByGroup(quoteId, groups, accountId);

        List<GroupRow> rows = new List<GroupRow>();
        for (QuoteLineGroup groupRow : groups) {
            GroupRow row = new GroupRow();
            row.id = groupRow.Id;
            row.name = groupRow.Name;
            row.sortOrder = groupRow.SortOrder;
            row.lineCount = lineCounts.containsKey(groupRow.Id) ? lineCounts.get(groupRow.Id) : 0;
            row.linkedRecords = linkedRecordsByGroup.containsKey(groupRow.Id)
                ? linkedRecordsByGroup.get(groupRow.Id)
                : new List<LinkedRecordOption>();
            rows.add(row);
        }
        return rows;
    }

    private static Map<Id, Integer> lineCounts(Id quoteId) {
        Map<Id, Integer> counts = new Map<Id, Integer>();
        for (AggregateResult result : [
            SELECT QuoteLineGroupId groupId, COUNT(Id) lineCount
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
            WITH USER_MODE
            GROUP BY QuoteLineGroupId
        ]) {
            Id groupId = (Id) result.get('groupId');
            if (groupId != null) {
                counts.put(groupId, (Integer) result.get('lineCount'));
            }
        }
        return counts;
    }

    private static Map<Id, List<LinkedRecordOption>> linkedRecordsByGroup(
        Id quoteId,
        List<QuoteLineGroup> groups,
        Id accountId
    ) {
        Map<Id, List<LinkedRecordOption>> linkedRecordsByGroup = new Map<Id, List<LinkedRecordOption>>();
        String quoteKey = String.valueOf(quoteId);
        Set<String> liveGroupIds = new Set<String>();
        for (QuoteLineGroup groupRow : groups) {
            liveGroupIds.add(String.valueOf(groupRow.Id));
        }
        List<Group_Link__c> orphans = new List<Group_Link__c>();
        for (Group_Link__c link : [
            SELECT Id, Quote_Line_Group_Id__c, Linked_Record__c, Linked_Record__r.Name, Linked_Record__r.Account__c
            FROM Group_Link__c
            WHERE Quote_Id__c = :quoteKey
            WITH USER_MODE
            ORDER BY Linked_Record__r.Name
        ]) {
            if (!liveGroupIds.contains(link.Quote_Line_Group_Id__c)) {
                orphans.add(link);
                continue;
            }
            if (link.Linked_Record__r == null || link.Linked_Record__r.Account__c != accountId) {
                continue;
            }
            Id groupId = Id.valueOf(link.Quote_Line_Group_Id__c);
            if (!linkedRecordsByGroup.containsKey(groupId)) {
                linkedRecordsByGroup.put(groupId, new List<LinkedRecordOption>());
            }
            linkedRecordsByGroup.get(groupId).add(linkedRecordOption(link.Linked_Record__c, link.Linked_Record__r.Name));
        }
        deleteAsUser(orphans);
        return linkedRecordsByGroup;
    }

    private static Group_Link__c linkRecord(Id quoteId, Id groupId, Id linkedRecordId) {
        return new Group_Link__c(
            Quote_Id__c = String.valueOf(quoteId),
            Quote_Line_Group_Id__c = String.valueOf(groupId),
            Linked_Record__c = linkedRecordId,
            Link_Key__c = String.valueOf(groupId) + '-' + String.valueOf(linkedRecordId)
        );
    }

    private static List<LineRow> linesForQuote(Id quoteId) {
        List<LineRow> rows = new List<LineRow>();
        Set<Id> componentLineIds = new Set<Id>();
        Map<Id, List<Id>> childIdsByMain = new Map<Id, List<Id>>();
        for (QuoteLineRelationship rel : [
            SELECT MainQuoteLineId, AssociatedQuoteLineId
            FROM QuoteLineRelationship
            WHERE MainQuoteLine.QuoteId = :quoteId
            WITH USER_MODE
        ]) {
            componentLineIds.add(rel.AssociatedQuoteLineId);
            if (!childIdsByMain.containsKey(rel.MainQuoteLineId)) {
                childIdsByMain.put(rel.MainQuoteLineId, new List<Id>());
            }
            childIdsByMain.get(rel.MainQuoteLineId).add(rel.AssociatedQuoteLineId);
        }
        for (QuoteLineItem line : [
            SELECT Id,
                QuoteLineGroupId,
                Quantity,
                StartDate,
                EndDate,
                ListPrice,
                UnitPrice,
                Discount,
                NetUnitPrice,
                NetTotalPrice,
                CurrencyIsoCode,
                Product2.Name,
                Product2.Type,
                Product2.ConfigureDuringSale
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId
            WITH USER_MODE
            ORDER BY Product2.Name, Id
        ]) {
            LineRow row = new LineRow();
            row.id = line.Id;
            row.groupId = line.QuoteLineGroupId;
            row.productName = line.Product2 == null ? null : line.Product2.Name;
            row.quantity = line.Quantity;
            row.startDate = line.StartDate;
            row.endDate = line.EndDate;
            row.listPrice = line.ListPrice;
            row.salesPrice = line.UnitPrice;
            row.discount = line.Discount;
            row.netUnitPrice = line.NetUnitPrice;
            row.netTotalPrice = line.NetTotalPrice;
            row.currencyCode = line.CurrencyIsoCode;
            row.isComponent = componentLineIds.contains(line.Id);
            row.isConfigurable =
                !row.isComponent &&
                line.Product2 != null &&
                line.Product2.Type == 'Bundle' &&
                line.Product2.ConfigureDuringSale == 'Allowed';
            rows.add(row);
        }
        return bundleOrdered(rows, componentLineIds, childIdsByMain);
    }

    /** Keeps the name order for top-level lines and places each bundle's components right under it. */
    private static List<LineRow> bundleOrdered(List<LineRow> rows, Set<Id> componentLineIds, Map<Id, List<Id>> childIdsByMain) {
        if (childIdsByMain.isEmpty()) {
            return rows;
        }
        Map<Id, LineRow> rowById = new Map<Id, LineRow>();
        Map<Id, Integer> positionById = new Map<Id, Integer>();
        for (Integer i = 0; i < rows.size(); i++) {
            rowById.put(rows[i].id, rows[i]);
            positionById.put(rows[i].id, i);
        }
        List<LineRow> ordered = new List<LineRow>();
        Set<Id> placed = new Set<Id>();
        for (LineRow row : rows) {
            if (!componentLineIds.contains(row.id)) {
                appendWithChildren(row, rowById, positionById, childIdsByMain, ordered, placed, 0);
            }
        }
        for (LineRow row : rows) {
            if (!placed.contains(row.id)) {
                ordered.add(row);
            }
        }
        return ordered;
    }

    private static void appendWithChildren(
        LineRow row,
        Map<Id, LineRow> rowById,
        Map<Id, Integer> positionById,
        Map<Id, List<Id>> childIdsByMain,
        List<LineRow> ordered,
        Set<Id> placed,
        Integer depth
    ) {
        if (row == null || placed.contains(row.id) || depth > 5) {
            return;
        }
        ordered.add(row);
        placed.add(row.id);
        List<Id> children = childIdsByMain.get(row.id);
        if (children == null) {
            return;
        }
        // Children follow the same name order as the full list.
        List<Integer> childPositions = new List<Integer>();
        for (Id childId : children) {
            if (positionById.containsKey(childId)) {
                childPositions.add(positionById.get(childId));
            }
        }
        childPositions.sort();
        for (Integer pos : childPositions) {
            for (Id childId : children) {
                if (positionById.get(childId) == pos) {
                    appendWithChildren(rowById.get(childId), rowById, positionById, childIdsByMain, ordered, placed, depth + 1);
                }
            }
        }
    }

    private static List<String> groupNames(List<String> names) {
        if (names == null) {
            throw handled('Enter at least one group name.');
        }
        List<String> cleaned = new List<String>();
        for (String name : names) {
            if (String.isBlank(name)) {
                continue;
            }
            String trimmed = name.trim();
            cleaned.add(trimmed.length() > NAME_LIMIT ? trimmed.substring(0, NAME_LIMIT) : trimmed);
        }
        if (cleaned.isEmpty()) {
            throw handled('Enter at least one group name.');
        }
        return cleaned;
    }

    private static List<Id> uniqueLinkedRecordIds(List<Id> linkedRecordIds) {
        List<Id> unique = new List<Id>();
        Set<Id> seen = new Set<Id>();
        if (linkedRecordIds == null) {
            return unique;
        }
        for (Id linkedRecordId : linkedRecordIds) {
            if (linkedRecordId == null) {
                continue;
            }
            if (!seen.add(linkedRecordId)) {
                throw handled('Each linked record can be linked to a group only once.');
            }
            unique.add(linkedRecordId);
        }
        return unique;
    }

    private static void assertLinkedRecordsBelong(Id accountId, List<Id> linkedRecordIds) {
        if (linkedRecordIds.isEmpty()) {
            return;
        }
        if (accountId == null) {
            throw handled('Assign an account to this quote before linking records.');
        }
        Set<Id> requested = new Set<Id>(linkedRecordIds);
        Integer allowed = [
            SELECT COUNT()
            FROM Linked_Record__c
            WHERE Id IN :requested AND Account__c = :accountId
            WITH USER_MODE
        ];
        if (allowed != requested.size()) {
            throw handled('Choose linked records that belong to the quote account.');
        }
    }

    private static Integer nextSortOrder(Id quoteId) {
        Integer nextOrder = 1;
        for (AggregateResult result : [
            SELECT MAX(SortOrder) maxSort
            FROM QuoteLineGroup
            WHERE QuoteId = :quoteId
            WITH USER_MODE
        ]) {
            if (result.get('maxSort') != null) {
                nextOrder = Integer.valueOf(String.valueOf(result.get('maxSort'))) + 1;
            }
        }
        return nextOrder;
    }

    private static void insertAsUser(List<SObject> records) {
        if (records.isEmpty()) {
            return;
        }
        Database.insert(records, AccessLevel.USER_MODE);
    }

    private static void updateAsUser(List<SObject> records) {
        if (records.isEmpty()) {
            return;
        }
        Database.update(records, AccessLevel.USER_MODE);
    }

    private static void deleteAsUser(List<SObject> records) {
        if (records.isEmpty()) {
            return;
        }
        Database.delete(records, AccessLevel.USER_MODE);
    }

    private static LinkedRecordOption linkedRecordOption(Id recordId, String name) {
        LinkedRecordOption option = new LinkedRecordOption();
        option.id = recordId;
        option.name = name;
        return option;
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }

    /**
     * Workspace payload returned to the quote page component.
     */
    public class Workspace {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public Boolean hasAccount;
        @AuraEnabled public List<GroupRow> groups;
        @AuraEnabled public List<LinkedRecordOption> linkedRecords;
        @AuraEnabled public List<LineRow> lines;
    }

    /**
     * One quote line group and the records linked to it.
     */
    public class GroupRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Integer sortOrder;
        @AuraEnabled public Integer lineCount;
        @AuraEnabled public List<LinkedRecordOption> linkedRecords;
    }

    /**
     * Linked record available for the quote account or already linked to a group.
     */
    public class LinkedRecordOption {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
    }

    /**
     * Quote line columns for the selected group.
     */
    public class LineRow {
        @AuraEnabled public Id id;
        @AuraEnabled public Id groupId;
        @AuraEnabled public String productName;
        @AuraEnabled public Decimal quantity;
        @AuraEnabled public Date startDate;
        @AuraEnabled public Date endDate;
        @AuraEnabled public Decimal listPrice;
        @AuraEnabled public Decimal salesPrice;
        @AuraEnabled public Decimal discount;
        @AuraEnabled public Decimal netUnitPrice;
        @AuraEnabled public Decimal netTotalPrice;
        @AuraEnabled public String currencyCode;
        @AuraEnabled public Boolean isConfigurable;
        @AuraEnabled public Boolean isComponent;
    }

    private class LineEdit {
        public Id lineId;
        public Boolean hasStartDate = false;
        public Date startDate;
        public Boolean hasEndDate = false;
        public Date endDate;
        public Boolean hasQuantity = false;
        public Decimal quantity;
        public Boolean hasSalesPrice = false;
        public Decimal salesPrice;
        public Boolean hasDiscount = false;
        public Decimal discount;
    }

    private static List<LineEdit> parseLineEdits(String linesJson) {
        if (String.isBlank(linesJson)) {
            throw handled('Line edits are required.');
        }
        Object raw = JSON.deserializeUntyped(linesJson);
        if (!(raw instanceof List<Object>)) {
            throw handled('The line edits could not be read.');
        }
        List<LineEdit> edits = new List<LineEdit>();
        Set<Id> seen = new Set<Id>();
        for (Object item : (List<Object>) raw) {
            if (!(item instanceof Map<String, Object>)) {
                throw handled('The line edits could not be read.');
            }
            LineEdit edit = lineEdit((Map<String, Object>) item);
            if (edit == null) {
                continue;
            }
            if (!seen.add(edit.lineId)) {
                throw handled('Each line can be edited only once.');
            }
            edits.add(edit);
        }
        return edits;
    }

    private static LineEdit lineEdit(Map<String, Object> raw) {
        if (raw.get('id') == null) {
            throw handled('Each line edit needs a line.');
        }
        LineEdit edit = new LineEdit();
        try {
            edit.lineId = Id.valueOf(String.valueOf(raw.get('id')));
        } catch (StringException ex) {
            throw handled('Each line edit needs a line.');
        }
        if (raw.containsKey('startDate')) {
            edit.hasStartDate = true;
            edit.startDate = parseDate(raw.get('startDate'), 'Start date');
        }
        if (raw.containsKey('endDate')) {
            edit.hasEndDate = true;
            edit.endDate = parseDate(raw.get('endDate'), 'End date');
        }
        if (raw.containsKey('quantity')) {
            edit.hasQuantity = true;
            edit.quantity = parseQuantity(raw.get('quantity'));
        }
        if (raw.containsKey('salesPrice')) {
            edit.hasSalesPrice = true;
            edit.salesPrice = parseSalesPrice(raw.get('salesPrice'));
        }
        if (raw.containsKey('discount')) {
            edit.hasDiscount = true;
            edit.discount = parseDiscount(raw.get('discount'));
        }
        if (!edit.hasStartDate && !edit.hasEndDate && !edit.hasQuantity && !edit.hasSalesPrice && !edit.hasDiscount) {
            return null;
        }
        return edit;
    }

    private static Date parseDate(Object value, String label) {
        if (value == null || String.isBlank(String.valueOf(value))) {
            throw handled(label + ' is required.');
        }
        try {
            return Date.valueOf(String.valueOf(value));
        } catch (TypeException ex) {
            throw handled(label + ' is required.');
        }
    }

    private static Decimal parseQuantity(Object value) {
        Decimal quantity = parseDecimal(value, 'Quantity must be greater than zero.');
        if (quantity <= 0) {
            throw handled('Quantity must be greater than zero.');
        }
        return quantity;
    }

    private static Decimal parseSalesPrice(Object value) {
        Decimal salesPrice = parseDecimal(value, 'Sales price is required.');
        if (salesPrice < 0) {
            throw handled('Sales price cannot be negative.');
        }
        return salesPrice;
    }

    private static Decimal parseDiscount(Object value) {
        Decimal discount = parseDecimal(value, 'Discount must be between 0 and 100.');
        assertDiscountRange(discount);
        return discount;
    }

    private static Decimal parseDecimal(Object value, String message) {
        if (value == null || String.isBlank(String.valueOf(value))) {
            throw handled(message);
        }
        try {
            return Decimal.valueOf(String.valueOf(value));
        } catch (TypeException ex) {
            throw handled(message);
        }
    }

    private static void assertDiscountRange(Decimal discount) {
        if (discount < 0 || discount > 100) {
            throw handled('Discount must be between 0 and 100.');
        }
    }

    private static Map<Id, QuoteLineItem> linesForEdits(Id quoteId, List<LineEdit> edits) {
        Set<Id> lineIds = new Set<Id>();
        for (LineEdit edit : edits) {
            lineIds.add(edit.lineId);
        }
        return new Map<Id, QuoteLineItem>([
            SELECT Id, ListPrice
            FROM QuoteLineItem
            WHERE QuoteId = :quoteId AND Id IN :lineIds
            WITH USER_MODE
        ]);
    }

    private static Map<String, Object> fieldValuesForEdit(LineEdit edit, QuoteLineItem current) {
        Map<String, Object> fields = new Map<String, Object>();
        if (edit.hasStartDate) {
            fields.put('StartDate', String.valueOf(edit.startDate));
        }
        if (edit.hasEndDate) {
            fields.put('EndDate', String.valueOf(edit.endDate));
        }
        if (edit.hasQuantity) {
            fields.put('Quantity', edit.quantity);
        }
        Decimal listPrice = current.ListPrice;
        if (edit.hasSalesPrice && !edit.hasDiscount) {
            fields.put('UnitPrice', edit.salesPrice);
            if (listPrice != null && listPrice > 0) {
                Decimal derived = ((listPrice - edit.salesPrice) / listPrice * 100).setScale(2, RoundingMode.HALF_UP);
                assertDiscountRange(derived);
                fields.put('Discount', derived);
            }
        }
        if (edit.hasDiscount) {
            fields.put('Discount', edit.discount);
            if (listPrice != null) {
                fields.put('UnitPrice', (listPrice * (1 - edit.discount / 100)).setScale(2, RoundingMode.HALF_UP));
            }
        }
        return fields;
    }

    private static RevSalesTrxn.RecordWithReferenceRequest quotePatch(Id quoteId) {
        RevSalesTrxn.RecordResource quoteRecord = new RevSalesTrxn.RecordResource(
            Quote.SObjectType,
            'PATCH',
            quoteId
        );
        quoteRecord.fieldValues = new Map<String, Object>();
        return new RevSalesTrxn.RecordWithReferenceRequest('refQuote', quoteRecord);
    }

    private static void placeWithPricing(String graphName, List<RevSalesTrxn.RecordWithReferenceRequest> records) {
        RevSalesTrxn.PlaceSalesTransactionResponse response = RevSalesTrxn.PlaceSalesTransactionExecutor.execute(
            new RevSalesTrxn.GraphRequest(graphName, records),
            RevSalesTrxn.PricingPreferenceEnum.Force,
            RevSalesTrxn.ConfigurationExecutionEnum.Skip,
            new RevSalesTrxn.ConfigurationOptionsInput(),
            null
        );
        if (response == null || !response.isSuccess) {
            String detail = response != null && response.errorResponse != null
                ? String.valueOf(response.errorResponse)
                : 'Pricing failed';
            throw handled(detail);
        }
    }
}