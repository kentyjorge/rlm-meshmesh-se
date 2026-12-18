/**
 * End-to-end tests for QuoteRampController.applyGroupRamp and addProductToRampSegments (RC-31 v2.1).
 * Revenue Connect callouts are mocked by URL; the quote, ramped segment groups and lines are seeded
 * with DML before Test.startTest so the controller's queries see the state Revenue Cloud would leave.
 * Complements QuoteRampControllerTest (unit tests of the parsers and payload helpers).
 */
@IsTest
private class QuoteRampControllerFlowTest {

    private class RampMock implements HttpCalloutMock {
        Integer failCode;              // when set, every call returns this status
        Boolean firstCloneIsPrimaryError = false;
        Integer cloneCalls = 0;
        Integer calls = 0;
        RampMock(Integer failCode) { this.failCode = failCode; }
        public HttpResponse respond(HttpRequest req) {
            calls++;
            HttpResponse r = new HttpResponse();
            if (failCode != null) {
                r.setStatusCode(failCode);
                r.setBody('[{"message":"mocked failure"}]');
                return r;
            }
            if (req.getEndpoint().contains('actions/clone')) {
                cloneCalls++;
                if (firstCloneIsPrimaryError && cloneCalls == 1) {
                    r.setStatusCode(400);
                    r.setBody('[{"message":"The group isn\'t the primary segment of the ramp."}]');
                    return r;
                }
            }
            r.setStatusCode(201);
            r.setBody('{"success":true,"isSuccess":true}');
            return r;
        }
    }

    private class Fixture {
        Quote q;
        List<QuoteLineGroup> groups = new List<QuoteLineGroup>();
        Map<String, QuoteLineItem> lines = new Map<String, QuoteLineItem>();
        Map<String, Product2> products = new Map<String, Product2>();
        Map<String, PricebookEntry> pbes = new Map<String, PricebookEntry>();
    }

