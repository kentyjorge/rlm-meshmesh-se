# SOW Writer (Statement of Work on a Revenue Cloud Quote)

Reference for MeshMesh. Describes the SOW Writer Salesforce DX project: what it does, its components, how it is set up, and what is still missing.
Source project: my-projects/sow-writer-project. Org alias used in the project: current-demo. API version 68.0.

## Purpose

From a Revenue Cloud Quote, a user writes a statement of work (SOW) or inserts a stored template.
Save stores the HTML on the quote (field Quote.SOW_Body__c) so Salesforce document generation can merge it into a proposal.
Export PDF saves the text and files a PDF on the quote.

## User flow

1. The user opens a Quote record page that has the sowWriter component.
2. The component loads the saved HTML from Quote.SOW_Body__c and the active SOW_Template__c records.
3. If the quote has no saved SOW, the editor opens pre-filled with every template where Default_Section__c is true (Scope of Work, Inclusions, Exclusions, Assumptions). That text is not stored until the user clicks Save or Export PDF.
4. The user picks a template in the Template combobox and clicks Insert. The template body is appended to the editor. The template's Use_For__c note shows under the combobox.
5. Bracket tokens in template text, such as [Customer Name], are replaced on the server when the templates load, using the SOW_Merge_Field__c mappings. A blank value or an unmapped label stays in brackets. A saved SOW is never re-merged.
6. Save writes the HTML to Quote.SOW_Body__c.
7. Export PDF saves the HTML, renders it to PDF with Blob.toPdf (the Visualforce renderer), files it as a ContentVersion on the quote, and opens the file preview. A blank body is rejected. Images in the editor may not render in the PDF.

## Components

### Apex
- SowWriterController (public with sharing). Queries use WITH USER_MODE. Updates are checked with Security.stripInaccessible. Errors are returned as AuraHandledException.
  - getState(quoteId), cacheable: returns the saved body plus the active templates, with merge tokens applied.
  - getTemplates(), cacheable: active templates ordered by Sort_Order__c (nulls last), then Name.
  - saveBody(quoteId, html): saves the body. If the user lacks edit access to SOW_Body__c it throws "You do not have permission to edit the statement of work."
  - exportPdf(quoteId, html): saves the body, builds the PDF, returns the ContentDocumentId. Title is "Statement of Work" plus the quote number. A blank body throws "Write a statement of work before exporting a PDF."
  - toDocument (test-visible): wraps the fragment in a minimal HTML page with basic CSS (12pt body, 18/16/14pt headings).
  - Merge logic: resolves a mapped Quote field name, either a field or one relationship hop (for example QuoteAccount.Name), checks it through describe, HTML-escapes the value, and formats dates.
- SowWriterControllerTest: 8 test methods covering saved quote state, inactive templates staying out of the list, insert-only templates staying selectable, save, PDF export, blank export rejection, token merging, and a missing quote.
- SowWriterTestData: test fixture helper. It creates its own user and assigns the SOW_Writer permission set.

### Lightning Web Component: sowWriter
- Exposed on the Lightning record page for the Quote object only. Master label "SOW Writer".
- Uses a lightning-card titled "Statement of Work", a template combobox, an Insert button, a lightning-input-rich-text editor, and Save and Export PDF buttons.
- Rich text formats allowed: bold, italic, underline, list, indent, align, link, header, clean.
- Takes recordId from the page. Without it, it shows "Open this component on a quote."

### Objects and fields
- Quote.SOW_Body__c: rich text (Html), 131072 characters, label "Statement of Work". Help text says document generation reads it as the SowBody token.
- SOW_Template__c (label "SOW Template", name field "Template Name"):
  - Body__c: rich text, 131072 characters.
  - Active__c: checkbox, default true (label "Available to Insert").
  - Default_Section__c: checkbox, default true. Controls whether the template pre-fills a new SOW.
  - Sort_Order__c: number.
  - Use_For__c: text, 255. A short note shown with the template.
- SOW_Merge_Field__c (label "SOW Merge Field", name field "Merge Label"):
  - Quote_Field__c: text, 255. The Quote API field name or one relationship hop.
  - Active__c: checkbox, default true.

### Permission set: SOW_Writer
- Read and edit on Quote.SOW_Body__c and Quote.Project_Context__c.
- Read only on all SOW_Template__c and SOW_Merge_Field__c fields.
- Object read on SOW_Template__c. Object read plus view all on SOW_Merge_Field__c.
- Makes the SOW_Merge_Field__c tab visible.
- It gives no create or edit access to templates or merge fields.

