@IsTest
private class QLM_QuoteLineMergerTest {

    private static Map<String, Object> line(String pid, String name, Object qty, Object price, Object total, Integer sortOrder) {
        return new Map<String, Object>{ 'Product2Id' => pid, 'ProductName' => name, 'Quantity' => qty,
            'NetUnitPrice' => price, 'NetTotalPrice' => total, 'SortOrder' => sortOrder };
    }

    private static List<Object> mergedOf(Map<String, Object> payload) {
        return (List<Object>) payload.get('MergedLine');
    }

    @IsTest static void tenLinesThreePrices() {
        List<Object> lines = new List<Object>();
        Integer s = 1;
        for (Integer i = 0; i < 4; i++) { lines.add(line('01tA', 'Product A', 1, 10, 10, s++)); }
        for (Integer i = 0; i < 3; i++) { lines.add(line('01tA', 'Product A', 1, 9, 9, s++)); }
        for (Integer i = 0; i < 3; i++) { lines.add(line('01tA', 'Product A', 1, '$11.00', '$11.00', s++)); }
        Map<String, Object> args = new Map<String, Object>{
            'input' => new Map<String, Object>{ 'AllLine' => lines, 'QuoteNumber' => '1' },
            'output' => new Map<String, Object>() };
        Test.startTest();
        new QLM_QuoteLineMerger().call('process', args);
        Test.stopTest();
        Map<String, Object> out = (Map<String, Object>) args.get('output');
        List<Object> m = mergedOf(out);
        System.assertEquals(3, m.size());
        Map<String, Object> r0 = (Map<String, Object>) m[0];
        Map<String, Object> r1 = (Map<String, Object>) m[1];
        Map<String, Object> r2 = (Map<String, Object>) m[2];
        System.assertEquals('$9.00', r0.get('NetUnitPrice'));
        System.assertEquals('3', r0.get('Quantity'));
        System.assertEquals('$27.00', r0.get('NetTotalPrice'));
        System.assertEquals('$10.00', r1.get('NetUnitPrice'));
        System.assertEquals(4, r1.get('LineCount'));
        System.assertEquals('$33.00', r2.get('NetTotalPrice'));
        System.assert(!out.containsKey('AllLine'));
        System.assertEquals('1', out.get('QuoteNumber'));
    }

    @IsTest static void sameProductAcrossGroupsAndOrdering() {
        List<Object> lines = new List<Object>{
            line('01tB', 'Product B', 2, 5, 10, 1), line('01tA', 'Product A', 1, 1, 1, 2),
            line('01tB', 'Product B', 3, 5, 15, 3), line('01tA', 'Product A', 1, 1, 1, 4) };
        Map<String, Object> p = QLM_QuoteLineMerger.mergeLines(new Map<String, Object>{ 'AllLine' => lines });
        List<Object> m = mergedOf(p);
        System.assertEquals(2, m.size());
        System.assertEquals('Product B', ((Map<String, Object>) m[0]).get('ProductName'));
        System.assertEquals('5', ((Map<String, Object>) m[0]).get('Quantity'));
        System.assertEquals('$25.00', ((Map<String, Object>) m[0]).get('NetTotalPrice'));
    }

    @IsTest static void roundingSingleMapAndEmpty() {
        Map<String, Object> p = QLM_QuoteLineMerger.mergeLines(new Map<String, Object>{
            'AllLine' => line(null, 'Solo', 1.5, 0.207, 0.3105, null) });
        System.assertEquals(1, mergedOf(p).size());
        System.assertEquals('$0.207', ((Map<String, Object>) mergedOf(p)[0]).get('NetUnitPrice'));

        // 0.20700001 rounds to the same 4-decimal price; 0.21 stays separate
        List<Object> lines = new List<Object>{ line('01tC', 'C', 1, 0.20700001, 1, 1), line('01tC', 'C', 1, 0.207, 1, 2), line('01tC', 'C', 1, 0.21, 1, 3) };
        System.assertEquals(2, mergedOf(QLM_QuoteLineMerger.mergeLines(new Map<String, Object>{ 'AllLine' => lines })).size());

        Map<String, Object> empty = new Map<String, Object>();
        new QLM_QuoteLineMerger().call('x', empty);
        System.assertEquals(0, mergedOf(empty).size());
        System.assertEquals(null, QLM_QuoteLineMerger.mergeLines(null));
    }

    @IsTest static void helpers() {
        System.assertEquals('$1,234,567.50', QLM_QuoteLineMerger.money(1234567.5));
        System.assertEquals('-$5.00', QLM_QuoteLineMerger.money(-5));
        System.assertEquals('$0.1725', QLM_QuoteLineMerger.money(0.1725));
        System.assertEquals(0, QLM_QuoteLineMerger.toDecimal('abc'));
        System.assertEquals(3, QLM_QuoteLineMerger.toDecimal(3));
        System.assertEquals(7, QLM_QuoteLineMerger.toDecimal(7L));
        System.assertEquals(2.5, QLM_QuoteLineMerger.toDecimal(Double.valueOf(2.5)));
    }
}