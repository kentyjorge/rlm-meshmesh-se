# Document Templates and Data Mappers

Reference for MeshMesh. Revenue Cloud v68.0 (Winter '27 / Release 264).
Source: unpackaged/post_docgen/, datasets/context_plans/DocGen/, docs/guides/docgen-setup.md

## What this covers

Document generation turns a Quote (or Invoice) into a .docx or PDF. Three things must line up:
1. A DocumentTemplate record plus its .docx binary. The binary holds the tokens.
2. A token source. Either a pair of OmniDataTransforms (Data Mappers) or a Context Definition.
3. A data shape that matches the tokens in the .docx.
If the tokens and the data shape disagree, there is no error. The token renders blank.

## Two token-mapping approaches

| tokenMappingMethodType | Token source | Template field(s) | Templates in repo |
|---|---|---|---|
| OmniDataTransform | An Extract ODT and a Transform ODT | extractOmniDataTransformName, mapperOmniDataTransformName | RLM_QuoteProposal, RLM_Sales_Proposal_Document, RLM_InvoiceTemplate |
| ContextService | A context definition and a context mapping | contextDefinitionName, contextMappingName | RLM_QuoteProposal_CS, Field_Proposal_CS |

A template uses one approach. A ContextService template has no ODT names.

## Document templates

Metadata lives in unpackaged/post_docgen/documentTemplates/. Each template is a pair: NAME_1.dt-meta.xml (metadata) and NAME_1.dt (binary). Exception: Field_Proposal_CS_1 has no .dt. Its source docx is unpackaged/post_docgen/docx/Field_Proposal_CS_1.docx.

| uniqueName | Approach | Usage type | Wired to | Status in repo |
|---|---|---|---|---|
| RLM_QuoteProposal_1 | ODT | Revenue_Lifecycle_Management | RLMQuoteExtractBasic / RLMQuoteTransformBasic | Active |
| RLM_Sales_Proposal_Document_1 | ODT | Revenue_Lifecycle_Management | RLMQuoteProposalExtract / RLMQuoteProposalTransform | Active |
| RLM_InvoiceTemplate_1 | ODT | Invoice | BillingDocumentGenerationGetInvoiceDetails / BillingDocumentGenerationTransformInvoiceDetails | Active |
| RLM_QuoteProposal_CS_1 | Context Service | Revenue_Lifecycle_Management | RLM_QuoteDocGenContext / QuoteDocGenMapping | Active |
| Field_Proposal_CS_1 | Context Service | Revenue_Lifecycle_Management | RLM_QuoteDocGenContext / QuoteDocGenMapping | Draft, isActive false, no .dt binary yet |

Common fields: type MicrosoftWord, fileExtension docx, documentGenerationMechanism ServerSide, tokenMappingType JSON, versionNumber 1.
Org-wide settings: unpackaged/post_docgen/documentGenerationSettings/DocGen.documentGenerationSetting-meta.xml (server-side on, batch on, preview PDF, library DocgenDocumentTemplateLibrary).

### Token syntax

- {{Field}} for a scalar.
- {{#Section}} ... {{/Section}} for a repeating section (for example Line).
- {{IMG_name}} for a dynamic image. src must be a ContentDocument Id (069) with width and height.
See the dynamic-images notes.

## Data Mappers (OmniDataTransform)

A Data Mapper is an OmniDataTransform (ODT). Metadata type OmniDataTransform, files unpackaged/post_docgen/omniDataTransforms/NAME_1.rpt-meta.xml.

| Type | Job | Input / output |
|---|---|---|
| Extract | Reads Salesforce records and writes JSON | inputType JSON, outputType JSON |
| Transform | Reshapes the Extract JSON into the shape the .docx tokens expect | inputType JSON, outputType JSON, targetOutputFileName set |

Each omniDataTransformItem is one mapping row.
- inputFieldName: colon path from the object, such as Quote:QuoteLineItem:QuoteLineRelationship:ChildQuoteLine:Discount. Never dot notation.
- outputFieldName and outputObjectName: where the value lands in the JSON. outputObjectName must never be null (runtime NPE, empty output).
- outputFieldFormat: for example Currency or Date(MM/dd/yyyy).
- filterGroup, inputObjectQuerySequence, outputCreationSequence: query order and grouping.
A duplicate object query item can make the whole Extract fail silently.

### ODTs in the repo

| Name | Type | Used by | Items | Notes |
|---|---|---|---|---|
| RLMQuoteExtractBasic | Extract | RLM_QuoteProposal | 55 | Includes nested CQL and CQL2 child-line sections |
| RLMQuoteTransformBasic | Transform | RLM_QuoteProposal | 39 | targetOutputFileName Quote_Document(Version 1) |
| RLMQuoteProposalExtract | Extract | RLM_Sales_Proposal_Document | 46 | |
| RLMQuoteProposalTransform | Transform | RLM_Sales_Proposal_Document | 35 | targetOutputFileName Sales_Proposal_Document(Version 1) |
| BillingDocumentGenerationGetInvoiceDetails | Extract | RLM_InvoiceTemplate | 60 | Billing-managed |
| GetInvoiceDetails | Extract | none directly | 60 | Copy of the invoice Extract |
| QuoteExtract | Extract | none | 0 | Empty shell |
| QuoteMap | Transform | none | 0 | Empty shell, targetOutputFileName Quote(Version 1) |

All ODTs deploy with active false. The Transform's targetOutputFileName links it to its template. Do not edit it, or the template's mapper name, while either is Active.

### Naming

Metadata uniqueName is NAME_1 (version suffix). The ODT Name field is alphanumeric only, so use camelCase (RLMQuoteExtractBasic).

- **Verified upstream (Release 264):**
  - Each document template references exactly **one Extract and one Transform** data mapper by name.
  - **Set the template to Draft before** replacing its .docx or changing mapper names or the output file name, then reactivate it after the edit. Editing `TargetOutputFileName` or `MapperOmniDataTransformName` while it's active isn't allowed.
  - **Generate a test document after every template or mapper change**; a successful save isn't proof.
- **Mapper pitfalls that fail silently:**
  - Extract `InputFieldName` uses colons (`Quote:Account:Name`), not dots.
  - Every mapper item needs an `OutputObjectName`; null causes empty output.
  - Duplicate object query items can make the whole Extract return nothing.
  - Image tokens take a ContentDocument Id (`069…`), not a ContentVersion Id, and need both `width` and `height`.
- Source: Revenue Cloud Base Foundations (Apache 2.0), document generation, reviewed 05fd64ac.

## Context Service approach (the Data Mapper alternative)

Context definition RLM_QuoteDocGenContext, mapping QuoteDocGenMapping. Plan: datasets/context_plans/DocGen/contexts/quote_docgen.json, listed in manifest.json. Applied by the CCI task apply_context_docgen.

Nodes: Quote (root) and Line (child, parentNodeName Quote).
Each mapping rule binds a context attribute to an SObject field.

Quote node (attribute <- source):
- AccountName <- Quote.RLM_Account_Name__c
- SalesRep <- Quote.RLM_Sales_Rep_Name__c
- OpportunityName <- Quote.RLM_Opportunity_Name__c
- PreparedBy <- Quote.RLM_Prepared_By__c
- BillingStreet, BillingCity, BillingState, BillingCountry <- same-named Quote fields
- BillingPostalCode <- Quote.BillingPostalCode
- BillingZip <- Quote.RLM_Billing_Zip__c
- ShippingStreet, ShippingCity, ShippingState, ShippingCountry <- same-named Quote fields
- ShippingZip <- Quote.ShippingPostalCode
- QuoteNumber, CreatedDate, ExpirationDate, GrandTotal, Subtotal, Tax <- same-named Quote fields
- QuoteDate <- Quote.StartDate
- RTB_ScopeOfWork <- Quote.SOW_Body__c (the SOW Writer body, see sow-writer.md)
- SellerCompanyName, SellerStreet, SellerCity, SellerState, SellerPostalCode, SellerPhone, SellerFax, SellerEmail, SellerWebsite, SellerCountry <- Quote.RLM_Seller_*__c

Line node:
- ProductName <- QuoteLineItem.RLM_ProductName__c
- Quantity <- QuoteLineItem.Quantity
- ListPrice <- QuoteLineItem.ListPrice
- Discount <- QuoteLineItem.Discount
- NetUnitPrice <- QuoteLineItem.UnitPrice
- NetTotalPrice <- QuoteLineItem.TotalPrice
- ParentReference <- QuoteLineItem.QuoteId (ties each line to its Quote so the repeating section hydrates)

### Context Service DocumentGenerationProcess contract

| Field | Value |
|---|---|
| ReferenceObject | Root record Id (the Quote) |
| DocGenAdditionalInputType | ContextService |
| DocGenAdditionalInput | The same Quote Id as a plain string |

Do not put the runtime Context API body ({"inputData": ...}) in DocGenAdditionalInput.
RequestText must include templateContentVersionId (the 068 Id of the template binary), or DGP returns INVALID_INPUT.

## the Provider proposal template

Field_Proposal_CS_1 is the customer-specific proposal for a field-services guided quote demo (branch feature/field-guided-quote). It reuses RLM_QuoteDocGenContext. Its docx tokens:
- Quote scalars: AccountName, BillingStreet/City/State/Country/Zip, ShippingStreet/City/State/Country/Zip, QuoteNumber, QuoteDate, ExpirationDate, OpportunityName, PreparedBy, Subtotal, Tax, GrandTotal, RTB_ScopeOfWork
- Line section: ProductName, Quantity, NetUnitPrice, NetTotalPrice
- Not in the context plan: ProviderResponsibilities, CustomerResponsibilities, SubResponsibilities, OtherResponsibilities, CompanyAddress, CompanyCity, CompanyState, CompanyZip, CompanyPhone, CompanyEmail. Until each is mapped (or removed from the docx) it renders blank.
The three Quote fields it needed (RLM_Billing_Zip__c, RLM_Opportunity_Name__c, RLM_Prepared_By__c) are under unpackaged/post_docgen/objects/Quote/fields/ and granted read in the RLM_DocGen permission set.
These changes are uncommitted as of 2026-11-06.

## Supporting metadata

- Quote and QuoteLineItem formula fields that ODTs and mappings read: RLM_Seller_*__c, RLM_Account_Name__c, RLM_Sales_Rep_Name__c, RLM_ProductName__c, plus the three the Provider fields above.
- Apex: RLM_DocumentGenerationCreate, RLM_DocumentGenerationMerge, RLM_ReturnPDFDocument.
- Flows: RLM_Quote_Doc_Gen_wAttachments (template picker), RLM_DocGen_Get_Product_Attachments.
- LWC: rlmDocPreview, rlmDocStatusMonitor. Quick action: Quote.RLM_Create_Proposal.
- Permission set RLM_DocGen: read on the formula fields. Without it, tokens for those fields are blank.

## Deployment: prepare_docgen

Gated by project__custom__docgen. Steps:
1. create_docgen_library
2. enable_document_builder_toggle (Robot)
3. deploy_docgen_seller_fields (Quote formula fields, before the ODTs)
4. deploy_docgen_qli_fields (QuoteLineItem.RLM_ProductName__c)
5. deploy_docgen_odt_seed (stubs from unpackaged/pre_docgen)
6. deploy_post_docgen
7. activate_docgen_templates (scripts/apex/activateDocgenTemplates.apex)
8. fix_document_template_binaries (tasks/rlm_docgen.py)
9. apply_context_docgen
10. assign_permission_sets (RLM_DocGen)

Why the odd steps:
- ODT INSERT fails (-692085439) when inputFieldName references a custom formula field. Steps 3-5 pre-create the fields and ODT stubs, so step 6 runs as an UPDATE.
- Templates always deploy inactive. Step 7 activates the highest version.
- A batch deploy gives every template the same binary (first alphabetically). Step 8 uploads the right .dt for each.
- The seed folder holds only the four Quote ODTs (the Basic and Proposal pairs). New ODTs that reference custom formula fields need a seed stub too.
- Step 8 fixes only the .dt binaries in the repo. A template with no .dt (Field_Proposal_CS_1) is not covered, so its binary must be uploaded another way.

## Rules

- Deactivate (Draft) before editing a template binary, metadata, or mapper name. Reactivate last.
- Changing a token means changing the data shape too: the Extract/Transform items, or the context attribute and mapping rule. Check both before reactivating.
- A context definition: modifying or deleting an attribute on an Active version is blocked. Deactivate first. Inserts apply in place.
- Do not create, edit or delete ODTs through the SObject REST API in shared or production orgs. Use metadata XML. The REST helpers (docgen_odt_*) are for scratch orgs only.
- Verify by generating: scripts/docgen/docgen_template_generate.py. Run the Extract alone with scripts/docgen/docgen_odt_execute.py.

## Common failures

| Symptom | Likely cause |
|---|---|
| Token renders blank | Not in the Extract/Transform output, not mapped in the context plan, or the user lacks read on the source field |
| Whole Extract returns nothing | Duplicate object query item, or null outputObjectName |
| Wrong document content | Batch-deploy binary bug, so step 8 was skipped |
| Image missing | IMG_ src is not a 069 Id, or width or height is missing |
| Repeating section empty | Child node missing ParentReference, or the Transform's array depth is wrong |
| ODT deploy fails on a fresh org | Formula fields or seed stubs not deployed first |

## Where to read more

- docs/guides/docgen-setup.md: full setup and the per-template token lists.
