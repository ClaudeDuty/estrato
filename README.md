# Estrato

An encrypted plain-text notebook for Windows and Linux with git-like versioning, written in Free
Pascal and Lazarus. The Linux version is experimental.

A notebook is a single `.estrato` file. Page text, titles, the page tree and the history are all
encrypted in it. Every change adds a version and no version is ever deleted, so any earlier text
can be read, compared or restored.

![The main window, with the page tree and the text of a page](docs/images/main.png)

## Features

- Tree of pages and subpages, plain UTF-8 text
- Pages open read-only; Edit and Commit make a new version, with an optional message
- Encrypted drafts while editing
- Page and notebook history with a line diff; restore one page or the whole notebook
- Find and replace in a page or in the whole notebook (normal, extended and regular expressions)
- Up to 8 passwords per notebook, an optional recovery key, and master key replacement
- Automatic lock when idle, when minimized or when the computer sleeps
- Encrypted backups, manual and automatic
- English and Brazilian Portuguese interface
- `estrato-cli`, a command-line tool for the same files

## Screenshots

What a version changed, in the history of a page:

![Page history with removed lines in red and added lines in green](docs/images/history.png)

A search in the whole notebook:

![Search results grouped by page, below the text](docs/images/search.png)

The pictures show a demo notebook on Linux. On Windows, Estrato uses the native controls.

## Security

- Key derivation: Argon2id, calibrated on the computer that creates the password
- Encryption: AES-256-GCM with a random nonce per object
- The primitives come from CryptoLib4Pascal and HashLib4Pascal; Estrato implements none of its own
- **There is no way to recover a notebook without a password or its recovery key**

The file does not hide everything. Without a password, anyone with the file can see:

- the approximate number and size of the objects, and the number of drafts
- the number of password slots, and whether there is a recovery key
- how many wrong passwords were typed since the last unlock, and when the last one was

Estrato does not protect against malware on the computer while a notebook is open. It comes
without warranty, so keep backups.

[docs/FORMAT.md](docs/FORMAT.md) describes the file format exactly.

## Build

### Windows

You need 64-bit Windows, 64-bit Lazarus with Free Pascal 3.2.2 or newer, and Git.

1. Clone with the submodules: `git clone --recurse-submodules https://github.com/ClaudeDuty/estrato.git`
2. Download the x64 SQLite DLL (`sqlite-dll-win-x64-*.zip`) from
   [sqlite.org](https://www.sqlite.org/download.html) and put `sqlite3.dll` in a `bin` folder at
   the root of the project.
3. Build from the root, with the Lazarus folder in the PATH:

```
lazbuild src/estrato.lpi
lazbuild src/cli/estrato_cli.lpi
```

The programs go to `bin/`. Run `bin/estrato-cli` without arguments for its help.

For a Release build add `--build-mode=Release`. It goes to `release/`, with the translations and
`sqlite3.dll`, ready to copy to another computer.

If `lazbuild` reports a missing package, open the three `.lpk` files under `libs/` in the IDE once
and compile them in this order: HashLib4Pascal, SimpleBaseLib4Pascal, CryptoLib4Pascal.

### Linux

On Debian 13, with the submodules in place:

```
sudo apt install fpc lazarus libqt6pas-dev libsqlite3-0
sh tools/release_linux.sh 1.1.0
```

The package goes to `release/`. The application uses Qt 6, because the GTK 2 edit control has no
undo.

## Tests

On Linux, add `--os=linux --ws=nogui` to the first command.

```
lazbuild tests/estrato_tests.lpi
bin/estrato_tests --all --format=plain
```

## Documentation

- [docs/MANUAL.md](docs/MANUAL.md): user manual, with every shortcut and command
  ([em português](docs/MANUAL.pt-BR.md))
- [CONTRIBUTING.md](CONTRIBUTING.md): layout of the source and the rules of the project
- [docs/FORMAT.md](docs/FORMAT.md): the `.estrato` file format

Comments in the code cite requirements and design decisions by code, such as RF24 or decision AX.
They come from internal design notes that are not published here.

## License

MIT, see [LICENSE](LICENSE). The libraries under `libs/` are separate projects with their own MIT
licenses. `src/languages/lclstrconsts.pt_BR.po` comes from Lazarus and keeps its license.
