#!/usr/bin/env python3
"""Builds docs/llms.txt and docs/llms-full.txt from the AltoFile symbol graph.

Usage: llms.py <AltoFile.symbols.json> <package root>

Run through script/llms.sh, which dumps the symbol graph first. Python 3
standard library only. The output is deterministic: the same sources give
byte-identical files.
"""
import argparse
import json
import os
import re
import sys

MODULE = 'AltoFile'
REPO_BLOB = 'https://github.com/altoswift/file/blob/main'
CATALOG = f'Sources/{MODULE}/{MODULE}.docc'
MAX_FULL_BYTES = 200 * 1024

TYPE_KINDS = {'swift.struct', 'swift.enum', 'swift.class', 'swift.protocol',
              'swift.actor', 'swift.typealias'}
SECTIONS = [
    ('Cases', {'swift.enum.case'}),
    ('Initializers', {'swift.init'}),
    ('Properties', {'swift.property', 'swift.subscript'}),
    ('Methods', {'swift.method'}),
    ('Static', {'swift.type.method', 'swift.type.property', 'swift.type.subscript',
                'swift.func.op'}),
]
# Conformances the compiler adds to every type; they carry no information.
IMPLIED = {'Copyable', 'Escapable', 'SendableMetatype', 'BitwiseCopyable'}
CALLOUT = re.compile(r'^- (Parameters:|Parameter \S+:|Returns:|Throws:)')


# Markdown helpers ---------------------------------------------------------

def symbol_text(path):
    """``AltoFile/FileStore/rename(_:to:)`` -> FileStore.rename(_:to:)."""
    parts = path.split('/')
    if len(parts) > 1 and parts[0] == MODULE:
        parts = parts[1:]
    # Drop DocC disambiguation suffixes such as -(Double) or -1a2b3.
    parts = [re.sub(r'-(\(.*\)|[0-9a-z]{4,6}|swift\.\w+)$', '', p) for p in parts]
    return '.'.join(parts)


def plain_links(text, titles):
    """Turns DocC symbol and article links into plain Markdown, outside code fences."""
    out, fenced = [], False
    for line in text.split('\n'):
        if line.lstrip().startswith('```'):
            fenced = not fenced
        elif not fenced:
            line = re.sub(r'``([^`]+)``', lambda m: '`' + symbol_text(m.group(1)) + '`', line)
            line = re.sub(r'<doc:([^>]+)>', lambda m: titles.get(m.group(1), m.group(1)), line)
        out.append(line)
    return '\n'.join(out)


def strip_directives(text):
    """Removes DocC-only directives (@Metadata { ... }, @Options(...), ...)."""
    out, depth = [], 0
    for line in text.split('\n'):
        stripped = line.strip()
        if depth:
            depth += stripped.count('{') - stripped.count('}')
            continue
        if re.match(r'^@[A-Z]\w*', stripped):
            depth = stripped.count('{') - stripped.count('}')
            continue
        out.append(line)
    return re.sub(r'\n{3,}', '\n\n', '\n'.join(out))


def anchor(title):
    """GitHub heading anchor."""
    return re.sub(r'[^a-z0-9 _-]', '', title.lower()).replace(' ', '-')


def first_paragraph(lines):
    para = []
    for line in lines:
        if not line.strip():
            if para:
                break
            continue
        para.append(line.strip())
    return ' '.join(para)


# Symbol graph -------------------------------------------------------------

def declaration(symbol):
    text = ''.join(f['spelling'] for f in symbol.get('declarationFragments', []))
    return re.sub(r'\s+', ' ', text).strip()


def doc_lines(symbol):
    comment = symbol.get('docComment')
    if not comment or comment.get('module', MODULE) != MODULE:
        return []
    lines = [l['text'] for l in comment.get('lines', [])]
    while lines and not lines[-1].strip():
        lines.pop()
    return lines if any(l.strip() for l in lines) else []


def split_doc(lines):
    """Returns (abstract, discussion lines, callout lines)."""
    abstract, rest, i = [], [], 0
    while i < len(lines) and not lines[i].strip():
        i += 1
    while i < len(lines) and lines[i].strip() and not CALLOUT.match(lines[i]):
        abstract.append(lines[i].strip())
        i += 1
    rest = lines[i:]
    discussion, callouts, in_callout = [], [], False
    for line in rest:
        if CALLOUT.match(line):
            in_callout = True
            callouts.append(line.rstrip())
        elif in_callout and (line.startswith(' ') or line.startswith('\t')) and line.strip():
            callouts.append(line.rstrip())
        else:
            in_callout = False
            discussion.append(line.rstrip())
    while discussion and not discussion[0].strip():
        discussion.pop(0)
    while discussion and not discussion[-1].strip():
        discussion.pop()
    return ' '.join(abstract), discussion, callouts


