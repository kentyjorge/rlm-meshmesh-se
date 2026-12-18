# CML Writing and Best Practices

Reference for MeshMesh. Revenue Cloud v68.0 (Winter '27 / Release 264).

Constraint Modeling Language (CML) is the text language the configurator's constraint engine runs. A model declares types, their variables and their relations, then states rules over them. The engine searches for a configuration that satisfies every rule. This doc covers how to write CML and how to keep the search fast and predictable. For deploying a model to an org, see.

## The mental model

CML is declarative. You describe what must be true, not the steps to make it true. Three consequences drive most of the advice below:

1. The engine searches combinations. Every extra value in a domain, every unbounded cardinality and every decimal place multiplies the work.
2. The engine does not override the user, with one exception (`exclude`). If a user value breaks a constraint, the user sees an error. The engine does not quietly fix it.
3. Declaration order and `sequence` change which value the engine binds first. Binding the wrong thing first causes backtracking or ignored rules.

## Building blocks

| Piece | Purpose |
|---|---|
| `define NAME value` | Global constant (number, string, regex). |
| `property allowMissingRelations = "true";` | Lets the model omit PCM relations that have no logic. |
| `type X : LineItem` | An entity. Holds variables, relations, rules. Single inheritance only. |
| Variable | `int`, `string`, `boolean`, `date`, `decimal(n)`, `double(n)`, `string[]` (multi-select). |
| `relation r : Type[min..max]` | A port to child components. Cardinality is the quantity range. |
| Rules | `constraint`, `require`, `setdefault`, `exclude`, `preference`, `message`, `rule(... hide/disable ...)`. |
| Annotations | `@( ... )` on types, variables and relations. |

Comments are `//` and `/* */`.

Example, from `scripts/cml/ConfigP3245Bundle.cml`:
```
type AxisP3245V : LineItem {
    @(defaultValue = "Light")
    string Duty = ["Light", "Heavy"];
    relation mount : PendantMount[1..1];
    @(domainComputation = false)
    relation lightInstall : ExteriorLightLabor[0..6];
    @(configurable = false)
    int diffLevel = (Difficulty == "1") ? 1 : ((Difficulty == "2") ? 2 : 3);
    constraint(Duty == "Light" -> lightInstall[ExteriorLightLabor] == lightHours && heavyInstall[ExteriorHeavyLabor] == 0, "...");
}
```

## Variables and domains

- Give every variable an explicit domain: a list (`["a","b"]`), a range (`[1..9]`) or both. A variable with no domain can stay unbound and error.
- Without `defaultValue`, the starting value is the PCM default if one exists, otherwise the first value in the domain. Put the default in PCM (Product Attribute Definition) when you can. Use `@(defaultValue=...)` only when PCM cannot express it. If you change a PCM default, run **Sync** in the CML editor so the model matches.
- `decimal` is not supported for the quote line `quantity` field. Use `int`.
- Derived values (calculations and aggregations) must also have an explicit domain, for example `int total = [0..1000];`.

### Performance rules for variables

| Do | Avoid |
|---|---|
| `int n = [0..3];` | `double(2) n = [0..3];` (hundreds of values) |
| Smallest domain that is true to the business | Wide ranges "just in case" |
| Calculation inside a `constraint(area == length * width)` | Inline `area = length * width` for values other rules depend on |

## Relations and cardinality

- State the smallest cardinality you need. `relation engine : Engine;` with no range makes the engine try 1 up to 9,999. `Engine[0..1]` tries two values.
- Combine sibling relations when the business allows it. One `accessories : Accessory` relation beats separate `mouse` and `keyboard` relations.
- With `allowMissingRelations = "true"` you may leave out PCM relations that no rule touches. Without it you must mirror every PCM relation, which bloats the model and can time out.
- Read quantity through cardinality, not line-item fields. `mouse[Mouse] == warranty[Warranty]` is right. `mouse[Mouse].lineItemQuantity == ...` is not. Treat `lineItemQuantity`, `ItemEndQuantity` and `this.quantity` as read-only, for calculation only. Never use them to create components.
- `cardinality(Type, relation)` returns the size of a relation. `relation.count(cond)` counts instances that match a condition.
- `parent(var)` reads an ancestor's variable (`parent(var, 1)` reads the grandparent). Data flows down only. `parent` is not supported with Group Type.

## Rules: pick the right one

| Rule | Effect | Overrides user input? |
|---|---|---|
| `constraint(expr, "msg", args...)` | Must hold. Validates, and the engine propagates values to satisfy it. | No. Shows an error. |
| `require(cond, rel[Type]{attr=val} == n, "msg")` | Adds the product when the condition is true. | No |
| `setdefault(cond, expr, "msg")` | Like `require`, but only tries to satisfy `expr` when the condition just changed or the parent is new. Otherwise it only evaluates. | No |
| `exclude(cond, rel[LeafType], "msg")` | Removes a leaf type. | **Yes**, the only rule that does |
| `preference(expr, "msg")` | Soft goal. On failure shows an Info message. | No |
| `message(cond, "text {}", arg, Info\|Warning\|Error)` | Shows a message. Default severity is Info. | n/a |
| `rule(cond, "hide"\|"disable", scope, target, ...)` | Hides or disables an attribute, a relation, a type or a value. | n/a |

Operators in constraints: `->` (implies), `<->` (if and only if), `&&`, `||`, `!`, and `c ? a : b`. Messages take Java formats (`%d`, `%s`) or `{}` placeholders.

Implication runs both ways in effect. With `A -> B`, a true A sets B. A user-set false B forces A false, so the engine constrains the LHS.

### Message severity

- Info: gray banner, never blocks.
- Warning: yellow, lets the user continue the task but blocks the next step.
- Error: red, blocks the task. It does not block the Transaction Line Editor, where users can still save.

### constraint versus require

`constraint` is about logical consistency. `require` is about presence: it puts the product on the quote. When a rule must add a product and also set its attributes, write two rules:

```
constraint(laptop[Laptop] > 0, warranty[Warranty] > 0);
constraint(warranty[Warranty] > 0, warranty[Warranty].type == "Premium");
```

Do not combine them with `&&` in one constraint.

## Order and sequence

- The engine reads the model top-down, and `@(sequence=n)` sets the order explicitly for variables and relations. Without it, declaration order decides.
- Declare the relations and groups used on the left side of a constraint before the ones on the right side. This applies to PCG group relations too.
- Put the highest-fan-out relation last to avoid backtracking.
- `@(configurable=false)` tells the engine to set the value. With `configurable=true` the engine tries to keep what the user chose.

### Stop defaults from beating your rules

Inline calculations run after earlier declarations are bound. If a target attribute has a `defaultValue` and is declared above the calculation, the engine binds the default first and a later `preference` is ignored. Mark the target `@(configurable=false)` and write a second `preference` for the else case:

```
@(configurable=false)
string ShippingMethod = ["Standard", "Freight"];
int totalWeight = quantity * weightPerUnit;
preference(totalWeight > 1000 -> ShippingMethod == "Freight");
preference(totalWeight <= 1000 -> ShippingMethod == "Standard");
```

### Stage relation aggregates before using them in preferences

A preference that reads a relation's own aggregate and also steers that relation creates a feedback loop (quantity, aggregate, preference guard, quantity). The solver oscillates. Copy the aggregate into local variables first:

1. Turn the relation condition into a boolean: `constraint(hasSub <-> (ml.subCount > 0));`
2. Copy the aggregate: `constraint(localTotal == ml.totalNumSubscriptions);`
3. Calculate from the local: `constraint(calculatedQuantity == ((localTotal + 99) / 100) * 100);`
4. Reference only the locals in the `preference` rules.

### One setdefault per target

Several `setdefault` rules that assign the same target (`accessories[Accessory] == ...`) become order-dependent. Fold the branches into one derived variable and use one rule:

```
int defaultAccessoryQty = (DutyRating == "Prime Power (PRP)") ? 2 : ((DutyRating == "Continuous Power (COP)") ? 4 : 6);
setdefault(DutyRating in [...], accessories[Accessory] == defaultAccessoryQty, infoMsg);
```

## Aggregation

- Define the relation aggregate on the relation, then enforce the result with a constraint:
  `relation items : Item { totalQty = sum(quantity); }` then `constraint(totalItemCount == items.totalQty);`
- Do not write the aggregate as an inline declaration like `int total = items.sumPrice;`. Domains may not initialize.
- `propagateUp = true` aggregates child values up to the parent, and the engine cannot change that value from the parent. Use it for models with few relations and rare violations. Use `false` for large structures or frequent violations, so the engine finds invalid states early and backtracks less.

## Annotations worth knowing

Variables:

| Annotation | Use |
|---|---|
| `configurable` | `false` means the engine sets the value. Implicitly `true` if omitted. |
| `defaultValue` | Literal default. PCM default wins if PCM defines one. |
| `sequence` | Order in which variables are configured. |
| `domainComputation` | Compute the domain dynamically from constraint logic. Implicitly `false` on variables and `true` on relations. Pair with `relatedAttributes` to reset the domain. |
| `peelable` | Engine may override a soft value (set by default or by the user) to resolve a conflict. |
| `strategy` | `ascending` or `descending` value search. |
| `tagName` + `contextPath` | Link an `extern` variable to a context tag on the line item. |

Relations:

| Annotation | Use |
|---|---|
| `closeRelation` | Blocks adding new line items. `require` needs `allowNewInstance=true` to work on a closed relation. |
| `disableCardinalityConstraint`, `compNumberVar=false`, `noneLeafCardVar=false` | Skip engine variables you do not need. Performance. |
| `sharing`, `sourceContextNode` | Shared components. Virtual containers, which read from the context service. |
| `readOnly` | Locks a relation and its children. |

Types:

| Annotation | Use |
|---|---|
| `split` | `true`: each instance has quantity 1. `false`: one instance, quantity accumulates. Default `none`. `split=true` is not supported on dynamic bundle children. In this repo labor types use `@(split = false)`. |
| `virtual`, `groupBy` | A transaction or group container. Used for quote-level and quote-group rules. |
| `minInstanceQty`, `maxInstanceQty` | Cardinality inside a Group Type. Preferred over `productGroup`. |
| `sharingCount` | Cap on reuse, used with `split=true` for models over about 1,000 components. |

## Pricing is out of scope

Do not reference pricing fields such as `ListPrice` or `NetUnitPrice` in CML. It errors or misbehaves. Pricing belongs to pricing procedures. See `pricing-procedures.md`.

## Quote-level patterns

- Quote header values: declare an `extern` variable with `@(tagName=..., contextPath=...)` on the type. Example in the repo: `@(contextPath = "SalesTransaction.SalesTransactionItem.ItemPath") extern string IDPath;`.
- Quote groups: a `@(virtual = true) type Quote` holds the transaction-scope relations. A `@(virtual = true, groupBy = SalesTransactionItemGroup) type QuoteGroup` gets one container per group value. Use `require` to write the group value. Hide, disable and recommend rules are not supported in groups.
- On a virtual bundle (parent has no price), set one Product Selling Model Option on each required product to Default.

## Deploying a change (Release 264)
- The CML text is the artifact. Validate it against the product and association data you'll import with it before you import.
- **Importing into an active version doesn't reach the solver.** Cycle the version (deactivate, then reactivate) through the constraint-version resource or the Constraint Builder buttons, and check `success` in each response. Don't toggle `ExpressionSetVersion.IsActive` by data update: it skips compilation, and a model deactivated that way can keep running.
- The Metadata API moves only the definition shell, not the CML body or the constraint-object rows. Move those through the data and Tooling APIs, after the product data they reference.
- Prove a change with a real configure on a test quote, not just a successful save.
- Source: Revenue Cloud Base Foundations (Apache 2.0), constraint models, reviewed 05fd64ac.

## Debugging

1. Turn on Apex debug logging with level FINE for ApexCode.
2. Find `RLM_CONFIGURATOR_BEGIN`, `RLM_CONFIGURATOR_STATS` and `RLM_CONFIGURATOR_END`. The STATS block shows where the engine spent its effort.
3. Fix the biggest contributors first: unbounded cardinality, wide domains, decimals, many relations, preference loops.
4. Reproduce headlessly with the Product Configurator `configure` action and `executeConfigurationRules: true`. A good model returns `success: true` and `solverStatus: "success"`. A bad one returns `Model '…' is invalid`.

## Pre-merge checklist for a CML change

- [ ] Every variable has an explicit domain. Every derived variable has one too.
- [ ] Every relation has the smallest cardinality that is true.
- [ ] No decimals where an int works. No pricing fields.
- [ ] Calculations live in constraints. Aggregates are staged before preferences use them.
- [ ] One `setdefault` per target. Preference targets that need computed values are `configurable=false`.
- [ ] Left-side relations are declared before right-side ones. `sequence` is set where order matters.
- [ ] Add-product and set-attribute are separate constraints.
- [ ] Quantity is read through cardinality, not `lineItemQuantity`.
- [ ] `validate_cml` shows 0 errors, and the model was exercised through `configure`. Deployment steps are in the constraint-models skill.

## Sources

Salesforce Revenue Cloud Developer Guide, CML section (262.0 snapshot): `research/rc-api-docs/cml_*.md` (best practices, core concepts, logical constraints, proxy variables, message, preference, require, setdefault, exclude, hide/disable, annotations, quote group). CML User Guide 3.2 (PDF). Repo: `scripts/cml/ConfigP3245Bundle.cml`.

## Not verified here

The source docs are the Release 262 snapshot. Nothing here was re-run against a 264 org. Where the docs disagree on defaults (for example the implicit value of `domainComputation` on variables), the Developer Guide table is used here and the live org should be treated as authoritative. The "same variable name on parent and child" pattern and the `peelable` semantics were taken from the docs and not tested in this repo.

---

## Field notes: ExampleBundle build (November 2026, Release 264 org)

Everything below was confirmed live while building and testing a message-only model (one Error and one Warning) on the "Starter Bundle" bundle. Where it differs from the sections above, trust these notes for this org.

### Opening the Constraint Builder

- The app has two "Constraint Models" tabs. One of them throws "Sorry to interrupt / This page has an error" on load. Use the other, or open the builder directly:
  `/builder_industries_constraints/constraintBuilder.app?constraintId=<9QL ExpressionSet Id>&versionId=<9QM ExpressionSetVersion Id>&versionName=<Name>%20V1&contextId=<RLM_SalesTransactionContext Id>`
- `/builder_industries_interaction_rule/ruleBuilder.app?ruleId=...` is the wrong surface for constraint models. It opens a "Constraint View" with a blank canvas and no CML editor, even for working, active models.

### The CML body cannot be written by API

- A Tooling PATCH of `ExpressionSetDefinitionVersion.ConstraintModel` is rejected: first with `REQUIRED_FIELD_MISSING` (wants Metadata), then with Metadata included, `Only the Metadata and FullName fields may be specified on ExpressionSetDefinitionVersion ... Invalid field(s): [ConstraintModel]`.
- Reading it back works: `GET /services/data/v68.0/tooling/sobjects/ExpressionSetDefinitionVersion/<9QB Id>/ConstraintModel`. Diff it against your local file after every save.
- Create the model in the UI. An empty shell deployed by metadata adds nothing, and deleting one needs the version deleted first (Tooling `ExpressionSetDefinitionVersion` delete), then the definition.

### Type and Port links (`ExpressionSetConstraintObj`)

- Add Item → Product (one product at a time, even with "Import with Product Component Groups" on) creates only **Type** rows: `ConstraintModelTag` = CML type name, `ReferenceObjectId` = Product2 Id.
- It did **not** create **Port** rows for the relations. Activation then fails with: `Model '<Name>' is invalid: Missing association for product(s) [SupportPlan] of relation supportplan and parent type StarterBundle`.
- Fix: insert the Port rows yourself. `ConstraintModelTagType = 'Port'`, `ConstraintModelTag` = the relation name exactly as written in CML (for example `supportplan`), `ReferenceObjectId` = the bundle's `ProductRelatedComponent` Id (`0dS...`), `ExpressionSetId` = the 9QL ExpressionSet Id.
- A Type row can also be inserted directly. That worked when adding a component the model had not been told about yet.

### `property allowMissingRelations = "true";` is required for partial models

- If the CML declares only some of the bundle's components, the configurator fails on open with: `Unable to find a relation in type 'StarterBundle_0' for product 'Core Platform' with referenceId '0dS...'. Please add relation within type.`
- With the property set, the undeclared components load normally.

### `message()` syntax that works here

- Severity must be a **quoted** string: `"Error"`, `"Warning"`, `"Info"`. Unquoted `Error` fails with `We couldn't find the attribute Error in the type ...`.
- `message()` rejects an inline compound condition: `class ...AndConstraint cannot be cast to class ...CstVariable`. Stage the condition in a boolean first.
- A boolean variable takes **no domain list**: `boolean x = [true, false];` fails with `The statement [true,false] isn't supported for the primitive type BOOLEAN.` Declare it as `boolean x;`.
- Working pattern:
  ```
  @(configurable = false)
  boolean needsHigherSupport;
  constraint(needsHigherSupport <-> (addonservice[AddOnService] > 0 && supportplan[SupportPlan].Support_Level == "Basic"));
  message(needsHigherSupport, "When Add-On Service is selected, support level must be Standard or above.", "Error");
  ```
- Reading a child's attribute from the parent type works: `supportplan[SupportPlan].Support_Level == "Basic"`.
- Testing a relation for absence works: `addonservice[AddOnService] == 0`.

### Message behavior observed in the configurator

- **Error**: red banner, the "Errors (1)" tab, and **Save & Exit is disabled** until the condition clears.
- **Warning**: the "Warnings (1)" tab with a yellow icon, and **Save & Exit stays enabled**. A Warning did not block saving the configuration here.
- Messages switch over live: adding Add-On Service cleared the Analytics Core Warning and raised the Basic-support Error in the same update.
- Using `message()` rather than `constraint()` for validation means the engine does not change the user's values. A defaulted attribute (Support Level = Basic) stays as is, and the rep sees the error.

### Editing in the CML editor

- Deactivate first. Save is disabled while the version is active. The Deactivate confirm dialog's button is **OK**.
- Click into the editor, press Ctrl+A, then Delete, then paste. Otherwise the paste appends, every type is defined twice, and Save fails with `The type X is already defined in the model NULL_VALUE`.
- Builder Options (Visual Builder / CML Editor) is disabled while there are unsaved changes. Save first.
- With PCM defaults in place, the CML editor generated each attribute with its PCM default (`@(defaultValue = "Basic")`), which confirmed the PCM change had synced.

### Builder UI automation notes

- In the Add Item product picker, row checkboxes and the "Import with Product Component Groups" toggle responded only to **positional** clicks, not element-reference clicks.
- Searching in the picker re-renders the rows, so take element references again after every search.

### Product attribute defaults

- Changing a picklist default (Standard to Basic) by updating `AttributePicklistValue.IsDefault` on both values in **one** DML call returned `UNKNOWN_EXCEPTION`. Two separate updates worked: unset the old default first, then set the new one.
- The configurator's default comes from the Product Attribute Definition. Update `AttributeDefinition.DefaultValue`, `ProductClassificationAttr.DefaultValue` and `ProductAttributeDefinition.DefaultValue` too, so every layer agrees.

### Full working model (ExampleBundle V1, active and tested)

```
property allowMissingRelations = "true";
type LineItem;
type StarterBundle : LineItem {
relation analyticscore : AnalyticsCore[0..1];
relation supportplan : SupportPlan[0..1];
relation addonservice : AddOnService[0..1];
@(configurable = false)
boolean needsHigherSupport;
constraint(needsHigherSupport <-> (addonservice[AddOnService] > 0 && supportplan[SupportPlan].Support_Level == "Basic"));
message(needsHigherSupport, "When Add-On Service is selected, support level must be Standard or above.", "Error");
@(configurable = false)
boolean suggestAddOn;
constraint(suggestAddOn <-> (analyticscore[AnalyticsCore] > 0 && addonservice[AddOnService] == 0));
message(suggestAddOn, "When Analytics Core is selected, it is suggested to include Add-On Services as well", "Warning");
}
type AnalyticsCore : LineItem;
type SupportPlan : LineItem {
@(defaultValue = "Basic")
string Support_Level = ["Basic", "Standard", "Advanced", "Premium"];
}
type AddOnService : LineItem {
@(defaultValue = "Standard")
string Service_Level = ["Basic", "Standard", "Mission Critical"];
}
```

Links for this model: 4 Type rows (the bundle, SupportPlan, AddOnService, AnalyticsCore → Product2 Ids) and 3 Port rows (`supportplan`, `addonservice`, `analyticscore` → the bundle's ProductRelatedComponent Ids).

Test results on new quotes: a default bundle shows the Analytics Core Warning only; adding Add-On Service clears the Warning and shows the Basic-support Error with Save & Exit disabled; switching Support to Standard clears the Error.
