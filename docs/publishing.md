# Publishing source

Run the publication checks against the Git index before committing:

```sh
python3 scripts/check-publication.py
swift test
scripts/build-local.sh
python3 Tests/DotIntegrationTests.py
python3 Tests/InstallerTests.py
python3 Tests/PublicationTests.py
git diff --cached --check
```

The publication checker rejects unexpected files, local user paths, account IDs,
common credential formats, and private key headers. It reports filenames and
rule names, never matching secret values. This is a focused guardrail, not proof
that arbitrary files contain no sensitive information: review every staged diff.
Tests contain synthetic contacts, messages, identifiers, and throwaway databases.
Never copy production config, tunnel profiles, receipts, logs, screenshots, or
Messages data into this repository.

After committing, `scripts/package-source.sh` scans HEAD and creates a source-only
archive in ignored `dist/`, with its SHA-256 checksum. Generated apps, build
provenance, and debug symbols can contain local paths, so they are not included.

The ordinary test command is `swift test`. A broken local SwiftPM installation
must be repaired or tests run on a supported macOS CI host; a manual assertion
harness is not a substitute for a successful XCTest run.

Public commits use the publisher’s GitHub identity. Use a GitHub noreply email
if you do not want your personal email in public commit metadata. Preserve
LICENSE and UPSTREAM.md when redistributing.
