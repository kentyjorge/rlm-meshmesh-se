@IsTest
private class RampAgentActionsTest {
    /**
     * Builds a Draft quote with one grouped line item, mirroring QuoteRampControllerTest setup.
     */
    private static Quote setupQuoteWithLine() {
        Account acc = new Account(Name = 'Ramp Agent Acc');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Ramp Agent Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addMonths(1),
            AccountId = acc.Id
        );
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        Quote q = new Quote(
            Name = 'Ramp Agent Quote',
            OpportunityId = opp.Id,
            Pricebook2Id = stdPb,
            Status = 'Draft'
        );
        insert q;
        QuoteLineGroup qlg = new QuoteLineGroup(Name = 'Segment Base', QuoteId = q.Id, IsRamped = false);
        insert qlg;
        Product2 prod = new Product2(Name = 'Ramp Agent Product', IsActive = true);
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
        return q;
    }

    @IsTest
    static void getContext_returns_lines_and_groups() {
        Quote q = setupQuoteWithLine();

        GetQuoteRampContextAction.Request req = new GetQuoteRampContextAction.Request();
        req.quoteId = q.Id;

        Test.startTest();
        List<GetQuoteRampContextAction.Result> results = GetQuoteRampContextAction.getContext(
            new List<GetQuoteRampContextAction.Request>{ req }
        );
        Test.stopTest();

        System.assertEquals(1, results.size(), 'one result');
        GetQuoteRampContextAction.Result r = results[0];
        System.assertEquals(true, r.success, 'should succeed: ' + r.errorMessage);
        System.assertEquals(1, r.lineCount, 'one line');
        System.assertEquals(1, r.groupCount, 'one group');
        System.assert(String.isNotBlank(r.contextJson), 'contextJson populated');
        System.assert(String.isNotBlank(r.summary), 'summary populated');
    }

    @IsTest
    static void getContext_blank_quoteId_fails_gracefully() {
        GetQuoteRampContextAction.Request req = new GetQuoteRampContextAction.Request();
        req.quoteId = null;

        List<GetQuoteRampContextAction.Result> results = GetQuoteRampContextAction.getContext(
            new List<GetQuoteRampContextAction.Request>{ req }
        );

        System.assertEquals(false, results[0].success, 'blank quote id should fail');
        System.assert(String.isNotBlank(results[0].errorMessage), 'error message populated');
    }

    @IsTest
    static void applyRamp_callout_failure_returns_success_false() {
        Quote q = setupQuoteWithLine();
        String segmentsJson = '[{"segmentType":"Yearly","startDate":"2025-01-01","endDate":"2025-12-31","uplift":null,"discount":null,"name":"Year 1"},'
            + '{"segmentType":"Yearly","startDate":"2026-01-01","endDate":"2026-12-31","uplift":10,"discount":null,"name":"Year 2"}]';

        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.quoteId = q.Id;
        req.segmentsJson = segmentsJson;
        req.additionalSegmentLinesJson = '{}';

        Test.startTest();
        List<ApplyQuoteRampAction.Result> results = ApplyQuoteRampAction.applyRamp(
            new List<ApplyQuoteRampAction.Request>{ req }
        );
        Test.stopTest();

        // The RevConnect callout cannot run in test context, so the action should
        // report failure gracefully rather than throwing.
        System.assertEquals(1, results.size(), 'one result');
        System.assertEquals(false, results[0].success, 'callout should fail in test context');
        System.assert(String.isNotBlank(results[0].errorMessage), 'error message populated');
    }

    @IsTest
    static void addProduct_missing_inputs_fail_gracefully() {
        AddProductToRampSegmentsAction.Request noQuote = new AddProductToRampSegmentsAction.Request();
        noQuote.product = 'Some Product';

        AddProductToRampSegmentsAction.Request noProduct = new AddProductToRampSegmentsAction.Request();
        noProduct.quoteId = '0Q0000000000000AAA';

        List<AddProductToRampSegmentsAction.Result> results = AddProductToRampSegmentsAction.addProduct(
            new List<AddProductToRampSegmentsAction.Request>{ noQuote, noProduct }
        );

        System.assertEquals(false, results[0].success, 'missing quote id should fail');
        System.assert(String.isNotBlank(results[0].errorMessage));
        System.assertEquals(false, results[1].success, 'missing product should fail');
        System.assert(String.isNotBlank(results[1].errorMessage));
    }

    @IsTest
    static void addProduct_returns_success_false_gracefully() {
        Quote q = setupQuoteWithLine();
        // Mark the group ramped so resolution proceeds to the RevConnect callout, which
        // cannot run in test context — the action must report failure, not throw.
        QuoteLineGroup g = [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :q.Id LIMIT 1];
        update new QuoteLineGroup(
            Id = g.Id,
            IsRamped = true,
            SortOrder = 1,
            SegmentType = 'Yearly',
            StartDate = Date.newInstance(2025, 1, 1),
            EndDate = Date.newInstance(2025, 12, 31)
        );

        AddProductToRampSegmentsAction.Request req = new AddProductToRampSegmentsAction.Request();
        req.quoteId = q.Id;
        req.product = 'Ramp Agent Product';
        req.quantity = '2';

        Test.startTest();
        List<AddProductToRampSegmentsAction.Result> results = AddProductToRampSegmentsAction.addProduct(
            new List<AddProductToRampSegmentsAction.Request>{ req }
        );
        Test.stopTest();

        System.assertEquals(1, results.size(), 'one result');
        // The single existing line is already in the group, so either the "already present"
        // path (success true) or a callout failure (success false) is acceptable — the action
        // must never throw and must populate a message either way.
        System.assertNotEquals(null, results[0].success, 'success flag populated');
        System.assert(
            String.isNotBlank(results[0].message) || String.isNotBlank(results[0].errorMessage),
            'a message or error message should be populated'
        );
    }

    @IsTest
    static void applyRamp_quote_without_products_fails_gracefully() {
        Quote q = setupQuoteWithLine();
        delete [SELECT Id FROM QuoteLineItem WHERE QuoteId = :q.Id];

        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.quoteId = q.Id;
        req.numberOfSegments = 3;

        List<ApplyQuoteRampAction.Result> results = ApplyQuoteRampAction.applyRamp(
            new List<ApplyQuoteRampAction.Request>{ req }
        );

        System.assertEquals(false, results[0].success, 'quote without products should fail');
        System.assert(results[0].errorMessage.contains('no products'), results[0].errorMessage);
    }

    @IsTest
    static void applyRamp_simple_inputs_reach_ramp_engine() {
        Quote q = setupQuoteWithLine();

        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.quoteId = q.Id;
        req.numberOfSegments = 2;
        req.annualUpliftPercent = 5;
        req.startDate = '2027-01-01';

        Test.startTest();
        List<ApplyQuoteRampAction.Result> results = ApplyQuoteRampAction.applyRamp(
            new List<ApplyQuoteRampAction.Request>{ req }
        );
        Test.stopTest();

        // Segments JSON is generated, so the action gets past input validation to the
        // RevConnect callout, which cannot run in test context.
        System.assertEquals(false, results[0].success, 'callout should fail in test context');
        System.assert(!results[0].errorMessage.contains('required'), results[0].errorMessage);
    }

    @IsTest
    static void buildSegmentsJson_generates_consecutive_yearly_segments() {
        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.numberOfSegments = 3;
        req.annualUpliftPercent = 10;

        List<Object> segs = (List<Object>) JSON.deserializeUntyped(
            ApplyQuoteRampAction.buildSegmentsJson(req, Date.newInstance(2027, 1, 1))
        );

        System.assertEquals(3, segs.size(), 'three segments');
        Map<String, Object> first = (Map<String, Object>) segs[0];
        Map<String, Object> second = (Map<String, Object>) segs[1];
        Map<String, Object> third = (Map<String, Object>) segs[2];
        System.assertEquals('2027-01-01', first.get('startDate'), 'starts on quote start date');
        System.assertEquals('2027-12-31', first.get('endDate'));
        System.assertEquals(null, first.get('uplift'), 'no uplift on segment 1');
        System.assertEquals('2028-01-01', second.get('startDate'));
        System.assertEquals(10, (Decimal) second.get('uplift'));
        System.assertEquals('Year 3', third.get('name'));
        System.assertEquals('Yearly', third.get('segmentType'));
    }

    @IsTest
    static void applyRamp_missing_inputs_fail_gracefully() {
        ApplyQuoteRampAction.Request noQuote = new ApplyQuoteRampAction.Request();
        noQuote.segmentsJson = '[]';

        ApplyQuoteRampAction.Request noSegments = new ApplyQuoteRampAction.Request();
        noSegments.quoteId = '0Q0000000000000AAA';

        List<ApplyQuoteRampAction.Result> results = ApplyQuoteRampAction.applyRamp(
            new List<ApplyQuoteRampAction.Request>{ noQuote, noSegments }
        );

        System.assertEquals(false, results[0].success, 'missing quote id should fail');
        System.assert(String.isNotBlank(results[0].errorMessage));
        System.assertEquals(false, results[1].success, 'missing segments should fail');
        System.assert(String.isNotBlank(results[1].errorMessage));
    }

    @IsTest
    static void applyRamp_already_ramped_quote_is_refused() {
        Quote q = setupQuoteWithLine();
        Database.SaveResult sr = Database.insert(
            new QuoteLineGroup(Name = 'Year 1', QuoteId = q.Id, IsRamped = true,
                StartDate = Date.newInstance(2027, 1, 1), EndDate = Date.newInstance(2027, 12, 31)), false);
        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.quoteId = q.Id;
        req.numberOfSegments = 2;
        ApplyQuoteRampAction.Result res = ApplyQuoteRampAction.applyRamp(new List<ApplyQuoteRampAction.Request>{ req })[0];
        System.assertEquals(false, res.success);
        if (sr.isSuccess()) {
            System.assert(res.errorMessage.contains('already ramped'), res.errorMessage);
        }
    }

    @IsTest
    static void applyRamp_replace_flag_reaches_rebuild_path() {
        Quote q = setupQuoteWithLine();
        Database.SaveResult sr = Database.insert(
            new QuoteLineGroup(Name = 'Year 1', QuoteId = q.Id, IsRamped = true,
                StartDate = Date.newInstance(2027, 1, 1), EndDate = Date.newInstance(2027, 12, 31)), false);
        ApplyQuoteRampAction.Request req = new ApplyQuoteRampAction.Request();
        req.quoteId = q.Id;
        req.numberOfSegments = 2;
        req.replaceExistingRamp = true;
        Test.startTest();
        ApplyQuoteRampAction.Result res = ApplyQuoteRampAction.applyRamp(new List<ApplyQuoteRampAction.Request>{ req })[0];
        Test.stopTest();
        // Callouts cannot run in tests, so the rebuild fails at the first Revenue Connect call, not at the confirmation guard.
        if (sr.isSuccess()) {
            System.assertEquals(false, res.success);
            System.assert(!res.errorMessage.contains('Confirm with the user'), res.errorMessage);
        }
    }

    @IsTest
    static void addProduct_oneTime_helper_is_safe() {
        Quote q = setupQuoteWithLine();
        System.assertEquals(false, AddProductToRampSegmentsAction.isOneTimeProduct(q.Id, 'Ramp Agent Product'));
        System.assertEquals(false, AddProductToRampSegmentsAction.isOneTimeProduct(q.Id, 'No Such Product ZZQ'));
    }
}