/**
 * Invocable action for the Revenue Quote Management agent.
 * Adds a NEW catalog product into a quote's ramped segments by delegating to
 * QuoteRampController.addProductToRampSegments (ramps-project).
 *
 * Agent Script / Builder target: apex://AddProductToRampSegmentsAction
 */
public with sharing class AddProductToRampSegmentsAction {
    @InvocableMethod(
        label='Add Product To Ramp Segments'
        description='Adds a catalog product to a quote\'s ramped segments, under the bundle in each segment when a bundle there allows it. Resolves the product by Id, product code, or name, and inserts it into every ramped segment (or only the segment numbers you specify). The quote must already be ramped.'
    )
    public static List<Result> addProduct(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request req : requests) {
            results.add(build(req));
        }
        return results;
    }

    private static Result build(Request req) {
        Result r = new Result();
        try {
            if (req == null || String.isBlank(req.quoteId)) {
                r.success = false;
                r.errorMessage = 'Quote Id is required.';
                return r;
            }
            if (String.isBlank(req.product)) {
                r.success = false;
                r.errorMessage = 'A product Id, product code, or product name is required.';
                return r;
            }

            Decimal qty = parseQuantity(req.quantity);

            // One-time products default to segment 1 only (an explicit segment list is honoured).
            String segmentsNote = '';
            if (String.isBlank(req.segmentNumbersJson) && isOneTimeProduct(req.quoteId, req.product)) {
                req.segmentNumbersJson = '[1]';
                segmentsNote = ' One-time product, so it was added to segment 1 only.';
            }

            // Bundle components go UNDER each segment's bundle (QuoteLineRelationship in the same graph).
            if (req.addAsBundleComponent != false) {
                BundleComponentService.RampAddResult bundled = BundleComponentService.addToRampSegments(
                    (Id) req.quoteId,
                    req.product,
                    String.isBlank(req.quantity) ? null : qty,
                    req.segmentNumbersJson
                );
                if (bundled.handled) {
                    r.success = true;
                    r.message = bundled.message + segmentsNote;
                    return r;
                }
            }

            QuoteRampController.AddProductResult res = QuoteRampController.addProductToRampSegments(
                (Id) req.quoteId,
                req.product,
                qty,
                req.segmentNumbersJson
            );

            r.success = true;
            r.message = res != null && String.isNotBlank(res.message)
                ? res.message
                : 'Product added to the ramp segments.';
            r.message += segmentsNote;
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not add the product to the ramp segments: ' + e.getMessage();
        }
        return r;
    }

    /** True when every active price book entry for the product in the quote's price book uses a one-time selling model. */
    @TestVisible
    private static Boolean isOneTimeProduct(String quoteId, String productIdentifier) {
        try {
            Product2 p = BundleComponentService.resolveProduct(productIdentifier);
            if (p == null) return false;
            Quote q = [SELECT Pricebook2Id FROM Quote WHERE Id = :quoteId LIMIT 1];
            List<PricebookEntry> pbes = [
                SELECT ProductSellingModel.SellingModelType
                FROM PricebookEntry
                WHERE Product2Id = :p.Id AND Pricebook2Id = :q.Pricebook2Id AND IsActive = true
            ];
            if (pbes.isEmpty()) return false;
            for (PricebookEntry e : pbes) {
                if (e.ProductSellingModel == null || e.ProductSellingModel.SellingModelType != 'OneTime') return false;
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private static Decimal parseQuantity(String raw) {
        if (String.isBlank(raw)) {
            return 1;
        }
        try {
            Decimal q = Decimal.valueOf(raw.trim());
            return q > 0 ? q : 1;
        } catch (Exception e) {
            return 1;
        }
    }

    public class Request {
        @InvocableVariable(
            label='Quote Id'
            description='Salesforce Quote record Id (15 or 18 characters). On a Quote record page, use the current record Id.'
            required=true
        )
        public String quoteId;

        @InvocableVariable(
            label='Product'
            description='The product to add: a Product2 Id, a PricebookEntry Id, an exact product code, or a product name (matched against the catalog). If the name is ambiguous, the action returns the candidate names so you can ask the user to pick one.'
            required=true
        )
        public String product;

        @InvocableVariable(
            label='Quantity'
            description='Optional quantity for the added line. Defaults to 1 when blank.'
        )
        public String quantity;

        @InvocableVariable(
            label='Segment Numbers JSON'
            description='Optional. JSON array of 1-based ramp segment numbers to add the product to, e.g. [2,3]. Omit or leave blank to add the product to every ramped segment.'
        )
        public String segmentNumbersJson;

        @InvocableVariable(
            label='Add As Bundle Component'
            description='Optional, defaults to true. When a segment contains a bundle that allows this product (for example an optional add-on or expert service of a Starter bundle), the product is added UNDER that bundle in each segment. Set to false only when the user explicitly wants a separate standalone line.'
        )
        public Boolean addAsBundleComponent;
    }

    public class Result {
        @InvocableVariable(
            label='Success'
            description='True if the product was added (or was already present) without errors.'
        )
        public Boolean success;

        @InvocableVariable(
            label='Message'
            description='Confirmation message describing what was added. Populated when success is true.'
        )
        public String message;

        @InvocableVariable(
            label='Error Message'
            description='Populated when success is false. Surface this to the user.'
        )
        public String errorMessage;
    }
}