    private static String openStage() {
        return [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName;
    }

    /** Quote with products A, B, C; optionally three ramped segment groups (A in seg 1, B in segs 2-3). */
    private static Fixture seed(Boolean withRampedGroups, Boolean withLines) {
        Fixture f = new Fixture();
        Account acc = new Account(Name = 'Ramp Flow Acc');
        insert acc;
        Opportunity opp = new Opportunity(Name = 'Ramp Flow Opp', StageName = openStage(),
            CloseDate = Date.today().addMonths(1), AccountId = acc.Id);
        insert opp;
        Id stdPb = Test.getStandardPricebookId();
        f.q = new Quote(Name = 'Ramp Flow Quote', OpportunityId = opp.Id, Pricebook2Id = stdPb,
            Status = 'Draft', StartDate = Date.newInstance(2027, 1, 1));
        insert f.q;
        for (String code : new List<String>{ 'A', 'B', 'C' }) {
            f.products.put(code, new Product2(Name = 'Ramp Flow Product ' + code, ProductCode = 'RAMPFLOW-' + code, IsActive = true));
        }
        insert f.products.values();
        for (String code : f.products.keySet()) {
            f.pbes.put(code, new PricebookEntry(Pricebook2Id = stdPb, Product2Id = f.products.get(code).Id, UnitPrice = 100, IsActive = true));
        }
        insert f.pbes.values();
        if (withRampedGroups) {
            for (Integer i = 1; i <= 3; i++) {
                f.groups.add(new QuoteLineGroup(Name = 'Year ' + i, QuoteId = f.q.Id, IsRamped = true, SortOrder = i,
                    SegmentType = 'Yearly', StartDate = Date.newInstance(2026 + i, 1, 1), EndDate = Date.newInstance(2026 + i, 12, 31)));
            }
            insert f.groups;
        }
        if (withLines) {
            List<QuoteLineItem> toInsert = new List<QuoteLineItem>();
            String[] plan = withRampedGroups ? new String[]{ 'A:0', 'B:1', 'B:2' } : new String[]{ 'A:-1' };
            for (String p : plan) {
                String code = p.split(':')[0];
                Integer gi = Integer.valueOf(p.split(':')[1]);
                QuoteLineItem qli = new QuoteLineItem(QuoteId = f.q.Id, PricebookEntryId = f.pbes.get(code).Id,
                    Product2Id = f.products.get(code).Id, Quantity = 2, UnitPrice = 100,
                    IsPrimarySegment = false, DoesAutomaticallyRenew = false);
                if (gi >= 0) qli.QuoteLineGroupId = f.groups[gi].Id;
                toInsert.add(qli);
            }
            insert toInsert;
            for (Integer i = 0; i < toInsert.size(); i++) f.lines.put(plan[i], toInsert[i]);
        }
        return f;
    }

    private static String segmentsJson() {
        List<Map<String, Object>> segs = new List<Map<String, Object>>();
        for (Integer i = 1; i <= 3; i++) {
            segs.add(new Map<String, Object>{
                'segmentType' => 'Yearly', 'name' => 'Year ' + i,
                'startDate' => (2026 + i) + '-01-01', 'endDate' => (2026 + i) + '-12-31',
                'uplift' => (i == 1 ? null : (Object) (i * 5)), 'discount' => (i == 3 ? (Object) 2 : null)
            });
        }
        return JSON.serialize(segs);
    }

    @IsTest
    static void applyGroupRamp_fullFlow_updatesQuoteAndLinksParent() {
        Fixture f = seed(true, true);
        RampMock m = new RampMock(null);
        Test.setMock(HttpCalloutMock.class, m);
        String extra = JSON.serialize(new Map<String, Object>{ '2' => new List<String>{ f.lines.get('A:0').Id } });
        Test.startTest();
        QuoteRampController.applyGroupRampInternal(f.q.Id, segmentsJson(), extra, null, false);
        Test.stopTest();
        Quote after = [SELECT StartDate, RLM_EndDate__c, RLM_TermMonths__c FROM Quote WHERE Id = :f.q.Id];
        System.assertEquals(Date.newInstance(2027, 1, 1), after.StartDate, 'Quote start follows segment 1');
        System.assertEquals(Date.newInstance(2029, 12, 31), after.RLM_EndDate__c, 'RLM end date follows the last segment');
        System.assertEquals(36, after.RLM_TermMonths__c, 'Three inclusive yearly segments are 36 months');
        System.assertEquals(1, [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :f.q.Id AND Type = 'RampScheduleGroup'], 'Parent ramp group created');
        System.assert(m.calls >= 5, 'Group, edit, clone, schedule, add and attribute calls were made: ' + m.calls);
    }

    @IsTest
    static void applyGroupRamp_cloneFallsBackToLineClone() {
        Fixture f = seed(true, true);
        RampMock m = new RampMock(null);
        m.firstCloneIsPrimaryError = true;
        Test.setMock(HttpCalloutMock.class, m);
        Test.startTest();
        QuoteRampController.applyGroupRampInternal(f.q.Id, segmentsJson(), null, null, false);
        Test.stopTest();
        System.assert(m.cloneCalls >= 3, 'Group clone failed once and the line clone fallback ran: ' + m.cloneCalls);
    }

    @IsTest
    static void applyGroupRamp_calloutErrorIsReported() {
        Fixture f = seed(true, true);
        Test.setMock(HttpCalloutMock.class, new RampMock(400));
        Test.startTest();
        try {
            QuoteRampController.applyGroupRampInternal(f.q.Id, segmentsJson(), null, null, false);
            System.assert(false, 'Expected an error');
        } catch (Exception e) {
            System.assert(true);
        }
        Test.stopTest();
    }

    @IsTest
    static void applyGroupRamp_refusesAlreadyRampedQuote() {
        Fixture f = seed(true, true);
        Test.setMock(HttpCalloutMock.class, new RampMock(null));
        Test.startTest();
        String msg = '';
        try {
            QuoteRampController.applyGroupRamp(f.q.Id, segmentsJson(), null);
        } catch (Exception e) {
            msg = e.getMessage();
        }
        Test.stopTest();
        System.assert(msg.contains('already ramped'), 'err: ' + msg);
        System.assertEquals(3, [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :f.q.Id AND IsRamped = TRUE], 'Quote not changed');
    }

    @IsTest
    static void applyGroupRamp_guards() {
        Fixture noLines = seed(false, false);
        Test.setMock(HttpCalloutMock.class, new RampMock(null));
        Test.startTest();
        Integer errors = 0;
        try { QuoteRampController.applyGroupRamp(noLines.q.Id, segmentsJson(), null); } catch (Exception e) { errors++; }
        try { QuoteRampController.applyGroupRamp(noLines.q.Id, '[]', null); } catch (Exception e) { errors++; }
        Test.stopTest();
        System.assertEquals(2, errors, 'No lines and no segments are both rejected');
    }

    @IsTest
    static void applyGroupRamp_emptyRampSegmentIsRejected() {
        Fixture f = seed(true, false);
        Test.setMock(HttpCalloutMock.class, new RampMock(null));
        Test.startTest();
        try {
            QuoteRampController.applyGroupRampInternal(f.q.Id, segmentsJson(), null, null, false);
            System.assert(false, 'Expected an error');
        } catch (Exception e) {
            System.assert(true);
        }
        Test.stopTest();
    }

    @IsTest
    static void applyGroupRamp_withoutGroupsAsksRevenueConnectToGroup() {
        Fixture f = seed(false, true);
        RampMock m = new RampMock(null);
        Test.setMock(HttpCalloutMock.class, m);
        Test.startTest();
        try {
            // The mock can't create the group, so the controller reports it after the GroupAll call.
            QuoteRampController.applyGroupRamp(f.q.Id, segmentsJson(), null);
        } catch (Exception e) {
            System.assert(true);
        }
        Test.stopTest();
        System.assert(m.calls >= 1, 'GroupAll was called');
    }

    @IsTest
    static void addProductToRampSegments_addsToRequestedSegments() {
        Fixture f = seed(true, true);
        Test.setMock(HttpCalloutMock.class, new RampMock(null));
        Test.startTest();
        QuoteRampController.AddProductResult byCode = QuoteRampController.addProductToRampSegments(f.q.Id, 'RAMPFLOW-C', 3, '[2,3,9]');
        QuoteRampController.AddProductResult byProductId = QuoteRampController.addProductToRampSegments(f.q.Id, String.valueOf(f.products.get('C').Id), null, null);
        QuoteRampController.AddProductResult byPbeId = QuoteRampController.addProductToRampSegments(f.q.Id, String.valueOf(f.pbes.get('C').Id), 1, '[1]');
        QuoteRampController.AddProductResult already = QuoteRampController.addProductToRampSegments(f.q.Id, 'RAMPFLOW-B', 1, '[2,3]');
        Test.stopTest();
        System.assertEquals(true, byCode.added);
        System.assertEquals(2, byCode.segmentCount, 'Out-of-range segment 9 is ignored');
        System.assertEquals(3, byProductId.segmentCount, 'Blank segment list means all segments');
        System.assertEquals(1, byPbeId.segmentCount);
        System.assertEquals(false, already.added, 'Product B is already in segments 2 and 3');
    }

    @IsTest
    static void addProductToRampSegments_errors() {
        Fixture f = seed(true, true);
        Fixture noRamp = seed(false, true);
        Test.setMock(HttpCalloutMock.class, new RampMock(500));
        Test.startTest();
        Integer errors = 0;
        try { QuoteRampController.addProductToRampSegments(null, 'X', 1, null); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(f.q.Id, ' ', 1, null); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(f.q.Id, 'RAMPFLOW-C', 1, 'not json'); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(f.q.Id, 'RAMPFLOW-C', 1, '[7]'); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(noRamp.q.Id, 'RAMPFLOW-C', 1, null); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(f.q.Id, 'RAMPFLOW-C', 1, '[2]'); } catch (QuoteRampController.AddProductException e) { errors++; }
        try { QuoteRampController.addProductToRampSegments(f.q.Id, 'No Such Product Zzz', 1, null); } catch (QuoteRampController.AddProductException e) { errors++; }
        Test.stopTest();
        System.assertEquals(7, errors, 'Each invalid request raises a catchable AddProductException');
    }
}