### Tab
SOW_Merge_Field__c custom object tab. Merge mappings are edited here. Templates have no tab or admin screen and are edited on the record itself.

### Seed script: scripts/apex/seedSowTemplates.apex
Idempotent (matches on Name). Creates:
- Four default-section templates: Scope of Work (sort 1), Inclusions (2), Exclusions (3), Assumptions (4).
- Seven insert-only templates (Default_Section__c false, each with a Use_For__c note): Standard Surveillance Installation (10), Headend / Infrastructure Build (11), Cabling and Pathway (12), System Programming and Commissioning (13), Customer-Furnished / Third-Party Work (14), Project Management and Closeout (15), Assumptions and Site Conditions (16).
- Four merge mappings: Project Name to Name, Customer Name to QuoteAccount.Name, Quote Date to StartDate, Site Name / Address to ShippingStreet.
- Deactivates a legacy template named Scope.
The text is commercial surveillance installation content for [Company Name].

## Inputs and outputs

- Inputs: the Quote record id from the page, the editor HTML, and the template and merge-mapping records.
- Outputs: Quote.SOW_Body__c is updated. Export PDF also creates a ContentVersion and ContentDocument attached to the quote. The user sees toasts and the file preview.

## Setup order of operations

1. Deploy the metadata: the Quote field, the SOW_Template__c and SOW_Merge_Field__c objects, the SOW_Writer permission set, the three Apex classes, the sowWriter component, and the merge-field tab. Run the SowWriterControllerTest tests as part of the deploy.
2. Run the seed script with sf apex run.
3. Assign the SOW_Writer permission set to users.
4. Grant System Administrator field-level security on the new fields by hand. A Metadata API deploy does not grant FLS. Add FieldPermissions rows on the profile-owned permission set. Do not deploy the profile or a partial permission set, because that removes the permissions you omit.
5. Place the sowWriter component on the Quote Lightning record page in App Builder. The project does not deploy a flexipage.

Note: the project README's deploy command does not list the SOW_Merge_Field__c object or tab. The project's manifest/package.xml does include them.

## Dependencies

- A Revenue Cloud org with the standard Quote object, QuoteAccount, StartDate, ShippingStreet and QuoteNumber.
- Quote.Project_Context__c is referenced by the SOW_Writer permission set but is not defined in this project. It comes from the sibling field-demo-project. Deploying the permission set to an org without that field will likely fail.
- Files (ContentVersion) and the Visualforce PDF renderer.
- sf CLI v2. Optional dev tooling: sfdx-lwc-jest, eslint, prettier.
- No external services, named credentials or flows.

## Related work outside this project (in field-demo-project)

- A Field Generation prompt template named "Field Statement of Work" on Quote.SOW_Body__c.
- Apex helpers SowLaborLines and SowLaborHtml, and a QuoteSowHtml trigger.
- The Word template Field_Proposal, where ScopeOfWork is mapped from Quote.SOW_Body__c.
- The document generation context plan datasets/context_plans/DocGen/contexts/quote_docgen.json also references SOW_Body__c.

## Status and history

- 2026-10-07: scaffolded and deployed; permission set assigned; first templates seeded.
- 2026-10-08: confirmed field and component in the org; System Administrator FLS set by hand.
- 2026-10-13: added Export PDF; replaced starter templates with the four source-demo sections; added the seven insert-only templates; added SOW_Merge_Field__c.
- Current test status: 8 tests pass; controller coverage 82%.

## Known gaps and open items

- No Word template or document generation data mapper in this project. The project README advises against mapping Quote.SOW_Body__c through an RTB_ token: a plain token shows the raw HTML tags, and RTB_ScopeOfWork came back blank.
- No Einstein prompt template inside this project, and no draft-with-AI action in the component.
- No flexipage or layout is deployed. Component placement exists only in the org.
- Template administration is by editing records; there is no admin screen.
- Images may not render in the exported PDF.
- getState is cacheable and also reads live merge data, so a client cache could show stale merged values. This is an unverified reading of the code.
- SOW_Template__c has view-all off in the permission set while SOW_Merge_Field__c has it on. This looks inconsistent; intent not confirmed.
- scripts/soql/account.soql and the .sfdx cache folder are leftover scaffold.

## Sources

The project README, the controller, test class, LWC files, object and permission set metadata, and the seed script in my-projects/sow-writer-project.
The method list, permission set field references and README deploy command were spot-checked directly. Other details came from a read-only review of the project files.

## Not verified here

Nothing was run against an org. Behavior described here comes from reading the code and README, not from executing the component.
