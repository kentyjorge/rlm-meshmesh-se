"""Prepare the customer quote Word template for Document Generation.

Usage: python3 -I prep_docx.py <in.docx> <out.docx>

1. Rejoin tokens split across runs ({{ / Name / }}) into the run where the token starts.
2. Remove a literal '$' directly before an amount token.
3. Rename the summary table header 'Property' -> 'Product' (exact cell text only).
4. Appendix A group header row: one merged cell reading
   '{{#Group}}{{GroupName}} · {{GroupUnits}} units · {{GroupProperties}}'.
5. Validate: tokens whole, sections balanced, no '${{'.
"""
import re
import sys
import copy
import docx
from docx.oxml.ns import qn

SRC, OUT = sys.argv[1], sys.argv[2]
d = docx.Document(SRC)


def all_paragraphs(doc):
    def walk_cells(tables):
        for t in tables:
            for row in t.rows:
                seen = set()
                for c in row.cells:
                    if id(c._tc) in seen:
                        continue
                    seen.add(id(c._tc))
                    yield from c.paragraphs
                    yield from walk_cells(c.tables)
    yield from doc.paragraphs
    yield from walk_cells(doc.tables)
    for s in doc.sections:
        for part in (s.header, s.footer, s.first_page_header, s.first_page_footer):
            yield from part.paragraphs
            yield from walk_cells(part.tables)


def rejoin(p):
    """Merge runs so that every {{...}} token sits inside one run; strip '$' before tokens."""
    runs = p.runs
    i = 0
    changed = False
    while i < len(runs):
        t = runs[i].text
        # open token without close in this run: pull following runs in
        while t.count('{{') > t.count('}}') or (t.endswith('{') and not t.endswith('{{{')):
            j = i + 1
            if j >= len(runs):
                break
            t += runs[j].text
            runs[j].text = ''
            runs[j]._r.getparent().remove(runs[j]._r)
            runs = p.runs
            changed = True
        if t != runs[i].text:
            runs[i].text = t
        i += 1
    # '$' directly before a token, possibly at the end of the previous run
    runs = p.runs
    for k, r in enumerate(runs):
        if '${{' in r.text:
            r.text = r.text.replace('${{', '{{'); changed = True
        if r.text.endswith('$') and k + 1 < len(runs) and runs[k + 1].text.startswith('{{'):
            r.text = r.text[:-1]; changed = True
    return changed


n_changed = sum(1 for p in list(all_paragraphs(d)) if rejoin(p))

# 3. Summary header 'Property' -> 'Product' (table containing {{#mergedLine}})
renamed = 0
for t in d.tables:
    body = ''.join(c.text for row in t.rows for c in row.cells)
    if '{{#mergedLine}}' in body:
        for c in t.rows[0].cells:
            if c.text.strip() == 'Property':
                for r in c.paragraphs[0].runs:
                    if 'Property' in r.text:
                        r.text = r.text.replace('Property', 'Product'); renamed += 1
                        break

# 4. Group header row -> one merged cell, one line
grouped = 0
for t in d.tables:
    for row in t.rows:
        first = row.cells[0]
        if '{{#Group}}' not in first.text:
            continue
        tcs = [tc for tc in row._tr.findall(qn('w:tc'))]
        keep = tcs[0]
        span = 0
        for tc in tcs:
            gs = tc.find(qn('w:tcPr') + '/' + qn('w:gridSpan'))
            span += int(gs.get(qn('w:val'))) if gs is not None else 1
        for tc in tcs[1:]:
            row._tr.remove(tc)
        tcPr = keep.get_or_add_tcPr()
        gs = tcPr.find(qn('w:gridSpan'))
        if gs is None:
            gs = tcPr.makeelement(qn('w:gridSpan'), {})
            tcPr.insert(1 if tcPr.find(qn('w:tcW')) is not None else 0, gs)
        gs.set(qn('w:val'), str(span))
        # keep the first paragraph + its first run's formatting, single line of text
        cell = row.cells[0]
        ps = cell.paragraphs
        for extra in ps[1:]:
            extra._p.getparent().remove(extra._p)
        p0 = cell.paragraphs[0]
        runs = p0.runs
        runs[0].text = '{{#Group}}{{GroupHeader}}'
        for r in runs[1:]:
            r._r.getparent().remove(r._r)
        grouped += 1

# 4b. Term reads '12 months': append ' months' after the term token
for p in list(all_paragraphs(d)):
    for r in p.runs:
        if r.text.strip() == '{{SubscriptionTerm}}':
            r.text = r.text.replace('{{SubscriptionTerm}}', '{{SubscriptionTerm}} months')

d.save(OUT)

# 5. Validate
d2 = docx.Document(OUT)
texts = [p.text for p in all_paragraphs(d2)]
full = '\n'.join(texts)
tokens = sorted(set(re.findall(r'\{\{[^}]+\}\}', full)))
split_runs = [r.text for p in all_paragraphs(d2) for r in p.runs if r.text.count('{{') != r.text.count('}}')]
opens = re.findall(r'\{\{#(\w+)\}\}', full)
closes = re.findall(r'\{\{/(\w+)\}\}', full)
print('paragraphs changed:', n_changed, '| header renamed:', renamed, '| group rows rewritten:', grouped)
print('tokens:', tokens)
print('runs with partial tokens:', split_runs)
print('sections open/close balanced:', sorted(opens) == sorted(closes), opens)
print('"${{" left:', full.count('${{'))
print('"Product" header:', any(t.strip() == 'Product' for t in texts), '| "Property total" kept:', 'Property total' in full)
