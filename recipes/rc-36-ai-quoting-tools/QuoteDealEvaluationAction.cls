/**
 * Agentforce custom action that evaluates a Revenue Cloud quote against
 * similar historical quotes and flags non-standard line items.
 *
 * Invoked by the agent when a user asks to "evaluate my deal".
 * Input: Quote Id
 * Output: Structured deal evaluation summary with outlier flags.
 *
 * Orchestrates QuoteSimilarityFinder and QuoteOutlierDetector.
 * The source quote and line items are loaded once here and passed into
 * the finder to avoid duplicate SOQL queries.
 */
public with sharing class QuoteDealEvaluationAction {

    /**
     * Input wrapper for the invocable action.
     */
    public class EvaluationRequest {
        @InvocableVariable(label='Quote Id' description='The Id of the Quote to evaluate' required=true)
        public Id quoteId;
    }

    /**
     * Output wrapper for the invocable action.
     */
    public class EvaluationResponse {
        @InvocableVariable(label='Evaluation Summary' description='Human-readable summary of the deal evaluation')
        public String summary;

        @InvocableVariable(label='Deal Health Score' description='Score from 0-100 indicating how standard the deal is (100 = fully standard)')
        public Decimal healthScore;

        @InvocableVariable(label='Similar Quotes Found' description='Number of similar quotes used for comparison')
        public Integer similarQuotesFound;

        @InvocableVariable(label='Lines Evaluated' description='Total number of line items evaluated')
        public Integer linesEvaluated;

        @InvocableVariable(label='Lines Flagged' description='Number of line items flagged as outliers')
        public Integer linesFlagged;

        @InvocableVariable(label='Flagged Details' description='Detailed list of flags for non-standard line items')
        public String flaggedDetails;

        @InvocableVariable(label='Recommendations' description='Actionable suggestions to bring the deal in line with standard patterns')
        public String recommendations;

        @InvocableVariable(label='Complementary Products' description='Up to 3 products frequently sold alongside the current product mix but not on this quote')
        public String complementaryProducts;

        @InvocableVariable(label='Is Success' description='Whether the evaluation completed successfully')
        public Boolean isSuccess;

        @InvocableVariable(label='Error Message' description='Error message if the evaluation failed')
        public String errorMessage;
    }

    @InvocableMethod(
        label='Evaluate Quote Deal'
        description='Analyzes a Revenue Cloud quote against similar historical quotes to identify non-standard line items, unusual discounts, and pricing outliers. Use this when a user asks to evaluate their deal, check their quote, or assess deal health.'
    )
    public static List<EvaluationResponse> evaluateDeal(List<EvaluationRequest> requests) {
        List<EvaluationResponse> responses = new List<EvaluationResponse>();

        for (EvaluationRequest req : requests) {
            EvaluationResponse resp = new EvaluationResponse();
            try {
                // Validate the quote exists
                List<Quote> quotes = [
                    SELECT Id, Name, TotalPrice, RLM_TermMonths__c
                    FROM Quote
                    WHERE Id = :req.quoteId
                    LIMIT 1
                ];

                if (quotes.isEmpty()) {
                    resp.isSuccess = false;
                    resp.errorMessage = 'Quote not found with Id: ' + req.quoteId;
                    responses.add(resp);
                    continue;
                }

                Quote sourceQuote = quotes[0];

                // Load source line items once — passed into the finder to avoid duplicate SOQL
                List<QuoteLineItem> sourceLines = [
                    SELECT Id, Product2Id, Product2.Name, ProductSellingModelId, Quantity, UnitPrice,
                           Discount, DiscountAmount, TotalPrice, NetUnitPrice, NetTotalPrice
                    FROM QuoteLineItem
                    WHERE QuoteId = :req.quoteId
                ];

                if (sourceLines.isEmpty()) {
                    resp.isSuccess = true;
                    resp.summary = 'Quote "' + sourceQuote.Name + '" has no line items to evaluate.';
                    resp.healthScore = 100;
                    resp.similarQuotesFound = 0;
                    resp.linesEvaluated = 0;
                    resp.linesFlagged = 0;
                    resp.flaggedDetails = '';
                    responses.add(resp);
                    continue;
                }

                // Step 1: Find similar quotes (source quote + lines passed in to avoid re-query)
                List<QuoteSimilarityFinder.SimilarQuote> similarQuotes =
                    QuoteSimilarityFinder.findSimilarQuotes(sourceQuote, sourceLines);

                if (similarQuotes.isEmpty()) {
                    resp.isSuccess = true;
                    resp.summary = 'Quote "' + sourceQuote.Name + '": No similar quotes found in the system to benchmark against. '
                        + 'This could mean the product mix, term, or price is unique. '
                        + 'Unable to provide an outlier analysis.';
                    resp.healthScore = null;
                    resp.similarQuotesFound = 0;
                    resp.linesEvaluated = sourceLines.size();
                    resp.linesFlagged = 0;
                    resp.flaggedDetails = '';
                    resp.complementaryProducts = '';
                    responses.add(resp);
                    continue;
                }

                // Step 2: Run outlier analysis
                QuoteOutlierDetector.DealEvaluation evaluation =
                    QuoteOutlierDetector.analyzeQuote(sourceLines, similarQuotes, sourceQuote);

                // Step 3: Build response
                resp.isSuccess = true;
                resp.summary = evaluation.summary;
                resp.healthScore = evaluation.overallHealthScore;
                resp.similarQuotesFound = evaluation.similarQuotesFound;
                resp.linesEvaluated = evaluation.totalLines;
                resp.linesFlagged = evaluation.flaggedLines;
                resp.flaggedDetails = buildFlaggedDetails(evaluation);
                resp.recommendations = buildRecommendations(evaluation);
                resp.complementaryProducts = buildComplementaryProducts(sourceLines, similarQuotes);

            } catch (Exception e) {
                resp.isSuccess = false;
                resp.errorMessage = 'Error evaluating deal: ' + e.getMessage();
            }

            responses.add(resp);
        }

        return responses;
    }

    /**
     * Build a detailed breakdown of all flagged line items.
     */
    private static String buildFlaggedDetails(QuoteOutlierDetector.DealEvaluation evaluation) {
        String details = '';
        for (QuoteOutlierDetector.LineOutlierResult lor : evaluation.lineResults) {
            // Only show genuinely flagged lines
            if (!lor.hasAnyFlag) continue;

            details += '--- ' + lor.productName + ' ---\n';

            // Show NetUnitPrice and discount context for flagged lines with comparison data
            if (lor.sampleSize > 0 && lor.currentUnitPrice != lor.currentNetUnitPrice) {
                details += '  NetUnitPrice: $' + String.valueOf(lor.currentNetUnitPrice.setScale(2))
                    + ' (avg: $' + lor.avgNetUnitPrice.setScale(2)
                    + ' across ' + lor.sampleSize + ' comparable lines)\n';
                details += '  Discount: ' + lor.currentDiscountPercent.setScale(1) + '%'
                    + ' (avg: ' + lor.avgDiscountPercent.setScale(1) + '%'
                    + ' across similar deals)\n';
            }

            // Show quantity outliers
            if (lor.isQuantityOutlier) {
                details += '  ⚠ Quantity: ' + String.valueOf(lor.currentQuantity.setScale(0))
                    + ' (typical avg: ' + lor.avgQuantity.setScale(1) + ', '
                    + lor.quantityPercentile.setScale(0) + 'th percentile)\n';
            }

            if (lor.sampleSize == 0) {
                details += '  ⚠ No comparable lines found for this product — unable to benchmark.\n';
            }

            details += '\n';
        }
        return details.trim();
    }

    /**
     * Build actionable recommendations based on flagged outliers.
     */
    private static String buildRecommendations(QuoteOutlierDetector.DealEvaluation evaluation) {
        List<String> recs = new List<String>();

        for (QuoteOutlierDetector.LineOutlierResult lor : evaluation.lineResults) {
            if (!lor.hasAnyFlag) continue;

            if (lor.isDiscountOutlier && lor.avgDiscount != null) {
                Decimal suggestedDiscount = lor.avgDiscount.setScale(1);
                recs.add('Consider reducing the discount on "' + lor.productName
                    + '" from ' + lor.currentDiscount.setScale(1) + '% closer to the typical '
                    + suggestedDiscount + '%. '
                    + 'This discount is higher than ' + lor.discountPercentile.setScale(0)
                    + '% of similar deals.');
            }

            if (lor.isQuantityOutlier && lor.avgQuantity != null) {
                recs.add('The quantity for "' + lor.productName
                    + '" (' + String.valueOf(lor.currentQuantity.setScale(0))
                    + ') is unusually high compared to the typical '
                    + lor.avgQuantity.setScale(1)
                    + '. Verify the quantity is correct and consider volume-based pricing.');
            }

            if (lor.isDiscountPercentOutlier && lor.avgDiscountPercent != null) {
                recs.add('Consider reducing the discount on "' + lor.productName
                    + '" from ' + lor.currentDiscountPercent.setScale(1) + '% closer to the typical '
                    + lor.avgDiscountPercent.setScale(1) + '%. '
                    + 'This results in a NetUnitPrice of $' + String.valueOf(lor.currentNetUnitPrice.setScale(2))
                    + ' vs the typical $' + lor.avgNetUnitPrice.setScale(2) + ' across similar deals.');
            }

            if (lor.sampleSize == 0) {
                recs.add('"' + lor.productName
                    + '" has no comparable lines in similar deals. Consider getting additional approval for this product\'s pricing.');
            }
        }

        if (recs.isEmpty()) {
            return 'No action needed — all line items are within standard ranges.';
        }

        String result = '';
        for (Integer i = 0; i < recs.size(); i++) {
            result += (i + 1) + '. ' + recs[i] + '\n';
        }
        return result.trim();
    }

    /**
     * Find up to 3 complementary products using a two-tier approach:
     * 1. First try to find products from similar quotes (context-aware)
     * 2. If none found, fall back to top-selling products from entire catalog (last 12 months)
     */
    private static String buildComplementaryProducts(
        List<QuoteLineItem> sourceLines,
        List<QuoteSimilarityFinder.SimilarQuote> similarQuotes
    ) {
        // Try similar quotes first (context-aware recommendations)
        List<ProductFrequency> recommendations = findComplementaryFromSimilar(sourceLines, similarQuotes);
        String label = 'Complementary products from similar deals';
        Boolean isSimilarBased = true;

        // Fallback to catalog-wide if insufficient
        if (recommendations.isEmpty()) {
            recommendations = findTopSellingProducts(sourceLines);
            label = 'Top-selling products (no similar deals found)';
            isSimilarBased = false;
        }

        // Format output
        if (recommendations.isEmpty()) {
            return 'No product recommendations available — all products in catalog are already on this quote.';
        }

        String result = label + ':\n';
        Integer count = Math.min(3, recommendations.size());
        for (Integer i = 0; i < count; i++) {
            ProductFrequency pf = recommendations[i];
            result += (i + 1) + '. ' + pf.productName;

            if (isSimilarBased && pf.percentage != null) {
                result += ' — included in ' + pf.percentage.setScale(0) + '% of similar deals ('
                    + pf.quoteCount + ' of ' + similarQuotes.size() + ' quotes)';
            } else {
                result += ' — sold on ' + pf.quoteCount + ' quotes in the last 12 months';
            }
            result += '\n';
        }
        return result.trim();
    }

    /**
     * Find complementary products from similar quotes.
     * Returns products that appear in similar quotes but not on the source quote.
     */
    private static List<ProductFrequency> findComplementaryFromSimilar(
        List<QuoteLineItem> sourceLines,
        List<QuoteSimilarityFinder.SimilarQuote> similarQuotes
    ) {
        // Collect product IDs already on the source quote
        Set<Id> sourceProductIds = new Set<Id>();
        for (QuoteLineItem li : sourceLines) {
            if (li.Product2Id != null) {
                sourceProductIds.add(li.Product2Id);
            }
        }

        // Count how many similar quotes each non-source product appears in
        Map<Id, Integer> productQuoteCount = new Map<Id, Integer>();
        Map<Id, String> productNames = new Map<Id, String>();

        for (QuoteSimilarityFinder.SimilarQuote sq : similarQuotes) {
            Set<Id> seenInThisQuote = new Set<Id>();
            for (QuoteLineItem li : sq.lineItems) {
                if (li.Product2Id == null) continue;
                if (sourceProductIds.contains(li.Product2Id)) continue;
                if (seenInThisQuote.contains(li.Product2Id)) continue;

                seenInThisQuote.add(li.Product2Id);

                if (!productQuoteCount.containsKey(li.Product2Id)) {
                    productQuoteCount.put(li.Product2Id, 0);
                }
                productQuoteCount.put(li.Product2Id, productQuoteCount.get(li.Product2Id) + 1);

                if (li.Product2 != null && li.Product2.Name != null) {
                    productNames.put(li.Product2Id, li.Product2.Name);
                }
            }
        }

        if (productQuoteCount.isEmpty()) {
            return new List<ProductFrequency>();
        }

        // Sort by frequency descending and return top products
        List<ProductFrequency> freqs = new List<ProductFrequency>();
        for (Id prodId : productQuoteCount.keySet()) {
            ProductFrequency pf = new ProductFrequency();
            pf.productId = prodId;
            pf.productName = productNames.containsKey(prodId) ? productNames.get(prodId) : 'Unknown';
            pf.quoteCount = productQuoteCount.get(prodId);
            pf.percentage = (Decimal) pf.quoteCount / similarQuotes.size() * 100;
            freqs.add(pf);
        }
        freqs.sort(new ProductFrequencyComparator());

        return freqs;
    }

    /**
     * Find top-selling products from the entire catalog (last 12 months).
     * Excludes products already on the source quote.
     * Used as fallback when similar quotes don't yield recommendations.
     */
    private static List<ProductFrequency> findTopSellingProducts(List<QuoteLineItem> sourceLines) {
        // Collect products already on source quote
        Set<Id> sourceProductIds = new Set<Id>();
        for (QuoteLineItem li : sourceLines) {
            if (li.Product2Id != null) {
                sourceProductIds.add(li.Product2Id);
            }
        }

        // Query all quote line items from last 12 months, grouped by product
        Date twelveMonthsAgo = Date.today().addMonths(-12);
        List<AggregateResult> results = [
            SELECT Product2Id, Product2.Name, COUNT(Id) frequency
            FROM QuoteLineItem
            WHERE Quote.CreatedDate >= :twelveMonthsAgo
              AND Product2Id != NULL
              AND Product2Id NOT IN :sourceProductIds
            GROUP BY Product2Id, Product2.Name
            ORDER BY COUNT(Id) DESC
            LIMIT 5
        ];

        // Convert to ProductFrequency objects
        List<ProductFrequency> freqs = new List<ProductFrequency>();
        for (AggregateResult ar : results) {
            ProductFrequency pf = new ProductFrequency();
            pf.productId = (Id) ar.get('Product2Id');
            pf.productName = (String) ar.get('Name');
            pf.quoteCount = (Integer) ar.get('frequency');
            pf.percentage = null; // No percentage for catalog-wide (different denominator)
            freqs.add(pf);
        }

        return freqs;
    }

    private class ProductFrequency {
        public Id productId;
        public String productName;
        public Integer quoteCount;
        public Decimal percentage;
    }

    private class ProductFrequencyComparator implements Comparator<ProductFrequency> {
        public Integer compare(ProductFrequency a, ProductFrequency b) {
            if (a.quoteCount > b.quoteCount) return -1;
            if (a.quoteCount < b.quoteCount) return 1;
            return 0;
        }
    }
}