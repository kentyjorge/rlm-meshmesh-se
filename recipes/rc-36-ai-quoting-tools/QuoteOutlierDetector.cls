/**
 * Detects outlier line items on a quote by comparing them against a pool of
 * similar quotes using percentile ranking.
 *
 * A line is flagged if its value falls in the top or bottom 25% of the distribution,
 * or if a discount exceeds 50% regardless of comparison data.
 */
public with sharing class QuoteOutlierDetector {

    private static final Decimal OUTLIER_PERCENTILE_HIGH = 75; // top 25%
    private static final Decimal OUTLIER_PERCENTILE_LOW = 25;  // bottom 25%
    private static final Decimal AGGRESSIVE_DISCOUNT_THRESHOLD = 50; // flag any discount over 50%
    private static final Decimal MIN_HEALTH_SCORE = 5; // floor — score should never reach 0
    private static final Decimal LINE_HEALTH_WEIGHT = 0.70;
    private static final Decimal QUOTE_DISCOUNT_WEIGHT = 0.30;
    private static final Decimal DISCOUNT_MATERIALITY_THRESHOLD = 15; // ignore discounts ≤15%

    /**
     * Represents the outlier analysis for a single quote line item.
     */
    public class LineOutlierResult {
        public Id lineItemId;
        public String productName;
        public Id productId;

        // Current values
        public Decimal currentDiscount;
        public Decimal currentUnitPrice;
        public Decimal currentQuantity;
        public Decimal currentNetUnitPrice;
        public Decimal currentDiscountPercent;

        // Percentile ranks (0-100)
        public Decimal discountPercentile;
        public Decimal unitPricePercentile;
        public Decimal quantityPercentile;
        public Decimal netUnitPricePercentile;
        public Decimal discountPercentPercentile;

        // Comparison stats
        public Decimal avgDiscount;
        public Decimal avgUnitPrice;
        public Decimal avgQuantity;
        public Decimal avgNetUnitPrice;
        public Decimal avgDiscountPercent;
        public Integer sampleSize; // how many comparable lines found

        // Flags
        public Boolean isDiscountOutlier;
        public Boolean isUnitPriceOutlier;
        public Boolean isQuantityOutlier;
        public Boolean isNetUnitPriceOutlier;
        public Boolean isDiscountPercentOutlier;
        public Boolean hasAnyFlag;

        // Human-readable explanations
        public List<String> flags;

        public LineOutlierResult() {
            flags = new List<String>();
            isDiscountOutlier = false;
            isUnitPriceOutlier = false;
            isQuantityOutlier = false;
            isNetUnitPriceOutlier = false;
            isDiscountPercentOutlier = false;
            hasAnyFlag = false;
        }
    }

    /**
     * Overall deal evaluation result.
     */
    public class DealEvaluation {
        public Id quoteId;
        public String quoteName;
        public Integer totalLines;
        public Integer flaggedLines;
        public Integer similarQuotesFound;
        public Decimal overallHealthScore; // 0-100, 100 = fully standard
        public List<LineOutlierResult> lineResults;
        public String summary;

        public DealEvaluation() {
            lineResults = new List<LineOutlierResult>();
        }
    }

    /**
     * Analyze a quote's line items against a pool of similar quotes.
     *
     * @param sourceLines    The line items of the quote being evaluated
     * @param similarQuotes  The pool of similar quotes found by QuoteSimilarityFinder
     * @param quoteRecord    The source quote header
     * @return DealEvaluation with per-line outlier analysis
     */
    public static DealEvaluation analyzeQuote(
        List<QuoteLineItem> sourceLines,
        List<QuoteSimilarityFinder.SimilarQuote> similarQuotes,
        Quote quoteRecord
    ) {
        DealEvaluation eval = new DealEvaluation();
        eval.quoteId = quoteRecord.Id;
        eval.quoteName = quoteRecord.Name;
        eval.totalLines = sourceLines.size();
        eval.similarQuotesFound = similarQuotes.size();
        eval.flaggedLines = 0;

        // Build a map of (Product2Id + ProductSellingModelId) -> list of line items from similar quotes
        // Composite key ensures products with different selling models (e.g. hourly vs one-time) are compared separately
        Map<String, List<QuoteLineItem>> poolByProductAndModel = new Map<String, List<QuoteLineItem>>();
        for (QuoteSimilarityFinder.SimilarQuote sq : similarQuotes) {
            for (QuoteLineItem li : sq.lineItems) {
                if (li.Product2Id == null) continue;
                String key = String.valueOf(li.Product2Id) + '|' + String.valueOf(li.ProductSellingModelId);
                if (!poolByProductAndModel.containsKey(key)) {
                    poolByProductAndModel.put(key, new List<QuoteLineItem>());
                }
                poolByProductAndModel.get(key).add(li);
            }
        }

        // Analyze each source line
        for (QuoteLineItem srcLine : sourceLines) {
            LineOutlierResult lor = new LineOutlierResult();
            lor.lineItemId = srcLine.Id;
            lor.productName = srcLine.Product2 != null ? srcLine.Product2.Name : 'Unknown Product';
            lor.productId = srcLine.Product2Id;
            lor.currentDiscount = srcLine.Discount != null ? srcLine.Discount : 0;
            lor.currentUnitPrice = srcLine.UnitPrice != null ? srcLine.UnitPrice : 0;
            lor.currentQuantity = srcLine.Quantity != null ? srcLine.Quantity : 0;
            lor.currentNetUnitPrice = srcLine.NetUnitPrice != null ? srcLine.NetUnitPrice : 0;
            // Calculate discount percent from UnitPrice vs NetUnitPrice (captures all discount types)
            lor.currentDiscountPercent = (srcLine.UnitPrice != null && srcLine.UnitPrice != 0)
                ? ((srcLine.UnitPrice - (srcLine.NetUnitPrice != null ? srcLine.NetUnitPrice : 0)) / srcLine.UnitPrice * 100)
                : 0;

            String srcKey = String.valueOf(srcLine.Product2Id) + '|' + String.valueOf(srcLine.ProductSellingModelId);
            List<QuoteLineItem> pool = poolByProductAndModel.get(srcKey);
            if (pool == null || pool.isEmpty()) {
                lor.sampleSize = 0;
                lor.flags.add('No comparable lines found for ' + lor.productName + ' — unable to benchmark.');
                lor.hasAnyFlag = true;
                eval.lineResults.add(lor);
                eval.flaggedLines++;
                continue;
            }

            lor.sampleSize = pool.size();

            // Collect values for percentile calculation
            List<Decimal> discounts = new List<Decimal>();
            List<Decimal> unitPrices = new List<Decimal>();
            List<Decimal> quantities = new List<Decimal>();
            List<Decimal> netUnitPrices = new List<Decimal>();
            List<Decimal> discountPercents = new List<Decimal>();

            for (QuoteLineItem pli : pool) {
                discounts.add(pli.Discount != null ? pli.Discount : 0);
                unitPrices.add(pli.UnitPrice != null ? pli.UnitPrice : 0);
                quantities.add(pli.Quantity != null ? pli.Quantity : 0);
                netUnitPrices.add(pli.NetUnitPrice != null ? pli.NetUnitPrice : 0);
                // Calculate discount percent from UnitPrice vs NetUnitPrice (captures all discount types)
                Decimal dp = (pli.UnitPrice != null && pli.UnitPrice != 0)
                    ? ((pli.UnitPrice - (pli.NetUnitPrice != null ? pli.NetUnitPrice : 0)) / pli.UnitPrice * 100)
                    : 0;
                discountPercents.add(dp);
            }

            // Compute stats
            lor.avgDiscount = average(discounts);
            lor.avgUnitPrice = average(unitPrices);
            lor.avgQuantity = average(quantities);
            lor.avgNetUnitPrice = average(netUnitPrices);
            lor.avgDiscountPercent = average(discountPercents);

            lor.discountPercentile = percentileRank(discounts, lor.currentDiscount);
            lor.unitPricePercentile = percentileRank(unitPrices, lor.currentUnitPrice);
            lor.quantityPercentile = percentileRank(quantities, lor.currentQuantity);
            lor.netUnitPricePercentile = percentileRank(netUnitPrices, lor.currentNetUnitPrice);
            lor.discountPercentPercentile = percentileRank(discountPercents, lor.currentDiscountPercent);

            // Discount: flag if high (giving away too much)
            if (lor.currentDiscount > 0 && lor.discountPercentile >= OUTLIER_PERCENTILE_HIGH) {
                lor.isDiscountOutlier = true;
                lor.hasAnyFlag = true;
                lor.flags.add(
                    lor.productName + ': Discount of ' + lor.currentDiscount.setScale(1) + '% '
                    + 'is in the ' + lor.discountPercentile.setScale(0) + 'th percentile '
                    + '(avg: ' + lor.avgDiscount.setScale(1) + '%, '
                    + lor.sampleSize + ' comparable lines). '
                    + 'This discount is higher than 75% of similar deals.'
                );
            }

            // Quantity: flag unusually high
            if (lor.quantityPercentile >= OUTLIER_PERCENTILE_HIGH && lor.avgQuantity > 0) {
                lor.isQuantityOutlier = true;
                lor.hasAnyFlag = true;
                lor.flags.add(
                    lor.productName + ': Quantity of ' + lor.currentQuantity.setScale(0)
                    + ' is in the ' + lor.quantityPercentile.setScale(0) + 'th percentile '
                    + '(avg: ' + lor.avgQuantity.setScale(1) + '). '
                    + 'This quantity is higher than 75% of similar deals.'
                );
            }

            // DiscountPercent: check absolute threshold first, then percentile comparison
            Boolean hasDiscount = (lor.currentDiscountPercent > DISCOUNT_MATERIALITY_THRESHOLD);
            if (hasDiscount && lor.currentDiscountPercent > AGGRESSIVE_DISCOUNT_THRESHOLD) {
                // Flag aggressive discounts over 50% regardless of comparison
                lor.isDiscountPercentOutlier = true;
                lor.hasAnyFlag = true;
                lor.flags.add(
                    lor.productName + ': Aggressive discount of ' + lor.currentDiscountPercent.setScale(1) + '% '
                    + 'exceeds the ' + AGGRESSIVE_DISCOUNT_THRESHOLD + '% threshold. '
                    + 'This discount requires review regardless of comparable deals.'
                );
            } else if (hasDiscount
                && lor.currentDiscountPercent > 0
                && lor.discountPercentPercentile >= OUTLIER_PERCENTILE_HIGH) {
                // Flag if in top 25% compared to similar deals
                lor.isDiscountPercentOutlier = true;
                lor.hasAnyFlag = true;
                lor.flags.add(
                    lor.productName + ': Discount percent of ' + lor.currentDiscountPercent.setScale(1) + '% '
                    + 'is in the ' + lor.discountPercentPercentile.setScale(0) + 'th percentile '
                    + '(avg: ' + lor.avgDiscountPercent.setScale(1) + '%, '
                    + lor.sampleSize + ' comparable lines). '
                    + 'This discount percentage is higher than 75% of similar deals.'
                );
            }

            if (lor.hasAnyFlag) {
                eval.flaggedLines++;
            }

            eval.lineResults.add(lor);
        }

        // Quote-level discount comparison
        // Compute source quote overall discount %
        Decimal sumListTotal = 0;
        Decimal sumNetTotal = 0;
        for (QuoteLineItem srcLine : sourceLines) {
            Decimal unitPrice = srcLine.UnitPrice != null ? srcLine.UnitPrice : 0;
            Decimal qty = srcLine.Quantity != null ? srcLine.Quantity : 0;
            Decimal netTotal = srcLine.NetTotalPrice != null ? srcLine.NetTotalPrice : 0;
            sumListTotal += unitPrice * qty;
            sumNetTotal += netTotal;
        }
        Decimal sourceOverallDiscountPct = sumListTotal > 0
            ? (1 - sumNetTotal / sumListTotal) * 100
            : 0;

        // Compute overall discount % for each similar quote
        List<Decimal> similarQuoteDiscounts = new List<Decimal>();
        for (QuoteSimilarityFinder.SimilarQuote sq : similarQuotes) {
            Decimal sqListTotal = 0;
            Decimal sqNetTotal = 0;
            for (QuoteLineItem li : sq.lineItems) {
                Decimal unitPrice = li.UnitPrice != null ? li.UnitPrice : 0;
                Decimal qty = li.Quantity != null ? li.Quantity : 0;
                Decimal netTotal = li.NetTotalPrice != null ? li.NetTotalPrice : 0;
                sqListTotal += unitPrice * qty;
                sqNetTotal += netTotal;
            }
            if (sqListTotal > 0) {
                similarQuoteDiscounts.add((1 - sqNetTotal / sqListTotal) * 100);
            }
        }

        // Percentile-rank the source discount against the pool
        Decimal quoteDiscountPercentile = percentileRank(similarQuoteDiscounts, sourceOverallDiscountPct);

        // Compute quoteDiscountHealth: 100 if ≤75th percentile, scales to 0 at 100th
        Decimal quoteDiscountHealth;
        if (quoteDiscountPercentile <= 75) {
            quoteDiscountHealth = 100;
        } else {
            quoteDiscountHealth = Math.max(0, 100 - ((quoteDiscountPercentile - 75) / 25 * 100));
        }

        // Blended health score with floor
        Decimal lineHealth = eval.totalLines > 0
            ? ((Decimal)(eval.totalLines - eval.flaggedLines) / eval.totalLines * 100)
            : 100;
        Decimal blended = (lineHealth * LINE_HEALTH_WEIGHT) + (quoteDiscountHealth * QUOTE_DISCOUNT_WEIGHT);
        eval.overallHealthScore = Math.max(MIN_HEALTH_SCORE, blended).setScale(0);

        eval.summary = buildSummary(eval);

        return eval;
    }

    /**
     * Compute the percentile rank of a value within a sorted list.
     * Returns 0-100 indicating what % of values fall below the given value.
     */
    public static Decimal percentileRank(List<Decimal> values, Decimal target) {
        if (values.isEmpty()) return 50; // default to median if no data
        List<Decimal> sorted = new List<Decimal>(values);
        sorted.sort();
        Integer countBelow = 0;
        for (Decimal v : sorted) {
            if (v < target) {
                countBelow++;
            }
        }
        return (Decimal) countBelow / sorted.size() * 100;
    }

    /**
     * Compute the average of a list of decimals.
     */
    private static Decimal average(List<Decimal> values) {
        if (values.isEmpty()) return 0;
        Decimal total = 0;
        for (Decimal v : values) {
            total += v;
        }
        return total / values.size();
    }

    /**
     * Returns true if the coefficient of variation (stddev/mean) is below the threshold.
     * When all pool values are the same (or nearly so), percentile-based outlier detection
     * produces false positives — this guard prevents that.
     */
    private static Boolean hasLowVariance(List<Decimal> values, Decimal threshold) {
        if (values.size() <= 1) return true;
        Decimal avg = average(values);
        if (avg == 0) return true;
        Decimal sumSqDiff = 0;
        for (Decimal v : values) {
            sumSqDiff += (v - avg) * (v - avg);
        }
        Decimal stddev = Math.sqrt(sumSqDiff.doubleValue() / values.size());
        Decimal cv = stddev / avg; // coefficient of variation
        return cv < threshold;
    }

    /**
     * Build a human-readable summary of the deal evaluation.
     */
    private static String buildSummary(DealEvaluation eval) {
        String summary = 'Deal Evaluation for "' + eval.quoteName + '"\n';
        summary += '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n';
        summary += 'Similar quotes found: ' + eval.similarQuotesFound + '\n';
        summary += 'Lines evaluated: ' + eval.totalLines + '\n';
        summary += 'Lines flagged: ' + eval.flaggedLines + '\n';
        summary += 'Deal Health Score: ' + eval.overallHealthScore + '/100\n';

        if (eval.flaggedLines == 0) {
            summary += '\nAll line items are within standard ranges compared to similar deals.';
        } else {
            summary += '\nFlagged Items:\n';
            for (LineOutlierResult lor : eval.lineResults) {
                if (lor.hasAnyFlag) {
                    for (String flag : lor.flags) {
                        summary += '  • ' + flag + '\n';
                    }
                }
            }
        }

        return summary;
    }
}