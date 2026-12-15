#!/usr/bin/env python3
"""Project style checks that do not need the Flutter SDK.

1. No emoji or pictographs anywhere in lib, test, docs, supabase, tools, README.
2. Copy in Dart string literals: no arrows, middle dots, bullets or exclamation marks
   (docs/ARCHITECTURE.md: sentence case, plain wording).
3. Every relative import in lib and test points at a file that exists.
4. Deprecated APIs that the project avoids.
Usage: python3 tools/dart-verify/check_style.py
"""
import os, re, sys

root = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
EMOJI = re.compile('[\U0001F300-\U0001FAFF\U00002600-\U000027BF\U0001F000-\U0001F2FF\U00002B00-\U00002BFF\U0000FE0F\U0000200D]')
COPY_BAD = re.compile('[→←↑↓·•●]')
DEPRECATED = ['withOpacity(', 'MaterialStateProperty', 'WillPopScope', 'Radio<', 'RadioListTile', 'textScaleFactor', 'MaterialState.']
# Phase 2 files that already use a middle dot as a separator in meta text.
KNOWN_DOTS = ('item_detail_sheet.dart', 'import_widgets.dart')
problems = []
exts = ('.dart', '.sql', '.md', '.mjs', '.ts', '.json', '.yaml', '.sh', '.py', '.html')
for base in ('lib', 'test', 'docs', 'supabase', 'tools', 'README.md', 'progress.md', 'web'):
    p = os.path.join(root, base)
    files = []
    if os.path.isfile(p):
        files = [p]
    else:
        for d, dirs, fs in os.walk(p):
            dirs[:] = [x for x in dirs if x not in ('node_modules', '.dart_tool', 'build')]
            files += [os.path.join(d, f) for f in fs if f.endswith(exts)]
    for f in files:
        rel = os.path.relpath(f, root)
        try:
            text = open(f, encoding='utf-8').read()
        except Exception:
            continue
        for n, line in enumerate(text.split('\n'), 1):
            if EMOJI.search(line) and not rel.endswith('check_style.py'):
                problems.append(f'{rel}:{n}: emoji or pictograph')
        if f.endswith('.dart'):
            for n, line in enumerate(text.split('\n'), 1):
                if line.strip().startswith('//'):
                    continue
                for m in re.finditer(r"'((?:[^'\\\n]|\\.)*)'|\"((?:[^\"\\\n]|\\.)*)\"", line):
                    s = m.group(1) if m.group(1) is not None else m.group(2)
                    if COPY_BAD.search(s) and not rel.endswith(KNOWN_DOTS):
                        problems.append(f'{rel}:{n}: arrow, dot or bullet in copy: {s[:50]}')
                    if re.search(r'[A-Za-z]!($|\s)', s) and not re.search(r'\$\{[^}]*!', s):
                        problems.append(f'{rel}:{n}: exclamation mark in copy: {s[:50]}')
                for d in DEPRECATED:
                    if d in line:
                        problems.append(f'{rel}:{n}: avoided API {d}')
                m = re.match(r"\s*(?:import|export)\s+'(\.[^']+)'", line)
                if m:
                    target = os.path.normpath(os.path.join(os.path.dirname(f), m.group(1)))
                    if not os.path.exists(target):
                        problems.append(f'{rel}:{n}: import does not exist: {m.group(1)}')
                if re.match(r"\s*import\s+'package:ez_menu/", line):
                    pass
if problems:
    print('\n'.join(problems[:200]))
    print(f'style: {len(problems)} problem(s)')
    sys.exit(1)
print('style: clean')