def load(graph_path):
    graph = json.load(open(graph_path, encoding='utf-8'))
    symbols = {s['identifier']['precise']: s for s in graph['symbols']
               if s.get('accessLevel') in ('public', 'open')}

    def implicit(s):
        return '::SYNTHESIZED::' in s['identifier']['precise'] or 'location' not in s

    missing = sorted('/'.join(s['pathComponents']) for s in symbols.values()
                     if not implicit(s) and not doc_lines(s))
    members, conformances = {}, {}
    for rel in graph['relationships']:
        source, target = rel['source'], rel['target']
        if source not in symbols:
            continue
        if rel['kind'] in ('memberOf', 'requirementOf', 'optionalRequirementOf') and target in symbols:
            members.setdefault(target, set()).add(source)
        elif rel['kind'] == 'conformsTo':
            name = symbols[target]['names']['title'] if target in symbols \
                else rel.get('targetFallback', target).split('.')[-1]
            if name not in IMPLIED:
                conformances.setdefault(source, set()).add(name)
    return symbols, members, conformances, missing, implicit


def location_key(symbol):
    loc = symbol.get('location', {})
    pos = loc.get('position', {})
    return (os.path.basename(loc.get('uri', '')), pos.get('line', 0),
            pos.get('character', 0), symbol['names']['title'])


# Sources ------------------------------------------------------------------

def landing_order(root):
    """Type paths and article names in the order of the landing page's Topics."""
    text = open(os.path.join(root, CATALOG, f'{MODULE}.md'), encoding='utf-8').read()
    topics = text.split('## Topics', 1)[1]
    paths, articles = [], []
    for line in topics.split('\n'):
        m = re.match(r'^- <doc:([^>]+)>', line.strip())
        if m:
            articles.append(m.group(1))
        m = re.match(r'^- ``([^`]+)``', line.strip())
        if m:
            paths.append(symbol_text(m.group(1)))
    return paths, articles


def read_article(root, name):
    text = open(os.path.join(root, CATALOG, f'{name}.md'), encoding='utf-8').read()
    lines = strip_directives(text).strip().split('\n')
    title = lines[0].lstrip('#').strip()
    abstract = first_paragraph(lines[1:])
    return title, abstract, '\n'.join(lines)


def read_readme(root):
    text = open(os.path.join(root, 'README.md'), encoding='utf-8').read()
    sections = re.split(r'\n(?=## )', text)
    intro = sections[0].split('\n', 1)[1].strip()
    keep = [s.strip() for s in sections[1:]
            if s.split('\n', 1)[0][3:].strip() in ('Installation', 'Examples')]
    summary = first_paragraph(intro.split('\n'))
    package = re.search(r'^\s*(\.package\(url: .+\)),?$', text, re.MULTILINE)
    if not package:
        sys.exit('Missing SwiftPM dependency in README.md')
    return summary, intro, keep, package.group(1)


# Rendering ----------------------------------------------------------------

def render_member(symbol, titles):
    lines = [f'- `{declaration(symbol)}`']
    for line in doc_lines(symbol):
        lines.append('  ' + plain_links(line, titles) if line else '')
    return lines


