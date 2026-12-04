#!/usr/bin/env python3
"""Check staged files (default) or one Git revision without printing secrets."""
import argparse
import re
import subprocess
import sys
from pathlib import PurePosixPath


def git(*args):
    return subprocess.check_output(['git', *args])


def allowed(path):
    if path in {'.gitignore', 'LICENSE', 'UPSTREAM.md', 'Package.swift', 'README.md',
                'install.sh', 'app/AppIcon.icns', 'app/icon.png', 'app/Info.plist',
                'app/entitlements.plist', 'app/make_icns.sh', 'app/make_icon.swift',
                '.github/workflows/test.yml'}:
        return True
    p = PurePosixPath(path)
    return any(path.startswith(prefix) and p.suffix == suffix for prefix, suffix in [
        ('Sources/', '.swift'), ('Tests/', '.swift'), ('Tests/', '.py'),
        ('scripts/', '.sh'), ('scripts/', '.py'), ('docs/', '.md')])


RULES = {
    'local home path': re.compile(rb'/(?:Users|home)/[A-Za-z0-9_.-]+'),
    'OpenAI credential': re.compile(rb'\bsk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}'),
    'GitHub credential': re.compile(rb'\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'),
    'private key': re.compile(rb'-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----'),
    'account or tunnel ID': re.compile(rb'\b(?:tunnel_|proj_|org-)[A-Za-z0-9_-]{20,}'),
    'credential-bearing URL': re.compile(rb'https?://[^\s/@]+:[^\s/@]+@'),
    'AWS access key': re.compile(rb'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'),
    'email outside example domains': re.compile(rb'\b[A-Za-z0-9._%+-]+@(?!example\.(?:com|org|net)\b)[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b', re.IGNORECASE),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ref', help='Scan a committed revision instead of the index')
    args = parser.parse_args()
    if args.ref:
        records = git('ls-tree', '-rz', args.ref).split(b'\0')
    else:
        records = git('ls-files', '--stage', '-z').split(b'\0')
    failures = []
    count = 0
    for record in filter(None, records):
        meta, raw_path = record.split(b'\t', 1)
        fields = meta.decode().split()
        mode, oid = (fields[0], fields[2]) if args.ref else (fields[0], fields[1])
        path = raw_path.decode()
        count += 1
        if mode not in {'100644', '100755'} or not allowed(path):
            failures.append((path, 'unexpected file or mode'))
            continue
        data = git('cat-file', 'blob', oid)
        if len(data) > 2 * 1024 * 1024:
            failures.append((path, 'unexpectedly large source file'))
        for name, pattern in RULES.items():
            if pattern.search(data):
                failures.append((path, name))
        if path not in {'app/AppIcon.icns', 'app/icon.png'}:
            try:
                data.decode('utf-8')
            except UnicodeDecodeError:
                failures.append((path, 'unexpected binary data'))
    if not count:
        failures.append(('<repository>', 'no tracked files to scan'))
    for path, reason in failures:
        print(f'BLOCKED: {path}: {reason}', file=sys.stderr)
    if failures:
        return 1
    print(f'Publication check passed: {count} files; no configured pattern matches.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
