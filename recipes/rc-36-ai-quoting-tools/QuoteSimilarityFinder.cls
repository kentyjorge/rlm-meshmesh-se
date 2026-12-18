/**
 * Finds quotes similar to a given quote based on:
 * 1. Product mix overlap (Jaccard similarity)
 * 2. Term length proximity (±6 month window)
 * 3. Total price band (±25%)
 *
 * Designed for Revenue Cloud orgs using Quote/QuoteLineItem.
 * The source quote and its line items are passed in by the caller to avoid
 * duplicate SOQL when the caller has already loaded them.
 */
public with sharing class QuoteSimilarityFinder {

    // Configurable thresholds
    private static final Integer MIN_PRODUCT_OVERLAP = 3; // at least 3 shared products
    private static final Integer TERM_WINDOW_MONTHS = 6;
    private static final Decimal PRICE_BAND_PERCENT = 0.25; // ±25%

    /**
     * Wrapper holding a matched quote and its similarity scores.
     */
    public class SimilarQuote {
        public Quote quoteRecord;
        public List<QuoteLineItem> lineItems;
        public Decimal jaccardScore;    // 0.0 - 1.0
        public Decimal termDelta;       // absolute month difference
        public Decimal priceDelta;      // absolute % difference
        public Decimal compositeScore;  // weighted composite

        public SimilarQuote() {}
    }

    /**
     * Find quotes similar to the provided source quote.
     * The caller is responsible for loading the source quote and its line items
     * before calling this method — this avoids duplicate SOQL queries.
     *
     * @param sourceQuote  The source quote header (already loaded by the caller)
     * @param sourceLines  The source quote's line items (already loaded by the caller)
     * @return List of SimilarQuote wrappers sorted by composite score descending
     */
    public static List<SimilarQuote> findSimilarQuotes(
        Quote sourceQuote,
        List<QuoteLineItem> sourceLines
    ) {
        // Build source product set
        Set<Id> sourceProductIds = new Set<Id>();
        for (QuoteLineItem li : sourceLines) {
            if (li.Product2Id != null) {
                sourceProductIds.add(li.Product2Id);
            }
        }

        if (sourceProductIds.isEmpty()) {
            return new List<SimilarQuote>();
        }

        // Query candidate quotes: those that have at least one matching product
        // Exclude the source quote itself
        Set<Id> candidateQuoteIds = new Set<Id>();
        for (QuoteLineItem li : [
            SELECT QuoteId
            FROM QuoteLineItem
            WHERE Product2Id IN :sourceProductIds
              AND QuoteId != :sourceQuote.Id
        ]) {
            candidateQuoteIds.add(li.QuoteId);
        }

        if (candidateQuoteIds.isEmpty()) {
            return new List<SimilarQuote>();
        }

        // Load candidate quote headers
        Map<Id, Quote> candidateQuotes = new Map<Id, Quote>([
            SELECT Id, Name, TotalPrice, RLM_TermMonths__c
            FROM Quote
            WHERE Id IN :candidateQuoteIds
        ]);

        // Load all line items for candidates in one query
        Map<Id, List<QuoteLineItem>> candidateLines = new Map<Id, List<QuoteLineItem>>();
        for (QuoteLineItem li : [
            SELECT Id, QuoteId, Product2Id, Product2.Name, ProductSellingModelId, Quantity, UnitPrice,
                   Discount, DiscountAmount, TotalPrice, NetUnitPrice, NetTotalPrice
            FROM QuoteLineItem
            WHERE QuoteId IN :candidateQuoteIds
        ]) {
            if (!candidateLines.containsKey(li.QuoteId)) {
                candidateLines.put(li.QuoteId, new List<QuoteLineItem>());
            }
            candidateLines.get(li.QuoteId).add(li);
        }

        // Score each candidate
        List<SimilarQuote> results = new List<SimilarQuote>();

        for (Id candId : candidateQuotes.keySet()) {
            Quote candQuote = candidateQuotes.get(candId);
            List<QuoteLineItem> candLineItems = candidateLines.containsKey(candId)
                ? candidateLines.get(candId)
                : new List<QuoteLineItem>();

            // Product mix: Jaccard similarity
            Set<Id> candProductIds = new Set<Id>();
            for (QuoteLineItem li : candLineItems) {
                if (li.Product2Id != null) {
                    candProductIds.add(li.Product2Id);
                }
            }
            Set<Id> intersection = new Set<Id>(sourceProductIds);
            intersection.retainAll(candProductIds);
            Integer overlapCount = intersection.size();

            if (overlapCount < MIN_PRODUCT_OVERLAP) {
                continue; // not enough product overlap
            }

            // Still compute Jaccard for scoring purposes (used in composite score)
            Decimal jaccard = computeJaccard(sourceProductIds, candProductIds);

            // Term proximity
            Decimal sourceTerm = sourceQuote.RLM_TermMonths__c != null ? sourceQuote.RLM_TermMonths__c : 0;
            Decimal candTerm = candQuote.RLM_TermMonths__c != null ? candQuote.RLM_TermMonths__c : 0;
            Decimal termDelta = Math.abs(sourceTerm - candTerm);

            // Price band
            Decimal sourcePrice = sourceQuote.TotalPrice != null ? sourceQuote.TotalPrice : 0;
            Decimal candPrice = candQuote.TotalPrice != null ? candQuote.TotalPrice : 0;
            Decimal priceDelta = 0;
            if (sourcePrice != 0) {
                priceDelta = Math.abs(candPrice - sourcePrice) / Math.abs(sourcePrice);
            }

            // Term proximity and price band are reflected in the composite score
            // but do not eliminate candidates. Only absolute product overlap filters.

            // Composite score: weighted blend (product mix 50%, term 25%, price 25%)
            // Normalize term and price deltas to 0-1 scores (1 = perfect match)
            Decimal termScore = TERM_WINDOW_MONTHS > 0
                ? Math.max(0, 1 - (termDelta / TERM_WINDOW_MONTHS))
                : 1;
            Decimal priceScore = PRICE_BAND_PERCENT > 0
                ? Math.max(0, 1 - (priceDelta / PRICE_BAND_PERCENT))
                : 1;
            Decimal composite = (jaccard * 0.50) + (termScore * 0.25) + (priceScore * 0.25);

            SimilarQuote sq = new SimilarQuote();
            sq.quoteRecord = candQuote;
            sq.lineItems = candLineItems;
            sq.jaccardScore = jaccard;
            sq.termDelta = termDelta;
            sq.priceDelta = priceDelta;
            sq.compositeScore = composite;
            results.add(sq);
        }

        // Sort by composite score descending
        results.sort(new SimilarQuoteComparator());

        return results;
    }

    /**
     * Jaccard similarity: |A ∩ B| / |A ∪ B|
     */
    public static Decimal computeJaccard(Set<Id> setA, Set<Id> setB) {
        if (setA.isEmpty() && setB.isEmpty()) {
            return 0;
        }
        Set<Id> intersection = new Set<Id>(setA);
        intersection.retainAll(setB);
        Set<Id> unionSet = new Set<Id>(setA);
        unionSet.addAll(setB);
        return (Decimal) intersection.size() / unionSet.size();
    }

    /**
     * Comparator to sort SimilarQuote by compositeScore descending.
     */
    private class SimilarQuoteComparator implements Comparator<SimilarQuote> {
        public Integer compare(SimilarQuote a, SimilarQuote b) {
            if (a.compositeScore > b.compositeScore) return -1;
            if (a.compositeScore < b.compositeScore) return 1;
            return 0;
        }
    }
}