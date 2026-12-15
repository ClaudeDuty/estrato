# Contributing to Estrato

How to build and test is in [README.md](README.md). Comments in the code cite the rules below by
number. Codes such as RF24 or decision AX come from internal design notes that are not published.

## Layout

- `src/estrato.lpi`, `src/estrato.lpr`: main project (target x86_64-win64)
- `src/core/`: non-visual units, no LCL dependencies (uCrypto, uVault, uStore, uRepo,
  uNotebook, uSearch, uDiff, uActivityLog)
- `src/core/uSession.pas`: the entry point for the interface and the CLI (vault, repository,
  drafts and activity log together; records activity by itself)
- `src/cli/`: `estrato-cli`, console tool over `TSession` (prints text, never writes it to disk)
- `src/forms/`: LCL forms only, no business logic
- `src/estrato.svg`: the icon (vector source); `src/estrato.ico` is made from it by
  `tools/make_icon.py`
- `src/languages/`: .po translation files (a post-build step copies them to `bin/languages`)
- `docs/FORMAT.md`: exact description of the `.estrato` file, per format version
- `tests/`: FPCUnit console runner; `tests/fixtures/`: sample notebooks for every format version
  (never modified: tests open a temporary copy)
- `libs/`: HashLib4Pascal, SimpleBaseLib4Pascal, CryptoLib4Pascal (git submodules, pinned)
- `bin/`: build output and sqlite3.dll (x64), not committed
- `release/`: Release builds with their translations and sqlite3.dll, not committed

## Tools

- Build the Linux package, on Linux: `sh tools/release_linux.sh <version>`. It uses the build mode
  `Release Linux` with Qt 6.
- Create the fixture of the current format version (once, then commit it):
  `lazbuild tests/make_fixture.lpi`, then `bin/make_fixture`. It writes
  `tests/fixtures/v<N>-basic.*` for the version this build writes and never overwrites a fixture.
  The activity log inside a fixture records the computer name, and the passwords of the fixtures
  are public: set the `COMPUTERNAME` variable to a placeholder before running it.
- Regenerate the icon after changing it: `python tools/make_icon.py` (needs Pillow; not part of
  the build), then rebuild the app. Its drawing must match `src/estrato.svg`; PNG only for the
  256 px entry (the LCL rejects PNG at other sizes).

## Rules

1. English everywhere in code: identifiers, comments, commit messages, file format names, technical docs.
2. No hardcoded UI text: every user-visible string is a `resourcestring`. Build messages with `Format`
   and full sentences. Commit descriptions are stored as kind + parameters and rendered at display time.
   Control captions (buttons, menu items, dialog titles, field labels, column headers) use Title Case
   ("Move to Trash", "New Page"; short articles, prepositions and conjunctions stay lowercase unless
   first); messages, hints and status text use sentence case. Same rule in translations (decision AX).
   New strings also get their pt-BR entry in `src/languages/estrato.pt_BR.po`.
3. Never implement cryptographic primitives. All crypto goes through `uCrypto`. KDF: Argon2id.
   Cipher: AES-256-GCM, random nonce per object, never reused. AAD = object kind + id + format version.
4. Never write plaintext notebook content to disk: no temp files, logs, .ini entries or crash reports
   containing note text, titles or search terms.
5. Keys and passwords live in `TBytes` buffers that are wiped after use. Never in `String`.
6. Nothing is ever deleted: every change appends a commit (permanent deletion was dropped, decision
   CI). The only exception is old search terms (decision BP).
7. The file format is versioned. Any format change requires a migration and a test that opens a
   fixture from `tests/fixtures/` created with the previous version.
8. Core units must not use LCL units, so they can be tested from the console runner.
9. Every core change ships with FPCUnit tests. Crypto tests use official vectors (RFC 9106 for
   Argon2id, NIST for AES-GCM) plus encrypt -> close -> reopen round trips.
10. Do not add new dependencies without discussing them first in an issue.
