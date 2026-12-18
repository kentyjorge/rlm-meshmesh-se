# Building the Word template for merged lines

The document is an ordinary `.docx` with **mustache-style tokens**. Document Generation replaces each `{{Token}}` with the value of the same name from the transform data mapper's output, and repeats any block between `{{#List}}` and `{{/List}}` once per item in that list.

## Layout used in the sample template

The sample template has three tables and then the terms and conditions.

1. **Header table:** customer name and address, sales rep, title ("MERGED LINES TEST").
2. **Quote meta row:** `QUOTE: {{QuoteNumber}}`, `QUOTE CREATED: {{CreatedDate}}`, `QUOTE EXPIRES: {{ExpirationDate}}`.
3. **Line table:** a header row, then **one repeating row**, then the total row.

| ITEM DESCRIPTION | QUANTITY | LINES | UNIT PRICE | SUBTOTAL |
|---|---|---|---|---|
| `{{#MergedLine}}{{ProductName}}` | `{{Quantity}}` | `{{LineCount}}` | `{{NetUnitPrice}}` | `{{NetTotalPrice}}{{/MergedLine}}` |
| | | | Quote Total | `{{GrandTotal}}` |

After that come the terms and conditions as static text.

## Rules that make the repeat work

1. **Put the open and close tags in the same table row.** Put `{{#MergedLine}}` at the start of the row's first cell and `{{/MergedLine}}` at the end of its last cell. The engine then repeats the whole row. If the tags span rows, or sit outside the table, the output loses its table formatting.
2. **Inside the block, use bare field names.** Write `{{ProductName}}`, not `{{MergedLine:ProductName}}`. The colon form is only for the template's `tokenList` and the data-mapper output paths.
3. **Type each token in one go,** or paste it as plain text. If Word splits a token across formatting runs (for example after autocorrect or a partial bold), the engine can't find it. To check, open `word/document.xml` inside the docx; each token should sit inside a single `<w:t>`.
4. **Token names are case-sensitive** and must match the transform's output field names exactly.
5. **Format values in data, not in Word.** Word field formatting isn't applied. Prices arrive preformatted from `Unit_Price_Display__c` and `Total_Display__c`. Quantity arrives as a plain number.

## Token inventory (sample file)

| Token | Mapped? | Source |
|---|---|---|
| `{{QuoteNumber}}` | Yes | `Quote.QuoteNumber` |
| `{{GrandTotal}}` | Yes | `Quote.GrandTotal` (Currency format in the extract) |
| `{{#MergedLine}}…{{/MergedLine}}` | Yes | `Quote_Merged_Line__c` children |
| `{{ProductName}}`, `{{Quantity}}`, `{{LineCount}}`, `{{NetUnitPrice}}`, `{{NetTotalPrice}}` | Yes | Merged-line fields |
| `{{AccountName}}`, `{{BillingStreet}}`, `{{BillingCity}}`, `{{BillingState}}`, `{{BillingPostalCode}}`, `{{SalesRep}}`, `{{CreatedDate}}`, `{{ExpirationDate}}` | **No — render blank** | Add the extract mappings first (see recipe gotcha 1) |

To list the tokens in any docx, run:

```bash
python3 -I -c "import zipfile,re,sys; t=re.sub(r'<[^>]+>','',zipfile.ZipFile(sys.argv[1]).read('word/document.xml').decode()); print(sorted(set(re.findall(r'\{\{[^}]+\}\}',t))))" template.docx
```

## Getting the file into the org

- **UI:** go to Setup → Document Templates → New. Choose Microsoft Word and usage type Revenue Lifecycle Management, and upload the docx. Set the extract to `QLMMergedLinesExtract` and the mapper to `QLMMergedLinesTransform`. Confirm the detected token list, then activate.
- **Metadata:** a `DocumentTemplate` has two files. `<UniqueName>.dt` is the docx itself, renamed. `<UniqueName>.dt-meta.xml` is the definition, provided with this recipe as `QLM_Merged_Lines_Test_1.dt-meta.xml`. Retrieve an existing one with:
  ```bash
  sf project retrieve start --target-org <alias> --metadata DocumentTemplate:QLM_Merged_Lines_Test_1
  ```
  Then edit the docx, copy it over the `.dt` file, and deploy both.
- **Download an existing template's docx:** the template's file is a ContentDocument with the same title. Stream its latest ContentVersion with:
  ```bash
  sf api request rest "/services/data/v68.0/sobjects/ContentVersion/<068...>/VersionData" --target-org <alias> --stream-to-file template.docx
  ```
  Use `--stream-to-file`; plain stdout output corrupts the binary.

## Testing a change

1. On a quote with repeated lines, click **Create Proposal**, pick the template, and generate.
2. Check every token resolved: none print literally, and none are unexpectedly blank.
3. Compare the row count and totals with the verification queries in `recipe.md`.
