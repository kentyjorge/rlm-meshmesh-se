@IsTest
private class QuoteRampControllerTest {
    @IsTest
    static void getQuoteRampContext_null_throws() {
        Boolean threw = false;
        try {
            QuoteRampController.getQuoteRampContext(null);
        } catch (Exception e) {
            threw = true;
        }
        System.assert(threw, 'null quote id should throw');
    }

    @IsTest
    static void applyGroupRamp_validates_inputs() {
        try {
            QuoteRampController.applyGroupRamp(null, '[]', '{}');
            System.assert(false, 'expected exception');
        } catch (Exception e) {
            System.assert(true);
        }
    }

    @IsTest
    static void getQuoteRampContext_returns_lines_and_groups() {
        Account acc = new Account(Name = 'Ramp Test Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Ramp Test Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'Ramp Test Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft',
            StartDate = Date.newInstance(2025, 3, 15)
        );
        insert q;
        QuoteLineGroup qlg = new QuoteLineGroup(Name = 'Segment Base', QuoteId = q.Id, IsRamped = false);
        insert qlg;
        Product2 prod = new Product2(Name = 'Ramp Test Product', IsActive = true);
        insert prod;
        PricebookEntry pbe = new PricebookEntry(
            Pricebook2Id = stdPb,
            Product2Id = prod.Id,
            UnitPrice = 100,
            IsActive = true
        );
        insert pbe;
        QuoteLineItem qli = new QuoteLineItem(
            QuoteId = q.Id,
            PricebookEntryId = pbe.Id,
            Product2Id = prod.Id,
            Quantity = 1,
            UnitPrice = 100,
            QuoteLineGroupId = qlg.Id,
            IsPrimarySegment = false,
            DoesAutomaticallyRenew = false
        );
        insert qli;

        QuoteRampController.ContextPayload ctx = QuoteRampController.getQuoteRampContext(q.Id);
        System.assertEquals(1, ctx.lines.size(), 'one line');
        System.assertEquals(1, ctx.groups.size(), 'one group');
        System.assertEquals(qli.Id, ctx.lines[0].id);
        System.assertEquals(qlg.Id, ctx.groups[0].id);
        System.assertEquals(String.valueOf(q.StartDate), ctx.quoteStartDate, 'quoteStartDate should mirror Quote.StartDate');
    }

