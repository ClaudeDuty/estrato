# Estrato notebook file format

Contents: [Version 3 (frozen)](#version-3-frozen-2026-12-03) ·
[Version 2 (frozen)](#version-2-frozen-2026-12-02) ·
[Version 1 (frozen)](#version-1-frozen-2026-12-02)

This document describes the `.estrato` file exactly as written by the code. It is the reference
for compatibility: a change to anything below is a format change and needs a new format version,
a migration, and a test that opens a fixture of the previous version (CONTRIBUTING.md, rule 7).

Fixtures: `tests/fixtures/v<N>-*.estrato`, with their passwords in the matching `.txt` file.

## Version 3 (frozen 2026-12-03)

Everything in version 2 stays as it is: no new tables or columns, the same encryption and AADs.
Version 3 adds two commit kinds and one log event, which a version 2 reader would reject, so
the version number goes up and older builds refuse the file ("update Estrato"). It was frozen
at the end of phase 5 with the fixture `v3-basic` (decision CD), which contains both new commit
kinds (a replace in three pages, then a notebook restore) and the event `search_cleared`.
Nothing is ever deleted from the file: permanent deletion was dropped (decision CI).

### Migration from version 2

After a successful unlock: `VACUUM INTO '<file>.v2-backup'` (or `-2`, `-3`, ...), then, in one
transaction, `user_version = 3` and `meta.format_version = 3`. No data is rewritten.

### New commit kinds

The commit payload keeps its layout (version 2). `page` is empty for `replace` and
`restore_notebook`; every other commit names a page.

| `kind` | `params` |
| --- | --- |
| `replace` | `{"pages":["<uuid>",...],"find":"<object id hex>","with":"<object id hex>"}` |
| `restore_notebook` | `{"source":"<hash hex of the commit whose notebook came back>"}` |

`replace` (RF34): one commit for a replacement in several pages. `find` and `with` are objects
of kind `message` holding the two terms, so they are encrypted like any text. The terms are
kept as typed (a regular expression and its template included); the search options are not
kept (decision CM). `pages` lists, in the tree's order, only the pages whose text changed; it is
never empty, and `with` may hold an empty text.

`restore_notebook` (phase 5.4): the tree of `source`, plus the pages created after it, kept
in the Trash (only the top page of each new branch is marked deleted). Refused when an object
that tree references is missing from the file.

### New log event

`search_cleared`: the search history was cleared (no term is recorded). The event `purge`,
reserved in version 2, is never written.

## Version 2 (frozen 2026-12-02)

Everything in version 1 stays as it is. Version 2 adds the notebook content and its history.
Fixture: `tests/fixtures/v2-basic.estrato`. Two notes (decision AE): the payload of `search_history` rows is defined in phase 4 (every v2 file has the table empty, so no migration is needed); anything new that the purge of phase 5 needs in the file becomes version 3, with a migration.

### Note on AAD prefixes

AAD strings start with `estrato/v1/`. That `v1` is the version of the *encryption scheme*
(AAD layout, envelope), not of the file format, so migrating the file never requires
re-encrypting existing data. It changes only if the scheme itself changes.

### Migration from version 1

Done only after a successful unlock (a wrong password changes nothing):

1. `VACUUM INTO '<file>.v1-backup'` (or `-backup-2`, `-3`, ... if taken): a consistent copy,
   as encrypted as the original.
2. In one transaction: create the version 2 tables, set `user_version = 2` and
   `meta.format_version = 2`.

### New tables

```sql
CREATE TABLE objects (
  id BLOB PRIMARY KEY NOT NULL,
  payload BLOB NOT NULL)
CREATE TABLE commits (
  seq INTEGER PRIMARY KEY NOT NULL,
  hash BLOB NOT NULL UNIQUE,
  parent_hash BLOB,
  tree_id BLOB NOT NULL,
  payload BLOB NOT NULL)
CREATE TABLE refs (
  name TEXT PRIMARY KEY NOT NULL,
  hash BLOB NOT NULL)
CREATE TABLE drafts (
  page_id TEXT PRIMARY KEY NOT NULL,
  payload BLOB NOT NULL)
CREATE TABLE activity_log (
  seq INTEGER PRIMARY KEY NOT NULL,
  payload BLOB NOT NULL)
CREATE TABLE search_history (
  seq INTEGER PRIMARY KEY NOT NULL,
  payload BLOB NOT NULL)
```

`search_history` (phase 4, RF35): one row per search term, sealed with
AAD = `estrato/v1/search/<seq>`; plaintext `{"v":1,"kind":"find"|"replace","term":"..."}`.
Repeating a term deletes its older row; only the newest 20 terms of each kind are kept, and the
history can be cleared. These are the only rows ever deleted outside the purge (decision BP).

### Locking

The file is opened with `PRAGMA locking_mode=EXCLUSIVE` and an exclusive lock is taken at once
(`BEGIN EXCLUSIVE; COMMIT`), so a second window or program cannot open the same notebook
while it is open ("already open elsewhere").

### Activity log (RF70-RF75)

Append-only. Each row: `seq` 1, 2, 3, ... and a payload sealed with the object subkey,
AAD = `estrato/v1/activity/<seq>`, over compact JSON:

```json
{"v":1,"time":"<UTC>","host":"<computer name>","event":"<event>",
 "page":"<uuid or empty>","detail":"<text>","number":<integer>,"at":"<UTC or empty>"}
```

Events: `open`, `lock` (detail `manual`/`auto`), `unlock`, `edit_begin`, `edit_end` (detail
`committed`/`draft`/`discarded`), `commit` (detail = commit kind, number = commit seq; written
in the commit's transaction), `failed_attempts` (number = count, at = time of the last one),
`password_changed`, `password_added`, `password_removed`, `recovery_key_added` (number = slot
id), `rekey` (number = slots kept), `migrate` (detail = backup file name, number = new format
version), `verify` (number = issues), and `purge`, `import`, `export`, `backup` for later
phases. Records never contain titles or text, only page ids.

### Rekey (RF07)

A new master key re-encrypts everything in one transaction: every object reachable from the
history is re-sealed and gets a new id (HMAC with the new blob-id key); trees are rewritten
with the new ids; the chain is rebuilt in the same order with new tree ids, message ids,
revert sources, parent links and hashes; `HEAD` moves to the new last hash; drafts (base
remapped), the activity log and the search history are re-sealed; only the kept key slots
remain. Unreferenced objects are dropped; already missing (purged) objects stay missing.

### Drafts

At most one row per page (RF26); each save replaces it, a commit of the page deletes it in the
same transaction. `page_id` is in clear (it reveals how many drafts exist, nothing else).

```
payload = sealed envelope (as for objects), key = object subkey,
          AAD = "estrato/v1/draft/<page id>"
envelope plaintext = {"v":1,"base":"<HEAD hash hex when the edit began>",
                      "saved":"YYYY-MM-DDThh:mm:ssZ","text":"<the text>"}
```

A draft is stale when the page's text changed after `base`.

### Commits and HEAD

The history is linear. `refs` holds `HEAD` (the hash of the last commit); a notebook with no
commits has no `HEAD` row and an empty tree. Each change appends one row to `commits`:

| Column | Content |
| --- | --- |
| `seq` | 1, 2, 3, ... |
| `parent_hash` | `hash` of the previous commit; NULL for the first |
| `tree_id` | Object id of the `tree` object: the whole notebook after the change |
| `payload` | Sealed with the object subkey, AAD = `estrato/v1/commit/<seq>/<parent hex, or none>/<tree hex>` |
| `hash` | SHA-256(`parent_hash` ‖ `tree_id` ‖ `payload`), with an empty `parent_hash` for the first |

The AAD binds the payload to its position: pointing a commit at another tree or parent, or
reordering commits, makes the payload fail to authenticate even if the unkeyed hashes are
recomputed.

Payload (before sealing), compact UTF-8 JSON:

```json
{"v":1,"time":"YYYY-MM-DDThh:mm:ssZ","kind":"<kind>","page":"<uuid>",
 "params":{...},"message":"<object id hex, or empty>"}
```

| `kind` | `params` |
| --- | --- |
| `create`, `edit`, `rename`, `reorder`, `restore` | `{}` |
| `move` | `{"from":"<uuid or empty>","to":"<uuid or empty>"}` (empty = top level) |
| `delete` | `{"children":true}` if the subpages went along, `false` if they moved up |
| `revert` | `{"source":"<hash hex of the commit whose text came back>"}` |

Payloads hold ids and positions only: titles, text and messages are objects, so a purge can
remove them without rewriting any commit. Descriptions ("Renamed X to Y") are built when shown
(RF65).

### Trash semantics

A page in the Trash has `deleted: true`. When it was deleted with its subpages, only the page
itself is marked: its descendants are hidden because an ancestor is deleted, and come back when
it is restored. A page is visible when neither it nor any ancestor is deleted.

### Objects

Page text (`content`), page titles (`title`), trees (`tree`) and commit messages (`message`).
The kind is not stored; it is known from whoever references the id.

```
id      = HMAC-SHA256(blob-id subkey, kind || 0x00 || plaintext)      (32 bytes)
payload = sealed envelope, key = object subkey,
          AAD = "estrato/v1/object/<kind>/<id as lower-case hex>"
```

Identical plaintext of the same kind is stored once. Envelope (the plaintext that is sealed):

| Bytes | Content |
| --- | --- |
| 0 | Encoding: 0 = stored, 1 = zlib (RFC 1950). zlib only when it is smaller |
| 1-4 | Plaintext length, UInt32 little endian |
| 5-8 | Body length, UInt32 little endian |
| 9 .. 9+body-1 | Body |
| rest | Zero bytes, up to a multiple of 256 (at least 256) |

Readers reject a non-zero padding byte, an unknown encoding, inconsistent lengths, or a
plaintext above 256 MiB.

### Tree object

UTF-8 JSON, compact (no whitespace), pages sorted by `id`:

```json
{"v":1,"pages":[{"id":"<uuid>","parent":"<uuid or empty>","order":0,
 "title":"<object id hex>","content":"<object id hex>","deleted":false,
 "created":"YYYY-MM-DDThh:mm:ssZ","modified":"YYYY-MM-DDThh:mm:ssZ"}]}
```

Exactly these keys, in this order. `id` and `parent` are lower-case UUIDs (`parent` empty for
a top-level page); `order` is an integer (position among siblings); object ids are 64
lower-case hex digits. Readers reject unknown keys, wrong types, missing parents and cycles.

## Version 1 (frozen 2026-12-02)

Version 1 holds only the vault: settings and key slots. Notebook content (objects, commits,
drafts, logs) arrives in version 2.

### Container

A single SQLite 3 database file.

| Item | Value |
| --- | --- |
| `PRAGMA application_id` | `0x45535452` (ASCII "ESTR"), decimal 1163088978 |
| `PRAGMA user_version` | `1` (the format version) |
| `PRAGMA journal_mode` | `DELETE` (no `-wal` / `-shm` side files) |
| `PRAGMA secure_delete` | `ON` (set on every connection) |

A reader must refuse a file whose `application_id` differs, whose `user_version` is below 1, or
whose `meta.format` is not `estrato` ("not a notebook"), and a file whose `user_version` is
higher than the versions it knows ("format too new").

The file and its first key slot are created in one transaction: a file without a committed slot
has `application_id = 0` and is not a notebook.

### Table `meta`

```sql
CREATE TABLE meta (
  key TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL)
```

Plain text, readable before unlocking. Nothing secret is stored here.

| Key | Value |
| --- | --- |
| `format` | `estrato` |
| `format_version` | `1` |
| `cipher` | `AES-256-GCM` |
| `kdf` | `Argon2id` |
| `notebook_id` | Random UUID, lower case, no braces. Never changes |
| `failed_attempts` | Wrong passwords since the last successful unlock (decimal) |
| `last_failed_at` | UTC time of the last wrong password, `YYYY-MM-DDThh:mm:ssZ`, or empty |
| `last_slot` | `slot_id` of the last successful unlock, or `0` |

### Table `key_slots`

```sql
CREATE TABLE key_slots (
  slot_id INTEGER PRIMARY KEY CHECK (slot_id BETWEEN 1 AND 8),
  kind TEXT NOT NULL CHECK (kind IN ('password', 'recovery')),
  kdf_params TEXT NOT NULL,
  salt BLOB NOT NULL,
  wrapped_master_key BLOB NOT NULL,
  label BLOB NOT NULL)
```

| Column | Content |
| --- | --- |
| `slot_id` | 1 to 8. New slots take the lowest free number |
| `kind` | `password` (chosen by the user) or `recovery` (generated recovery key). Stored in clear: it reveals whether a recovery key exists |
| `kdf_params` | Argon2id parameters, see below |
| `salt` | 16 random bytes for Argon2id |
| `wrapped_master_key` | Sealed master key (32 bytes), key = KEK, AAD = `estrato/v1/slot/<slot_id>` |
| `label` | Sealed UTF-8 label, key = `slot-label` subkey, AAD = `estrato/v1/slot-label/<slot_id>` |

### Sealed data

Every encrypted value uses AES-256-GCM with a fresh random 96-bit nonce and a 128-bit tag, and is
stored as one blob:

```
nonce (12 bytes) || ciphertext (same length as the plaintext) || tag (16 bytes)
```

### Key derivation

```
KEK        = Argon2id(password, salt, kdf_params), version 0x13, 32 bytes,
             no secret, no associated data
master key = 32 random bytes, unwrapped from any slot with its KEK
subkey(X)  = HKDF-SHA256(IKM = master key, salt = empty, info = X, length 32)
```

| Subkey | HKDF info (ASCII) | Used for |
| --- | --- | --- |
| object | `estrato/v1/subkey/object` | Notebook content (from version 2) |
| blob-id | `estrato/v1/subkey/blob-id` | HMAC-SHA256 ids of content blobs (from version 2) |
| slot-label | `estrato/v1/subkey/slot-label` | Slot labels |

### `kdf_params` text

```
argon2id;v=19;m=<memory KiB>;t=<iterations>;p=<parallelism>
```

Exactly five fields in this order, `;`-separated, decimal integers. Readers must reject anything
else, and values outside: 8 × p ≤ m ≤ 4 194 304 (4 GiB), 1 ≤ t ≤ 100, 1 ≤ p ≤ 16. A slot with
invalid parameters is skipped; if no slot opens and one was invalid, the file is reported as
damaged.

Defaults when creating a slot: m = 131072 (128 MiB), p = 4, t calibrated to about one second on
the creating machine, minimum 3.

### Passwords and recovery keys

- A password is used as its UTF-8 bytes, exactly as typed, without Unicode normalization.
- A recovery key is 160 random bits written as 32 Crockford base32 characters
  (`0123456789ABCDEFGHJKMNPQRSTVWXYZ`), displayed in 8 groups of 4 separated by `-`.
  The bytes given to Argon2id are the canonical form: the 32 upper-case characters without
  separators. Input normalization: case-insensitive; spaces, tabs and `-` ignored;
  `O` → `0`; `I` and `L` → `1`.
- Unlock order: if the input normalizes to a recovery key, `recovery` slots are tried first with
  the canonical form; then `password` slots with the raw input. Within each kind, the
  `last_slot` is tried first.
