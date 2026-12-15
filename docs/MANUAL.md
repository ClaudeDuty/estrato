# Estrato user manual

[Versão em português](MANUAL.pt-BR.md)

This manual covers Estrato 1.0 and 1.1: the application (`estrato.exe`) and the command-line tool
(`estrato-cli.exe`). It describes the Windows version. For Linux, see also
[Estrato on Linux](#estrato-on-linux). Names in **bold** are the buttons, menu items and options of
the English interface.

**Contents**

1. [Getting started](#getting-started)
2. [The main window](#the-main-window)
3. [Pages](#pages)
4. [Writing and committing](#writing-and-committing)
5. [Search and replace](#search-and-replace)
6. [History and the Trash](#history-and-the-trash)
7. [Passwords and the recovery key](#passwords-and-the-recovery-key)
8. [Locking and the tray](#locking-and-the-tray)
9. [Backups](#backups)
10. [Verifying a notebook](#verifying-a-notebook)
11. [Preferences](#preferences)
12. [Keyboard and mouse shortcuts](#keyboard-and-mouse-shortcuts)
13. [Command-line tool](#command-line-tool)
14. [Questions and problems](#questions-and-problems)
15. [Estrato on Linux](#estrato-on-linux)

## Getting started

### Install

There is no installer. Extract the whole `.zip` to a folder and run `estrato.exe`. Keep
`sqlite3.dll` and the `languages` folder next to it.

Estrato saves its preferences in `estrato.ini`, next to the program when that folder can be
written, or in your user configuration folder otherwise. The file holds the location of the last
notebook and your options, never passwords, page text or search terms.

### Create a notebook

The first time, choose **New Notebook** in the welcome message. Later, use **Menu** >
**New Notebook...**

1. Choose where to save the `.estrato` file.
2. Type the password twice. The meter estimates its strength.
3. Give the password a name, such as "Personal". The name is encrypted too.
4. Click **Create**.

> **If you forget every password and have no recovery key, nobody can open the notebook.** Create
> a recovery key soon after creating a notebook: see
> [Passwords and the recovery key](#passwords-and-the-recovery-key).

### Open a notebook

Estrato asks for the password of the last notebook when it starts. To open a different one, click
**Open Another Notebook...** there, or use **Menu** > **Open Notebook...** One notebook is open at
a time.

If wrong passwords were typed since the notebook was last opened, Estrato says how many and when
the last one was.

## The main window

- **Toolbar**, at the top: **Menu**, **Lock**, **New Page**, **New Subpage**, **Search**,
  **History** and **Edit**. While you edit, **Edit** becomes **Commit**, with **Cancel** and a
  field for the commit message next to it.
- **Page tree**, on the left. Hide or show it with F9. Pages with an uncommitted draft are in bold.
  Rest the mouse on a page to see when it was created and modified.
- **Text**, on the right. Search results open in a panel below it.
- **Status bar**, at the bottom: the mode (read-only or editing), the line and column, when the
  page was modified, the version of the notebook, the zoom, and when the notebook was last opened.
  The name of the computer appears only if that was on another one. Rest the mouse on the bar to
  see everything in full.

Check the last opening now and then: if it was not you, someone may know your password.

## Pages

| To | Do this |
| --- | --- |
| Create a page after the selected one | **New Page** or Ctrl+N |
| Create a page inside the selected one | **New Subpage** or Ctrl+Shift+N |
| Rename the selected page | F2, or right-click > **Rename...** |
| Move a page into another | Drag it onto that page |
| Move a page to the top level | Drag it to the empty space of the tree |
| Choose the new place from a list | Right-click > **Move to...** |
| Change the order of pages | Ctrl+Up and Ctrl+Down in the tree |
| Move a page to the Trash | Del in the tree, or right-click > **Move to Trash** |

Several pages can have the same title. Estrato asks before a drag or a change of order; turn that
off in **Preferences...**, with **Confirm Before Dragging or Reordering Pages**.

If a page with subpages goes to the Trash, you choose between **Move Them to the Trash Too** and
**Keep Them Here**. Subpages you keep move up one level.

**Menu** > **Sort Pages Alphabetically** only changes how the tree is shown. Your own order is kept
and comes back when you turn it off. While it is on, pages cannot be reordered.

## Writing and committing

Pages always open read-only, so nothing changes by accident.

1. Click **Edit** or press Ctrl+E.
2. Write. Ctrl+D inserts the date and time.
3. If you like, type a message that describes the change, in the field next to **Commit**.
4. Click **Commit** or press Ctrl+S. Enter in the message field also commits.

Each commit makes a new version and returns to reading. If the text did not change, no version is
made. Creating, renaming, moving and deleting pages also make versions, right away.

### Leaving without a commit

Press Esc, choose another page or close the program, and Estrato asks what to do with the changes:

- **Commit**: save them as a new version.
- **Keep Draft**: keep them for later, without a new version.
- **Discard**: throw them away.
- **Cancel**: go on editing.

The **Cancel** button of the toolbar discards the changes, after asking.

### Drafts

While you edit, Estrato saves an encrypted draft about every 5 seconds, if the text changed. It
protects your work from a power failure and from the automatic lock. A page with a draft shows a
notice with **Commit**, **Continue Editing** and **Discard**. A page has one draft at most, and
drafts are not part of the history.

**Menu** > **Commit All Drafts** commits the drafts of every page.

## Search and replace

Open the search window with Ctrl+F (or **Search**) to find, or Ctrl+H to replace. It stays open
while you work in the text. It has four tabs.

| Tab | What it does |
| --- | --- |
| **Find** | Searches the current page |
| **Replace** | Replaces in the current page |
| **Find in Notebook** | Searches several pages |
| **Replace in Notebook** | Replaces in several pages, in a single new version |

### Options

| Option | Effect |
| --- | --- |
| **Match Case** | "Note" does not find "note" |
| **Whole Word** | "note" does not find "notebook" |
| **Ignore Accents** | "cafe" also finds "café". On by default |
| **Wrap Around** | Continues from the other end of the page. On by default |
| **In Selection** | **Count**, **Find All** and **Replace All** stay inside the selected text |

### Search modes

- **Normal**: finds the text as you typed it.
- **Extended**: understands `\n` (line break), `\r`, `\t` (tab), `\xNN` and `\uNNNN` (characters by
  hexadecimal code) and `\\` (a backslash).
- **Regular Expression**: finds patterns. **. Matches Newline** lets `.` match line breaks too. In
  the replacement, `$0` is the whole match, `$1` to `$9` are the groups and `$$` is a dollar sign.

### In the current page

- **Find Next** and **Find Previous** move between matches. **Count** only counts them, and
  **Find All** lists them in the results panel.
- **Replace** changes the selected match and goes to the next one. **Replace All** changes all of
  them. Both start editing the page if you were reading it, and nothing is saved until you commit.
  Ctrl+Z undoes them.

### In the notebook

In **Find in Notebook**, choose the scope: **Current Page**, **Page and Subpages** or
**Whole Notebook**. You can also use:

- **Include Trash**, only with **Whole Notebook**;
- **Include Old Versions**, to find text that is no longer in the pages;
- **Titles Only**, to search the current titles.

Press Esc or click **Stop** to interrupt a search. Double-click a result, or press Enter on it, to
open it. A result from an old version or from the Trash opens in the page history. Drafts are not
searched: only committed text is.

In **Replace in Notebook**, **Preview...** lists the pages that would change, with the differences
in each one. Uncheck the pages you want to leave out, then confirm. Titles, the Trash, old versions
and pages with an uncommitted draft are not changed. To undo it, restore the notebook to the
previous version in the [notebook history](#notebook-history).

### Search terms

The search window remembers the last 20 terms of each kind, encrypted inside the notebook.
**Menu** > **Clear Search History...** deletes them. To stop saving them, turn off
**Remember Search Terms** in **Preferences...**

## History and the Trash

Committed versions are never deleted. Restoring an old version makes a new one, so you can always go
back again.

### Page history

Select a page and click **History**, or press Ctrl+Shift+H. The list has the versions that changed
its text, newest first. For the selected version:

- **Content** shows its text, and **Diff** shows what it changed: red lines were removed and green
  lines were added.
- **Compare with Current** shows how it differs from the text now.
- **Copy Text** copies its text to the clipboard.
- **Restore This Version** brings its text back. The title does not change.

### Notebook history

**Menu** > **Notebook History...** lists every change in the notebook. Filter it by kind of change
or by text in the description or the message.

- **Diff**: what the change did to each page.
- **Content**: the page as it was then.
- **Tree**: the whole notebook as it was then. Choose a page to read it.
- **Restore Notebook to This Version**: brings the whole notebook back. Before doing it, Estrato
  says how many pages change. Pages created after that version go to the Trash.

### The Trash

**Menu** > **Trash...** lists the deleted pages, the date, and how many subpages went with each one.
**Restore** brings a page back with those subpages. **Page History...**, or a double click, opens
its versions.

The Trash is never emptied, and a page in it still takes space in the file.

## Passwords and the recovery key

**Menu** > **Passwords...** manages up to 8 passwords, counting recovery keys. Any of them opens the
notebook. Every change asks for a current password.

| Button | What it does |
| --- | --- |
| **Add Password...** | Adds another password |
| **Change Password...** | Replaces one password. The others stay as they are |
| **Remove...** | Removes a password. The last one cannot be removed |
| **Generate Recovery Key...** | Creates a long random key that opens the notebook |
| **Change Master Key...** | Encrypts the whole notebook again with a new key |

**The recovery key is shown only once.** Write it on paper and keep it somewhere safe. To use it,
type it in the password field. Upper or lower case, hyphens and spaces make no difference. A
recovery key cannot be changed: generate a new one and remove the old one.

### If a password may have leaked

Changing the password is not enough if someone copied the file and opened it.

1. Use **Change Master Key...** and type the password of each entry you want to keep. Entries left
   empty are removed, including the recovery key.
2. Change the leaked password, if you kept it.
3. Generate a new recovery key, if it was removed.
4. Delete the old backups and other copies of the file: they still open with the old passwords.

## Locking and the tray

Locking removes the text from the window and wipes the keys from memory. If you are editing, the
changes are kept as a draft. Estrato locks:

- when you click **Lock** or press Ctrl+L;
- after 10 minutes without use;
- when you minimize the window;
- when the computer sleeps.

The last three can be changed in **Preferences...**, in the **Security** tab.

A minimized window goes to the notification area, next to the clock. Double-click the icon to bring
it back, or right-click it for **Open**, **Lock** and **Exit**.

A locked notebook is still open, so no other program can use the file. Use **Menu** >
**Close Notebook** to release it.

## Backups

A backup is a complete copy of the notebook, still encrypted. It opens with the passwords the
notebook had when the copy was made. Its name has the date and the version:
`Notes 2026-12-15 093000 #250.estrato`.

- **By hand:** **Menu** > **Back Up Now**.
- **Automatic:** Estrato makes one when the notebook is 100 versions past the last backup. A failure
  appears in the status bar, and Estrato tries again after the next commit.

Backups go to the folder `Estrato Backups`, next to the notebook, and the 10 newest are kept. Change
this in **Preferences...**, in the **Backup** tab. A folder on another disk protects you better if
the disk fails.

To restore a backup, open it like any other notebook. Copy it to another folder and give it its own
name first, so that it does not get mixed up with the backups.

## Verifying a notebook

**Menu** > **Verify Integrity...** checks every version and every encrypted object in the file. It
changes nothing. If it finds a problem, keep a copy of the file as it is and open the newest backup
to see whether it is intact. Objects that no version uses may be reported, and are not a problem.

## Preferences

**Menu** > **Preferences...** Nothing changes until you click **OK**.

| Tab | Option | Default |
| --- | --- | --- |
| **General** | **Language:** applies after restarting Estrato | **System Language** |
| | **Sort Pages Alphabetically** | Off |
| | **Confirm Before Dragging or Reordering Pages** | On |
| | **Remember Search Terms** | On |
| **Editor** | **Font:** and **Size:** (6 to 72) | Consolas, 10 |
| | **Word Wrap** | On |
| | **Tree Font Size:** (0 = the Windows default) | 0 |
| **Security** | **Lock After** a number of minutes without use (0 = never) | 10 |
| | **Lock When Minimized** | On |
| | **Lock When the Computer Sleeps** | On |
| | **Minimize to the Tray** | On |
| | **Close to the Tray** | Off |
| | **Lock When Closing to the Tray** | On |
| **Backup** | **Backup Folder:** (empty = next to the notebook) | Empty |
| | **Back Up Automatically Every** number of versions | On, 100 |
| | **Keep the Newest** copies (0 = keep all) | 10 |

With **Close to the Tray** on, the X button hides the window. To end the program, use **Menu** >
**Exit** or **Exit** in the menu of the tray icon.

## Keyboard and mouse shortcuts

### Notebook and window

| Shortcut | Action |
| --- | --- |
| Ctrl+L | Lock the notebook |
| F9 | Show or hide the page tree |
| Ctrl+= or Ctrl+Plus | Zoom in |
| Ctrl+Minus | Zoom out |
| Ctrl+0 | Zoom back to 100% |
| Ctrl+mouse wheel over the text | Zoom in or out |

The zoom goes from 50% to 400% and only changes the text, not the tree.

### Pages

| Shortcut | Action |
| --- | --- |
| Ctrl+N | New page |
| Ctrl+Shift+N | New subpage |
| Ctrl+Shift+H | Page history |
| F2 (in the tree) | Rename the page |
| Del (in the tree) | Move the page to the Trash |
| Ctrl+Up, Ctrl+Down (in the tree) | Move the page up or down |

### Text

| Shortcut | Action |
| --- | --- |
| Ctrl+E | Edit the page |
| Ctrl+S | Commit |
| Enter (in the message field) | Commit |
| Esc | Stop editing |
| Ctrl+D | Insert the date and time, while editing |
| Ctrl+Z | Undo, while editing |
| Ctrl+X, Ctrl+C, Ctrl+V | Cut, copy and paste |
| Ctrl+Left, Ctrl+Right | Previous or next word. With Shift, selects |
| Double click | Select a word |

### Search

| Shortcut | Action |
| --- | --- |
| Ctrl+F | Find |
| Ctrl+H | Replace |
| F3 | Next match |
| Shift+F3 | Previous match |
| Enter, Shift+Enter (in **Find** and **Replace**) | Next or previous match |
| Enter (in **Find in Notebook**) | Find all |
| Enter (in **Replace in Notebook**) | Preview |
| Esc (in the search window) | Stop the search, or close the window |
| Enter (on a result) | Open the result |

## Command-line tool

`estrato-cli.exe` works with the same files as the application. Close the notebook in the
application first: only one program can have it open.

```
estrato-cli <notebook> <command> [arguments]
```

Run it without arguments for a short help. Every command asks for the password, which is not shown
as you type. There is no option for the password, because command lines can be seen by other
programs.

A first session, in PowerShell, from the folder of the program:

```powershell
.\estrato-cli.exe notes.estrato init
.\estrato-cli.exe notes.estrato add - "Shopping" --from list.txt
.\estrato-cli.exe notes.estrato tree
.\estrato-cli.exe notes.estrato cat Shopping
```

### How to name a page

Where a command asks for a `<page>`, use its exact title or the start of its id, with at least 4
characters. `tree` shows the first 8 characters of each id:

```
[3ed46ea0] Shopping
[8c893025] Work
  [92878698] Ideas
```

Put titles with spaces in quotes. If two pages have the same title, use the id. Where a command asks
for a `<parent>`, `-` means the top level. Positions start at 0, so 0 is the first page.

### How to give text

`--from <file>` reads the text from a UTF-8 file, which is not changed. `--from -` reads it from the
standard input. When the input comes from another program instead of the keyboard, the first line
must be the password, and commands that ask for more than one password read one line for each.

### Notebook

| Command | What it does |
| --- | --- |
| `init` | Creates the notebook. Asks for a new password, twice, and its name |
| `info` | Shows the file, the format version, the number of passwords and commits, and the previous opening |
| `verify` | Checks the integrity of the file |
| `activity [-n N]` | Shows the last N records of the activity log (30 if you leave it out) |

The activity log records openings, locks, edits, commits, changes of passwords and backups, with the
time and the name of the computer. It is encrypted and never holds titles or text. The application
keeps this log, but only the command-line tool shows it.

### Pages

| Command | What it does |
| --- | --- |
| `tree` | Lists the pages. `*` marks a page with a draft |
| `cat <page>` | Prints the text of a page |
| `add <parent> <title> [--from <file>]` | Creates a page, empty or with text |
| `edit <page> --from <file> [-m <message>]` | Replaces the whole text of a page |
| `rename <page> <title>` | Changes the title |
| `mv <page> <parent> [position]` | Moves a page into another, or to the top level with `-` |
| `reorder <page> <position>` | Changes the position among the pages of the same level |
| `rm <page> [--keep-children]` | Moves a page to the Trash. With `--keep-children`, its subpages stay |
| `trash` | Lists the Trash |
| `restore <page>` | Brings a page back from the Trash |

### History

| Command | What it does |
| --- | --- |
| `log [--page <page>] [--kind <kind>] [-n N]` | Lists the commits, newest first |
| `show <number>` | Shows one commit |
| `versions <page>` | Lists the commits that changed the text of a page |
| `revert <page> <number>` | Brings back the text the page had in that commit |

The kinds are `create`, `edit`, `rename`, `move`, `reorder`, `delete`, `restore`, `revert`,
`replace` and `restore_notebook`.

### Drafts

| Command | What it does |
| --- | --- |
| `drafts` | Lists the pages with a draft |
| `draft save <page> --from <file>` | Saves a draft, without a new version |
| `draft show <page>` | Prints the draft |
| `draft discard <page>` | Throws the draft away |
| `commit-drafts [-m <message>]` | Commits every draft |

### Passwords

These commands ask for a current password again.

| Command | What it does |
| --- | --- |
| `slots` | Lists the passwords, with the number, kind and name of each one |
| `passwd` | Changes a password |
| `slot add <name>` | Adds a password |
| `slot rm <number>` | Removes a password |
| `recovery` | Creates a recovery key and prints it once |
| `rekey <number> [<number> ...]` | Changes the master key and keeps only the passwords listed |

**`rekey` removes every password that is not in the list**, including recovery keys.

### Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success |
| 1 | Error, such as a wrong password or a page that was not found |
| 2 | `verify` found problems |

Searching, replacing in the notebook, restoring the whole notebook and making backups are only in
the application.

## Questions and problems

**I forgot my password.** Use another password of the notebook or the recovery key. Without any of
them, the notebook cannot be opened.

**"The notebook is already open in another window or program."** Close it in the other program with
**Menu** > **Close Notebook**. Locking is not enough.

**The window disappeared.** It is probably in the notification area, next to the clock. Windows may
hide the icon behind the small arrow. Starting Estrato again also brings the window back.

**Can I delete something for good?** No. Every version stays in the notebook, so do not type into it
anything that you may need to erase later. The only thing you can delete is the list of search terms.

**Can I keep the notebook in a synchronized folder?** The file is encrypted, but Estrato does not
merge changes made on two computers. Close the notebook and wait for the synchronization to finish
before opening it on the other one.

**A notebook was upgraded.** When a newer Estrato opens an older file, it converts it and keeps a
copy of the previous one next to it, still encrypted. Older versions of Estrato cannot open the
converted file.

**What can someone see in the file without a password?** See the Security section of the
[README](../README.md). The exact format is described in [FORMAT.md](FORMAT.md).

## Estrato on Linux

The Linux version is experimental. It opens the same notebooks as the Windows version, and this
manual applies to it, with the differences below.

### Install on Linux

You need a 64-bit (x86_64) system.

1. Install the libraries. On Debian 13 or Ubuntu 25.10:

   ```
   sudo apt install libqt6pas6 libsqlite3-0
   ```

   On other distributions, look for the packages that have `libQt6Pas.so.6` and `libsqlite3.so.0`.
   Ubuntu 24.04 does not have the first one. The command-line tool only needs the second one.
2. Extract the package:

   ```
   tar -xzf estrato-1.1.0-linux-x86_64.tar.gz
   ```

3. Run `./estrato` in the new folder, or `./estrato-cli` for the command-line tool.

### Differences

- **The notebook is not locked when the computer sleeps.** Lock it yourself with Ctrl+L, or rely on
  the lock after some minutes without use.
- **Minimize to the Tray** is off by default. Turn it on only if your desktop shows tray icons:
  without them, there is no way to bring the window back.
- Estrato can be started twice, but a notebook opens in only one window at a time.
- The keys in memory are not protected from being written to the swap space.
- Double click and Ctrl+Left and Ctrl+Right follow the rules of Qt to find words.
- In a narrow window, the status bar leaves out what does not fit. Rest the mouse on it to see
  everything.
