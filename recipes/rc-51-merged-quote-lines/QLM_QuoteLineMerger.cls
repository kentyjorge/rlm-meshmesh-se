/**
 * Merges quote lines that share the same product and net unit price (to 4 decimals) into one row.
 * Used by QLM_MergedLineService (stored merged lines) and callable as a data mapper preprocessor.
 * Input:  AllLine  (list or single map) with Product2Id, ProductName, Quantity, NetUnitPrice, NetTotalPrice, SortOrder
 * Output: MergedLine (list) with ProductName, NetUnitPrice, Quantity, NetTotalPrice, LineCount (+ raw numeric values)
 */
global with sharing class QLM_QuoteLineMerger implements Callable {

    global Object call(String action, Map<String, Object> args) {
        Map<String, Object> input = extractMap(args, 'input');
        Map<String, Object> output = extractMap(args, 'output');
        if (input == null) { input = args; }
        mergeLines(input);
        if (output != null && output !== input) { output.putAll(input); }
        return input;
    }

    private static Map<String, Object> extractMap(Map<String, Object> args, String key) {
        if (args == null || !args.containsKey(key)) { return null; }
        Object v = args.get(key);
        return (v instanceof Map<String, Object>) ? (Map<String, Object>) v : null;
    }

    /** Builds MergedLine on the given payload and removes AllLine. */
    public static Map<String, Object> mergeLines(Map<String, Object> payload) {
        if (payload == null) { return payload; }
        List<Object> lines = asList(payload.get('AllLine'));
        Map<String, Row> rows = new Map<String, Row>();
        Integer seq = 0;
        for (Object o : lines) {
            if (!(o instanceof Map<String, Object>)) { continue; }
            Map<String, Object> l = (Map<String, Object>) o;
            Decimal price = toDecimal(l.get('NetUnitPrice')).setScale(4, RoundingMode.HALF_UP);
            String productKey = String.isNotBlank(String.valueOf(l.get('Product2Id') ?? ''))
                ? String.valueOf(l.get('Product2Id')) : String.valueOf(l.get('ProductName') ?? '');
            String key = productKey + '|' + String.valueOf(price);
            Row r = rows.get(key);
            if (r == null) {
                r = new Row();
                r.productKey = productKey;
                r.productName = String.valueOf(l.get('ProductName') ?? '');
                r.unitPrice = price;
                Object so = l.get('SortOrder');
                r.firstSort = so == null ? (Decimal) seq : toDecimal(so);
                rows.put(key, r);
            }
            r.quantity += toDecimal(l.get('Quantity'));
            r.total += toDecimal(l.get('NetTotalPrice'));
            r.lineCount++;
            seq++;
        }
        // Order: product by its first appearance, then price low to high
        Map<String, Decimal> productFirst = new Map<String, Decimal>();
        for (Row r : rows.values()) {
            Decimal f = productFirst.get(r.productKey);
            if (f == null || r.firstSort < f) { productFirst.put(r.productKey, r.firstSort); }
        }
        List<Row> sorted = rows.values();
        for (Row r : sorted) { r.productSort = productFirst.get(r.productKey); }
        sorted.sort();

        List<Object> merged = new List<Object>();
        for (Row r : sorted) { merged.add(r.toMap()); }
        payload.put('MergedLine', merged);
        payload.put('MergedLineCount', merged.size());
        payload.remove('AllLine');
        return payload;
    }

    private static List<Object> asList(Object v) {
        if (v == null) { return new List<Object>(); }
        if (v instanceof List<Object>) { return (List<Object>) v; }
        return new List<Object>{ v };
    }

    @TestVisible
    private static Decimal toDecimal(Object v) {
        if (v == null) { return 0; }
        if (v instanceof Decimal) { return (Decimal) v; }
        if (v instanceof Integer) { return (Decimal) (Integer) v; }
        if (v instanceof Long) { return (Decimal) (Long) v; }
        if (v instanceof Double) { return Decimal.valueOf((Double) v); }
        String s = String.valueOf(v).replaceAll('[^0-9.\\-]', '');
        if (String.isBlank(s) || s == '.' || s == '-') { return 0; }
        return Decimal.valueOf(s);
    }

    @TestVisible
    public static String money(Decimal d) {
        // At least 2 decimals, up to 4 (per-unit prices can be fractions of a cent)
        Decimal v = d.setScale(4, RoundingMode.HALF_UP);
        if (v.setScale(2, RoundingMode.HALF_UP) == v) { v = v.setScale(2); }
        else if (v.setScale(3, RoundingMode.HALF_UP) == v) { v = v.setScale(3); }
        Boolean neg = v < 0;
        String digits = String.valueOf(v.abs());
        String whole = digits.substringBefore('.');
        String cents = digits.contains('.') ? digits.substringAfter('.') : '00';
        String grouped = '';
        while (whole.length() > 3) {
            grouped = ',' + whole.right(3) + grouped;
            whole = whole.left(whole.length() - 3);
        }
        return (neg ? '-' : '') + '$' + whole + grouped + '.' + cents;
    }

    private class Row implements Comparable {
        String productKey; String productName;
        Decimal unitPrice = 0; Decimal quantity = 0; Decimal total = 0;
        Integer lineCount = 0; Decimal firstSort = 0; Decimal productSort = 0;

        public Integer compareTo(Object other) {
            Row o = (Row) other;
            if (productSort != o.productSort) { return productSort < o.productSort ? -1 : 1; }
            if (productKey != o.productKey) { return productKey < o.productKey ? -1 : 1; }
            if (unitPrice != o.unitPrice) { return unitPrice < o.unitPrice ? -1 : 1; }
            return 0;
        }

        Map<String, Object> toMap() {
            return new Map<String, Object>{
                'Product2Id' => productKey,
                'ProductName' => productName,
                'NetUnitPrice' => money(unitPrice),
                'Quantity' => quantity.stripTrailingZeros().toPlainString(),
                'NetTotalPrice' => money(total),
                'LineCount' => lineCount,
                'NetUnitPriceValue' => unitPrice,
                'QuantityValue' => quantity,
                'NetTotalPriceValue' => total
            };
        }
    }
}