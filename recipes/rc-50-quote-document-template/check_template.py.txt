# RC-50 pre-deploy checks for a Word quote template and its two data mappers.
# Usage: python3 -I check_template.py <template.docx|.dt> [--meta X.dt-meta.xml] [--extract X.rpt-meta.xml]
#        [--transform Y.rpt-meta.xml] [--expect-extract 70] [--expect-transform 68] [--write-tokens]
# Exit code 0 = all checks pass. --write-tokens rewrites <tokenList> in --meta from the Word file.
import re, sys, zipfile, argparse

ap = argparse.ArgumentParser()
ap.add_argument('docx')
ap.add_argument('--meta'); ap.add_argument('--extract'); ap.add_argument('--transform')
ap.add_argument('--expect-extract', type=int); ap.add_argument('--expect-transform', type=int)
ap.add_argument('--write-tokens', action='store_true')
a = ap.parse_args()
fails = []

z = zipfile.ZipFile(a.docx)
names = z.namelist()
parts = sorted(n for n in names if re.match(r'word/header\d*\.xml$', n)) + ['word/document.xml'] + \
        sorted(n for n in names if re.match(r'word/footer\d*\.xml$', n))
TOK = re.compile(r'\{\{\s*([#/^]?)\s*([^{}]+?)\s*\}\}')

tokens, stack, split = [], [], 0
for part in parts:
    xml = z.read(part).decode('utf8')
    for p in re.findall(r'<w:p[ >].*?</w:p>', xml, re.S):
        runs = re.findall(r'<w:t(?: [^>]*)?>([^<]*)</w:t>', p)
        whole = ''.join(runs)
        inrun = sum(len(TOK.findall(r)) for r in runs)
        found = TOK.findall(whole)
        if len(found) != inrun or any(('{{' in r) != ('}}' in r) for r in runs):
            split += 1
            fails.append(f'{part}: placeholder split across Word runs: {whole[:90]!r}')
        for kind, name in found:
            if kind == '#':
                stack.append(name)
            elif kind == '/':
                if not stack or stack[-1] != name:
                    fails.append(f'section close {{{{/{name}}}}} does not match open {stack[-1] if stack else "(none)"}')
                else:
                    stack.pop()
            else:
                t = ':'.join(stack + [name])
                if t not in tokens: tokens.append(t)
if stack: fails.append('unclosed sections: ' + ', '.join(stack))
print(f'placeholders: {len(tokens)} tokens, {split} split paragraph(s)')

if a.meta:
    m = open(a.meta).read()
    cur = re.search(r'<tokenList>([^<]*)</tokenList>', m)
    cur = cur.group(1).split(',') if cur else []
    missing = [t for t in tokens if t not in cur]
    extra = [t for t in cur if t not in tokens]
    print(f'tokenList: {len(cur)} in meta; missing from meta {missing or "none"}; not in Word {extra or "none"}')
    if a.write_tokens:
        new = '<tokenList>' + ','.join(tokens) + '</tokenList>'
        m = re.sub(r'<tokenList>[^<]*</tokenList>', new, m) if '<tokenList>' in m else m
        open(a.meta, 'w').write(m); print('tokenList rewritten from the Word file')
    elif missing:
        fails.append('tokenList is stale (run with --write-tokens)')

for label, path, expect, need_enabled in (('extract', a.extract, a.expect_extract, False),
                                          ('transform', a.transform, a.expect_transform, True)):
    if not path: continue
    s = open(path).read()
    items = re.findall(r'<omniDataTransformItem>.*?</omniDataTransformItem>', s, re.S)
    dis = [re.search(r'<outputFieldName>([^<]*)', i).group(1) for i in items if '<disabled>true</disabled>' in i]
    keys = [re.search(r'<globalKey>([^<]*)', i).group(1) for i in items]
    print(f'{label}: {len(items)} items, {len(dis)} disabled, {len(keys) - len(set(keys))} duplicate keys')
    if expect is not None and len(items) != expect: fails.append(f'{label}: {len(items)} items, expected {expect}')
    if need_enabled and dis: fails.append(f'{label}: disabled items {dis} (e.g. CreatedDate must be enabled)')
    if len(keys) != len(set(keys)): fails.append(f'{label}: duplicate globalKeys')

print('RESULT:', 'PASS' if not fails else 'FAIL')
for f in fails: print(' -', f)
sys.exit(1 if fails else 0)