def render_type(tid, name, symbols, members, conformances, implicit, titles, nested):
    symbol = symbols[tid]
    out = [f'## {name}', '', '```swift', declaration(symbol), '```', '']
    abstract, discussion, callouts = split_doc(doc_lines(symbol))
    body = [abstract, ''] + discussion + ([''] if discussion else []) + callouts
    out += plain_links('\n'.join(body).strip(), titles).split('\n') + ['']
    if conformances.get(tid):
        out += ['Conforms to: ' + ', '.join(sorted(conformances[tid])) + '.', '']
    if nested:
        out += ['Nested types: ' + ', '.join(f'`{n}`' for n in nested) + '.', '']
    listed = set()
    own = [symbols[m] for m in members.get(tid, [])
           if symbols[m]['kind']['identifier'] not in TYPE_KINDS
           and (not implicit(symbols[m]) or
                ('location' not in symbols[m] and symbols[m]['names']['title'] == 'init(rawValue:)'
                 and '::SYNTHESIZED::' not in symbols[m]['identifier']['precise']))]
    for title, kinds in SECTIONS:
        group = sorted((s for s in own if s['kind']['identifier'] in kinds), key=location_key)
        if not group:
            continue
        out += [f'### {title}', '']
        for s in group:
            out += render_member(s, titles)
        out.append('')
        listed.update(s['identifier']['precise'] for s in group)
    return out, listed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('graph_path')
    parser.add_argument('root')
    parser.add_argument('--check', action='store_true', help='Validate documentation without writing files')
    args = parser.parse_args()
    graph_path, root = args.graph_path, args.root
    symbols, members, conformances, missing, implicit = load(graph_path)
    if missing:
        print(f'Public symbols without a doc comment ({len(missing)}):', file=sys.stderr)
        for path in missing:
            print('  ' + path, file=sys.stderr)
        sys.exit(1)

    # Types by dotted path, nested types included.
    types = {'.'.join(s['pathComponents']): tid for tid, s in symbols.items()
             if s['kind']['identifier'] in TYPE_KINDS}
    order, article_names = landing_order(root)
    top = [p for p in order if p in types and '.' not in p]
    top += sorted(p for p in types if '.' not in p and p not in top)
    ordered = []
    for path in top:
        ordered.append(path)
        ordered += sorted(p for p in types if p.startswith(path + '.'))

    articles = [read_article(root, name) for name in article_names]
    titles = {name: art[0] for name, art in zip(article_names, articles)}
    summary, intro, readme_sections, package = read_readme(root)

    # llms-full.txt
    full = [f'# {MODULE} Documentation', '', intro, '']
    for section in readme_sections:
        full += [section, '']
    for _, _, body in articles:
        full += [plain_links(body, titles), '']
    full += ['# API Reference', '',
             f'Every public type of the {MODULE} module, in the order of the '
             'documentation landing page. Members are grouped by kind, in source order.', '']
    rendered = set(types.values())
    for path in ordered:
        nested = sorted(p for p in types if p.startswith(path + '.') and p.count('.') == path.count('.') + 1)
        lines, listed = render_type(types[path], path, symbols, members, conformances,
                                    implicit, titles, nested)
        full += lines
        rendered.update(listed)
    declared = {sid for sid, symbol in symbols.items() if not implicit(symbol)}
    omitted = sorted('/'.join(symbols[sid]['pathComponents']) for sid in declared - rendered)
    if omitted:
        sys.exit('Public declarations missing from the reference: ' + ', '.join(omitted))
    member_count = len(rendered) - len(types)
    full_text = re.sub(r'\n{3,}', '\n\n', '\n'.join(full)).strip() + '\n'

    # llms.txt
    index = [f'# {MODULE}', '', f'> {summary}', '',
             f'For Swift 6.4 or later on macOS 27 or iOS 27, add `{package}` and depend on '
             f'the `{MODULE}` product. Import `{MODULE}` and create a `FileStore` with a `FileExecutor`. '
             'Keep the original snapshot or bytes and pass them back when saving. '
             'Handle `FileError.conflict` without discarding the user’s edits. '
             'Writers that bypass coordination can still change a file during a save.', '', '## Docs', '']
    for name, (title, abstract, _) in zip(article_names, articles):
        index.append(f'- [{title}]({REPO_BLOB}/{CATALOG}/{name}.md): {plain_links(abstract, titles)}')
    index += [f'- [Full documentation]({REPO_BLOB}/docs/llms-full.txt): installation, examples, '
              f'{len(article_names)} guides and the public API reference', '', '## API', '']
    for path in ordered:
        abstract = split_doc(doc_lines(symbols[types[path]]))[0]
        index.append(f'- [{path}]({REPO_BLOB}/docs/llms-full.txt#{anchor(path)}): '
                     f'{plain_links(abstract, titles)}')
    index_text = '\n'.join(index) + '\n'

    print(f'{len(declared)} public declarations, all documented and included in the reference')
    full_bytes = len(full_text.encode('utf-8'))
    if full_bytes > MAX_FULL_BYTES:
        sys.exit('docs/llms-full.txt is over 200 KB')
    if args.check:
        return

    docs = os.path.join(root, 'docs')
    os.makedirs(docs, exist_ok=True)
    for name, text in (('llms.txt', index_text), ('llms-full.txt', full_text)):
        with open(os.path.join(docs, name), 'w', encoding='utf-8', newline='\n') as f:
            f.write(text)
    print(f'docs/llms.txt       {len(index_text.encode("utf-8")):>7} bytes  '
          f'{len(article_names)} articles, {len(ordered)} types')
    print(f'docs/llms-full.txt  {full_bytes:>7} bytes  '
          f'{len(article_names)} articles, {len(ordered)} types, {member_count} members')


if __name__ == '__main__':
    main()