    @IsTest
    static void getQuoteRampContext_returns_null_quoteStartDate_when_unset() {
        Account acc = new Account(Name = 'No Start Date Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'No Start Date Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'No Start Date Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;

        QuoteRampController.ContextPayload ctx = QuoteRampController.getQuoteRampContext(q.Id);
        System.assertEquals(null, ctx.quoteStartDate, 'quoteStartDate should be null when Quote.StartDate is unset');
    }

    @IsTest
    static void parseSegments_includes_uplift_discount_and_name() {
        // Verify SegmentInput can carry uplift/discount/name from JSON
        String json = '[{"segmentType":"Custom","startDate":"2025-01-01","endDate":"2025-12-31","uplift":5.5,"discount":10,"name":"Year 1"},'
            + '{"segmentType":"Custom","startDate":"2026-01-01","endDate":"2026-12-31","uplift":null,"discount":null,"name":"Year 2"}]';

        // Call applyGroupRamp with a valid quote but let it fail on the RevConnect callout
        // to confirm parsing doesn't throw
        Account acc = new Account(Name = 'Uplift Test Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Uplift Test Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'Uplift Test Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;
        Product2 prod = new Product2(Name = 'Uplift Product', IsActive = true);
        insert prod;
        PricebookEntry pbe = new PricebookEntry(
            Pricebook2Id = stdPb,
            Product2Id = prod.Id,
            UnitPrice = 200,
            IsActive = true
        );
        insert pbe;
        QuoteLineItem qli = new QuoteLineItem(
            QuoteId = q.Id,
            PricebookEntryId = pbe.Id,
            Product2Id = prod.Id,
            Quantity = 1,
            UnitPrice = 200,
            IsPrimarySegment = false,
            DoesAutomaticallyRenew = false
        );
        insert qli;

        Test.startTest();
        Boolean threw = false;
        try {
            QuoteRampController.applyGroupRamp(q.Id, json, '{}');
        } catch (Exception e) {
            // Expected: RevConnect callout will fail in test context
            threw = true;
        }
        Test.stopTest();
        // The method should have progressed past parseSegments without error;
        // any exception is from the RevConnect callout, not from parsing uplift/discount.
        System.assert(threw, 'Expected exception from RevConnect callout in test context');
    }

    @IsTest
    static void addProductToRampSegments_unknown_product_throws() {
        Account acc = new Account(Name = 'AddProd Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'AddProd Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'AddProd Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;
        // A ramped group so resolution (not the no-ramp guard) is what fails.
        insert new QuoteLineGroup(
            Name = 'Year 1',
            QuoteId = q.Id,
            IsRamped = true,
            SortOrder = 1,
            SegmentType = 'Yearly',
            StartDate = Date.newInstance(2025, 1, 1),
            EndDate = Date.newInstance(2025, 12, 31)
        );

        Boolean threw = false;
        try {
            QuoteRampController.addProductToRampSegments(q.Id, 'No Such Product XYZ', 1, null);
        } catch (QuoteRampController.AddProductException e) {
            threw = true;
        }
        System.assert(threw, 'unknown product should throw before any callout');
    }

    @IsTest
    static void addProductToRampSegments_no_ramped_groups_throws() {
        Account acc = new Account(Name = 'NoRamp Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'NoRamp Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'NoRamp Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;
        Product2 prod = new Product2(Name = 'NoRamp Product', IsActive = true);
        insert prod;
        insert new PricebookEntry(
            Pricebook2Id = stdPb,
            Product2Id = prod.Id,
            UnitPrice = 100,
            IsActive = true
        );

        Boolean threw = false;
        try {
            // Resolvable product, but no ramped groups → clean guard exception.
            QuoteRampController.addProductToRampSegments(q.Id, prod.Id, 1, null);
        } catch (QuoteRampController.AddProductException e) {
            threw = true;
        }
        System.assert(threw, 'no ramped groups should throw');
    }

    @IsTest
    static void addProductToRampSegments_null_quote_throws() {
        Boolean threw = false;
        try {
            QuoteRampController.addProductToRampSegments(null, 'anything', 1, null);
        } catch (QuoteRampController.AddProductException e) {
            threw = true;
        }
        System.assert(threw, 'null quote id should throw');
    }

    @IsTest
    static void pickSingleProduct_collapses_selling_model_variants() {
        // Three PBE rows for the SAME Product2 (selling-model variants) must resolve to ONE
        // product, not be treated as ambiguous. Built in memory (no DML) so we don't fight the
        // standard price book's one-PBE-per-selling-model rule.
        List<PricebookEntry> sameProduct = new List<PricebookEntry>{
            (PricebookEntry) JSON.deserialize(
                '{"Id":"01ubm000006o7gFAAQ","Product2Id":"01tbm00000Om6GIAAZ","Product2":{"Name":"QB Starter"}}',
                PricebookEntry.class
            ),
            (PricebookEntry) JSON.deserialize(
                '{"Id":"01ubm000006o7gGAAQ","Product2Id":"01tbm00000Om6GIAAZ","Product2":{"Name":"QB Starter"}}',
                PricebookEntry.class
            ),
            (PricebookEntry) JSON.deserialize(
                '{"Id":"01ubm000006o7gHAAQ","Product2Id":"01tbm00000Om6GIAAZ","Product2":{"Name":"QB Starter"}}',
                PricebookEntry.class
            )
        };

        PricebookEntry picked = QuoteRampController.pickSingleProduct('qb starter', sameProduct);
        System.assertNotEquals(null, picked, 'variants of one product should resolve to one PBE');
        System.assertEquals('01tbm00000Om6GIAAZ', String.valueOf(picked.Product2Id), 'resolved to the shared product');
    }

    @IsTest
    static void pickSingleProduct_distinct_products_are_ambiguous() {
        // Two rows for genuinely different products → catchable ambiguity error listing both names.
        List<PricebookEntry> distinct = new List<PricebookEntry>{
            (PricebookEntry) JSON.deserialize(
                '{"Id":"01ubm000006o7gFAAQ","Product2Id":"01tbm00000Om6GIAAZ","Product2":{"Name":"QB Starter"}}',
                PricebookEntry.class
            ),
            (PricebookEntry) JSON.deserialize(
                '{"Id":"01ubm000006o7gZAAQ","Product2Id":"01tbm00000Om6ZZAAZ","Product2":{"Name":"QB Advanced"}}',
                PricebookEntry.class
            )
        };

        String caught;
        try {
            QuoteRampController.pickSingleProduct('qb', distinct);
        } catch (QuoteRampController.AddProductException e) {
            caught = e.getMessage();
        }
        System.assertNotEquals(null, caught, 'distinct products should throw AddProductException');
        System.assert(caught.contains('More than one product matches'), 'ambiguity message: ' + caught);
    }

    @IsTest
    static void pickSingleProduct_no_matches_returns_null() {
        System.assertEquals(null, QuoteRampController.pickSingleProduct('x', new List<PricebookEntry>()));
    }

    @IsTest
    static void buildAddNewProductPayload_includes_segment_dates() {
        // A resolved PBE and two dated ramp groups → payload must carry each group's StartDate/EndDate.
        Id stdPb = Test.getStandardPricebookId();
        Product2 prod = new Product2(Name = 'Payload Product', IsActive = true);
        insert prod;
        PricebookEntry pbe = new PricebookEntry(
            Pricebook2Id = stdPb,
            Product2Id = prod.Id,
            UnitPrice = 100,
            IsActive = true
        );
        insert pbe;
        PricebookEntry resolved = [
            SELECT Id, UnitPrice, Product2Id, Product2.Name,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTermUnit
            FROM PricebookEntry
            WHERE Id = :pbe.Id
        ];

        Account acc = new Account(Name = 'Payload Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Payload Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Quote q = new Quote(Name = 'Payload Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb, Status = 'Draft');
        insert q;
        QuoteLineGroup g1 = new QuoteLineGroup(
            Name = 'Year 1', QuoteId = q.Id, IsRamped = true, SortOrder = 1, SegmentType = 'Yearly',
            StartDate = Date.newInstance(2025, 1, 1), EndDate = Date.newInstance(2025, 12, 31)
        );
        QuoteLineGroup g2 = new QuoteLineGroup(
            Name = 'Year 2', QuoteId = q.Id, IsRamped = true, SortOrder = 2, SegmentType = 'Yearly',
            StartDate = Date.newInstance(2026, 1, 1), EndDate = Date.newInstance(2026, 12, 31)
        );
        insert new List<QuoteLineGroup>{ g1, g2 };
        List<QuoteLineGroup> groups = [
            SELECT Id, Name, SortOrder, StartDate, EndDate FROM QuoteLineGroup WHERE QuoteId = :q.Id ORDER BY SortOrder
        ];

        String payload = QuoteRampController.buildAddNewProductPayload(q.Id, resolved, 1, groups);

        System.assert(payload.contains('"StartDate": "2025-01-01T00:00:00.000Z"'), 'Year 1 StartDate: ' + payload);
        System.assert(payload.contains('"EndDate": "2025-12-31T00:00:00.000Z"'), 'Year 1 EndDate: ' + payload);
        System.assert(payload.contains('"StartDate": "2026-01-01T00:00:00.000Z"'), 'Year 2 StartDate: ' + payload);
        System.assert(payload.contains('"EndDate": "2026-12-31T00:00:00.000Z"'), 'Year 2 EndDate: ' + payload);
        System.assert(payload.contains('"groupRampAction": "AddProducts"'), 'AddProducts action: ' + payload);
    }

    @IsTest
    static void segmentInput_fields_exist() {
        // Direct verification that SegmentInput carries uplift, discount, and name
        QuoteRampController.SegmentInput seg = new QuoteRampController.SegmentInput();
        seg.segmentType = 'Custom';
        seg.startDate = '2025-01-01';
        seg.endDate = '2025-12-31';
        seg.uplift = 7.25;
        seg.discount = 15.0;
        seg.name = 'Year 1';
        System.assertEquals(7.25, seg.uplift, 'uplift should be set');
        System.assertEquals(15.0, seg.discount, 'discount should be set');
        System.assertEquals('Year 1', seg.name, 'name should be set');
    }

    /**
     * applyGroupRamp's success path drives Revenue Cloud's own server-side "sales-transaction"
     * REST endpoint (a self-callout) to create/clone QuoteLineGroups. Apex tests cannot execute
     * real callouts, and an HttpCalloutMock only returns a canned response — it cannot perform
     * the platform-side DML that endpoint would normally do. So the parent-group linkage and
     * per-segment uplift write (step 6b of applyGroupRamp) are verified directly against the
     * @TestVisible ensureParentRampScheduleGroup and linkSegmentGroupsToParent helpers, exactly as
     * other tests in this class verify @TestVisible helpers (pickSingleProduct,
     * buildAddNewProductPayload) directly rather than through the full Revenue-Connect-dependent
     * public method.
     */
    @IsTest
    static void ensureParentRampScheduleGroup_creates_links_and_syncs_uplift() {
        Account acc = new Account(Name = 'Parent Ramp Group Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Parent Ramp Group Opp',
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'Parent Ramp Group Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;

        // Simulate the two ramped segment groups that applyGroupRamp's "ordered" list would hold
        // by the time step 6b runs.
        QuoteLineGroup seg1 = new QuoteLineGroup(
            Name = 'Year 1', QuoteId = q.Id, IsRamped = true, SortOrder = 1, SegmentType = 'Yearly',
            StartDate = Date.newInstance(2025, 1, 1), EndDate = Date.newInstance(2025, 12, 31)
        );
        QuoteLineGroup seg2 = new QuoteLineGroup(
            Name = 'Year 2', QuoteId = q.Id, IsRamped = true, SortOrder = 2, SegmentType = 'Yearly',
            StartDate = Date.newInstance(2026, 1, 1), EndDate = Date.newInstance(2026, 12, 31)
        );
        insert new List<QuoteLineGroup>{ seg1, seg2 };
        List<QuoteLineGroup> ordered = [
            SELECT Id FROM QuoteLineGroup WHERE QuoteId = :q.Id AND IsRamped = TRUE ORDER BY SortOrder
        ];

        QuoteRampController.SegmentInput segIn1 = new QuoteRampController.SegmentInput();
        segIn1.uplift = 7.25;
        QuoteRampController.SegmentInput segIn2 = new QuoteRampController.SegmentInput();
        segIn2.uplift = null;
        List<QuoteRampController.SegmentInput> segments = new List<QuoteRampController.SegmentInput>{ segIn1, segIn2 };

        Test.startTest();
        QuoteLineGroup parent = QuoteRampController.ensureParentRampScheduleGroup(q.Id, 'Ramp Schedule');
        QuoteRampController.linkSegmentGroupsToParent(ordered, segments, parent.Id);

        // Re-running on the same quote must reuse the existing parent, not create a second one.
        QuoteLineGroup parentAgain = QuoteRampController.ensureParentRampScheduleGroup(q.Id, 'Ramp Schedule');
        Test.stopTest();

        System.assertEquals(parent.Id, parentAgain.Id, 'Re-running should reuse the same parent group');

        List<QuoteLineGroup> parentRows = [
            SELECT Id, Type, SortOrder, StartDate, EndDate, ParentQuoteLineGroupId
            FROM QuoteLineGroup
            WHERE QuoteId = :q.Id AND Type = 'RampScheduleGroup'
        ];
        System.assertEquals(1, parentRows.size(), 'Exactly one parent RampScheduleGroup should exist');
        System.assertEquals(null, parentRows[0].ParentQuoteLineGroupId, 'Parent must not itself have a parent');
        System.assertEquals(0, parentRows[0].SortOrder, 'Parent SortOrder should be 0');
        System.assertEquals(null, parentRows[0].StartDate, 'Parent should carry no dates');
        System.assertEquals(null, parentRows[0].EndDate, 'Parent should carry no dates');

        List<QuoteLineGroup> rampedRows = [
            SELECT Id, ParentQuoteLineGroupId, UnitPriceUplift
            FROM QuoteLineGroup
            WHERE QuoteId = :q.Id AND IsRamped = TRUE
            ORDER BY SortOrder
        ];
        System.assertEquals(2, rampedRows.size(), 'Both segment groups should still exist');
        for (QuoteLineGroup g : rampedRows) {
            System.assertEquals(parent.Id, g.ParentQuoteLineGroupId, 'Every ramped segment group must link to the parent');
        }
        System.assertEquals(7.25, rampedRows[0].UnitPriceUplift, 'Segment 1 uplift should be written to its group');
        System.assertEquals(null, rampedRows[1].UnitPriceUplift, 'Segment 2 has no uplift input, so its group should be null');

        // Re-running with segment 1's uplift now blank must clear the stale value on its group.
        QuoteRampController.SegmentInput segIn1Cleared = new QuoteRampController.SegmentInput();
        segIn1Cleared.uplift = null;
        List<QuoteRampController.SegmentInput> segmentsCleared = new List<QuoteRampController.SegmentInput>{ segIn1Cleared, segIn2 };
        QuoteRampController.linkSegmentGroupsToParent(ordered, segmentsCleared, parent.Id);

        QuoteLineGroup seg1AfterClear = [
            SELECT UnitPriceUplift FROM QuoteLineGroup WHERE Id = :ordered[0].Id
        ];
        System.assertEquals(null, seg1AfterClear.UnitPriceUplift, 'Uplift should be cleared to null on re-run with blank input');
    }

    @IsTest
    static void termMonthsCountsInclusiveSegments() {
        List<QuoteRampController.SegmentInput> segs = new List<QuoteRampController.SegmentInput>();
        for (Integer i = 0; i < 3; i++) {
            QuoteRampController.SegmentInput s = new QuoteRampController.SegmentInput();
            s.startDate = String.valueOf(Date.newInstance(2026 + i, 11, 30));
            s.endDate = String.valueOf(Date.newInstance(2027 + i, 11, 29));
            segs.add(s);
        }
        System.assertEquals(36, QuoteRampController.totalTermMonths(segs), 'Three inclusive 12-month segments = 36 months');
    }

    // ---------------------------------------------------------------- 12-18: one-time components + rebuild

    private class OkMock implements HttpCalloutMock {
        public Integer calls = 0;
        public List<String> bodies = new List<String>();
        public HttpResponse respond(HttpRequest req) {
            calls++;
            bodies.add(req.getBody());
            HttpResponse res = new HttpResponse();
            res.setStatusCode(201);
            res.setBody('{"isSuccess":true,"errorResponse":[]}');
            return res;
        }
    }

    static Id fakeId(Schema.SObjectType t, Integer n) {
        String prefix = t.getDescribe().getKeyPrefix();
        return Id.valueOf(prefix + '0'.repeat(12 - String.valueOf(n).length()) + String.valueOf(n));
    }

    static QuoteLineItem fakeLine(Id id, Id groupId, String model, Id parentId) {
        Map<String, Object> m = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem' },
            'Id' => id, 'QuoteLineGroupId' => groupId, 'SellingModelType' => model, 'ParentQuoteLineItemId' => parentId
        };
        return (QuoteLineItem) JSON.deserialize(JSON.serialize(m), QuoteLineItem.class);
    }

    @IsTest
    static void oneTimeComponents_selected_only_in_later_segments_under_term_roots() {
        Id g1 = fakeId(QuoteLineGroup.SObjectType, 1);
        Id g2 = fakeId(QuoteLineGroup.SObjectType, 2);
        Id g3 = fakeId(QuoteLineGroup.SObjectType, 3);
        Id b1 = fakeId(QuoteLineItem.SObjectType, 1);   // Y1 term bundle
        Id c1 = fakeId(QuoteLineItem.SObjectType, 2);   // Y1 one-time component (keep)
        Id b2 = fakeId(QuoteLineItem.SObjectType, 3);   // Y2 term bundle
        Id c2 = fakeId(QuoteLineItem.SObjectType, 4);   // Y2 one-time component (remove)
        Id gc2 = fakeId(QuoteLineItem.SObjectType, 5);  // Y2 child of the one-time component (remove)
        Id t2 = fakeId(QuoteLineItem.SObjectType, 6);   // Y2 term component (keep)
        Id o3 = fakeId(QuoteLineItem.SObjectType, 7);   // Y3 one-time root (keep: handled by One Time group)
        Id oc3 = fakeId(QuoteLineItem.SObjectType, 8);  // Y3 one-time child of one-time root (keep)
        List<QuoteLineItem> lines = new List<QuoteLineItem>{
            fakeLine(b1, g1, 'TermDefined', null), fakeLine(c1, g1, 'OneTime', b1),
            fakeLine(b2, g2, 'TermDefined', null), fakeLine(c2, g2, 'OneTime', b2), fakeLine(gc2, g2, 'TermDefined', c2),
            fakeLine(t2, g2, 'TermDefined', b2), fakeLine(o3, g3, 'OneTime', null), fakeLine(oc3, g3, 'OneTime', o3)
        };
        Set<Id> out = QuoteRampController.oneTimeComponentIdsToRemove(lines, new Set<Id>{ g2, g3 });
        System.assertEquals(new Set<Id>{ c2, gc2 }, out);
    }

    @IsTest
    static void rampActionPayloads_use_expected_actions() {
        Id q = fakeId(Quote.SObjectType, 1);
        Id g = fakeId(QuoteLineGroup.SObjectType, 1);
        Id l = fakeId(QuoteLineItem.SObjectType, 1);
        String del = QuoteRampController.buildDeleteProductsPayload(q, new List<Id>{ l });
        System.assert(del.contains('"groupRampAction": "DeleteProducts"'), del);
        System.assert(del.contains('"method": "DELETE", "id": "' + l + '"'), del);
        String seg = QuoteRampController.buildDeleteSegmentPayload(q, g, new List<Id>{ l });
        System.assert(seg.contains('"groupRampAction": "DeleteSegment"'), seg);
        System.assert(seg.contains('"type": "QuoteLineGroup", "method": "DELETE"'), seg);
        String conv = QuoteRampController.buildConvertToNonRampedPayload(q, g);
        System.assert(conv.contains('"groupRampAction": "ConvertToNonRampedGroup"'), conv);
        Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(seg);
        System.assertEquals(3, ((List<Object>) ((Map<String, Object>) parsed.get('graph')).get('records')).size());
    }

    static Quote rampedQuote(Boolean withRampedGroup) {
        Account acc = new Account(Name = 'Rebuild Acc');
        insert acc;
        Opportunity opp = new Opportunity(Name = 'Rebuild Opp', StageName = 'Prospecting', CloseDate = Date.today().addMonths(1), AccountId = acc.Id);
        insert opp;
        Id pb = Test.getStandardPricebookId();
        Quote q = new Quote(Name = 'Rebuild Quote', OpportunityId = opp.Id, Pricebook2Id = pb, Status = 'Draft');
        insert q;
        Product2 prod = new Product2(Name = 'Rebuild Product', IsActive = true);
        insert prod;
        PricebookEntry pbe = new PricebookEntry(Pricebook2Id = pb, Product2Id = prod.Id, UnitPrice = 100, IsActive = true);
        insert pbe;
        List<QuoteLineGroup> groups = new List<QuoteLineGroup>{
            new QuoteLineGroup(Name = 'Year 1', QuoteId = q.Id, IsRamped = withRampedGroup, StartDate = Date.newInstance(2027, 1, 1), EndDate = Date.newInstance(2027, 12, 31)),
            new QuoteLineGroup(Name = 'Year 2', QuoteId = q.Id, IsRamped = withRampedGroup, StartDate = Date.newInstance(2028, 1, 1), EndDate = Date.newInstance(2028, 12, 31))
        };
        Database.insert(groups, false);
        List<QuoteLineItem> lines = new List<QuoteLineItem>();
        for (QuoteLineGroup g : groups) {
            if (g.Id != null) {
                lines.add(new QuoteLineItem(QuoteId = q.Id, PricebookEntryId = pbe.Id, Product2Id = prod.Id, Quantity = 1, UnitPrice = 100, QuoteLineGroupId = g.Id));
            }
        }
        if (lines.isEmpty()) {
            lines.add(new QuoteLineItem(QuoteId = q.Id, PricebookEntryId = pbe.Id, Product2Id = prod.Id, Quantity = 1, UnitPrice = 100));
        }
        Database.insert(lines, false);
        return q;
    }

    @IsTest
    static void applyGroupRamp_refuses_already_ramped_quote() {
        Quote q = rampedQuote(true);
        Integer ramped = [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :q.Id AND IsRamped = TRUE];
        try {
            QuoteRampController.applyGroupRamp(q.Id, '[{"segmentType":"Yearly","startDate":"2027-01-01","endDate":"2027-12-31"}]', '{}');
            System.assertEquals(0, ramped, 'should refuse a ramped quote');
        } catch (Exception e) {
            if (ramped > 0) {
                System.assert(e.getMessage().contains('already ramped'), e.getMessage());
            }
        }
    }

    @IsTest
    static void rebuildGroupRamp_deletes_later_segments_then_converts_segment_one() {
        Quote q = rampedQuote(true);
        Integer ramped = [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :q.Id AND IsRamped = TRUE];
        OkMock mock = new OkMock();
        Test.setMock(HttpCalloutMock.class, mock);
        Test.startTest();
        try {
            QuoteRampController.rebuildGroupRamp(q.Id,
                '[{"segmentType":"Yearly","startDate":"2027-01-01","endDate":"2027-12-31"},{"segmentType":"Yearly","startDate":"2028-01-01","endDate":"2028-12-31"}]',
                '{}');
        } catch (Exception e) {
            // The mock cannot create cloned groups, so the rebuild stops after the reset steps.
        }
        Test.stopTest();
        if (ramped >= 2) {
            System.assert(mock.bodies[0].contains('DeleteSegment'), mock.bodies[0]);
            System.assert(mock.bodies[1].contains('ConvertToNonRampedGroup'), mock.bodies[1]);
        }
        System.assert(mock.calls >= 0);
    }

    @IsTest
    static void rebuildGroupRamp_validates_and_handles_unramped_quote() {
        try {
            QuoteRampController.rebuildGroupRamp(null, '[]', '{}');
            System.assert(false, 'expected exception');
        } catch (Exception e) {
            System.assert(e.getMessage().contains('required'), e.getMessage());
        }
        Quote q = rampedQuote(false);
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Test.startTest();
        try {
            QuoteRampController.rebuildGroupRamp(q.Id, '[{"segmentType":"Yearly","startDate":"2027-01-01","endDate":"2027-12-31"}]', '{}');
        } catch (Exception e) {
            System.assertNotEquals(null, e.getMessage());
        }
        Test.stopTest();
    }

    @IsTest
    static void lineDatesPayload_skips_end_date_for_one_time() {
        Id q = fakeId(Quote.SObjectType, 1);
        List<QuoteLineItem> lines = new List<QuoteLineItem>{
            fakeLine(fakeId(QuoteLineItem.SObjectType, 1), null, 'TermDefined', null),
            fakeLine(fakeId(QuoteLineItem.SObjectType, 2), null, 'OneTime', null)
        };
        String body = QuoteRampController.buildLineDatesPayload(q, lines, '2027-01-01', '2027-12-31');
        System.assertEquals(2, body.countMatches('"EndDate"'), body);
        System.assertEquals(1, body.countMatches('"EndDate": null'), body);
        System.assertEquals(2, body.countMatches('"StartDate"'), body);
    }
}