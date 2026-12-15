# Flatten Folder — a Finder extension

**English** · [简体中文](README.zh-Hans.md)

Right-click a folder in Finder and choose **Flatten Folder**. Every file in the folder's
subfolders (at any depth) is moved directly into the folder, and the subfolders left empty are
moved to the Trash.

## Install

1. Download the `.dmg` file from the [releases page](https://github.com/ricebucket/flatten-folder-finder-extension/releases), open it, and drag **Flatten Folder**
   onto **Applications**.
2. Open Flatten Folder from your Applications folder. The first time, macOS refuses to open it
   because it isn't notarized by Apple; close that message.
3. Open System Settings › Privacy & Security, scroll down to the note that Flatten Folder was
   blocked, click **Open Anyway**, and confirm.
4. The app opens and turns on its Finder extension. In Finder, right-click a folder and choose
   **Flatten Folder**.

It needs a Mac with Apple silicon and macOS 14 or later. Opened straight from the disk image or from
Downloads, the app asks you to move it into Applications first. To uninstall it, quit it and drag it
from Applications to the Trash.

## What happens

1. **The menu item** appears only when exactly one plain folder is selected. Not for files,
   packages (apps, bundles), symbolic links, several selected items, or the places listed under
   *Safety* below.
2. **Confirmation.** The app asks *Flatten “folder”?*, with the folder's full path below, and
   nothing changes until you click **Flatten**. A folder with no subfolders gets a note that there's
   nothing to flatten instead.
3. **Moving.** Every file in a subfolder moves into the folder:
   - Files already directly in the folder are not touched.
   - Name clashes get a number: `photo.jpg` → `photo-2.jpg`, `photo-3.jpg`, … (`archive-2.tar.gz`,
     `.env-2`, `README-2`). Shallower files are moved first, so the file nearest the top keeps
     its name. Clashes are detected by the file system itself, so `Readme.md`/`README.md` clash on
     case-insensitive disks, and nothing is ever overwritten (moves use `RENAME_EXCL`; exFAT and FAT
     disks don't support it, so there each new name is first claimed with an empty placeholder,
     which the file then replaces).
   - Modification and creation dates don't change: items are renamed in place, never copied.
   - Hidden files move too, except Finder's own folder metadata: `.DS_Store`, `Icon\r` (a
     folder's custom icon) and `.localized`. These stay with their folder.
   - Packages (`.app`, `.rtfd`, `.photoslibrary`, …) move whole and are never opened up. Which
     folders are packages depends on the apps on the Mac: a Final Cut Pro library or a Logic Pro
     project (`.fcpbundle`, `.logicx`) is one only where that app is installed, and elsewhere it is
     opened up like any folder.
   - Symbolic links move as links; their targets are never touched. A link with a relative
     target may then point somewhere else.
   - On exFAT/FAT disks (camera cards, USB sticks) each file's hidden `._name` metadata file moves
     with it, under the matching new name; if it can't, the file stays too. A `._name` file whose
     file is gone is clutter, like `.DS_Store`: it stays in its folder and goes to the Trash with
     it. A name also counts as taken while its `._name` file is in the folder, so no file ends up
     paired with another file's metadata. On these disks names starting with `._` are the
     system's, so anything else with such a name (a link, a package) stays where it is.
4. **Removing empty folders.** A subfolder holding nothing but that Finder metadata, `._` files
   and empty subfolders counts as empty, including one made while the flatten was under way. Each
   empty branch goes to the Trash as one item, with its nested folders inside it (and the folder's
   own `._name` file beside it, if there is one), so Finder's Trash stays tidy. Right before each
   folder is trashed it is checked again from scratch; if anything has appeared, it is kept.
   Folders are only ever moved to the Trash, never deleted.
5. **Report.** A window lists every moved item (renames highlighted, with the reason), every
   removed folder and every problem. It is filterable and searchable, built for tens of thousands
   of rows. Double-click a row to show it in Finder. **Save Report** writes it as a text file
   (see [The report file](#the-report-file)), and **Copy Report** copies the same text.

Anything that can't be moved (a locked file, an unreadable folder, a folder on another disk) is
left where it is, along with the folders containing it, and listed under *Problems*.

## The report file

The report is written for people to read, and a script can still pick out every name in it
exactly:

```
Flatten Folder report
Folder: /Users/you/Pictures/Trip
Date: December 14, 2026 at 10:41:07 AM
Names in "straight quotes" have unusual characters, written as escapes: \" for ", \\ for \, \n for a line break, \r for a carriage return, \t for a tab, \uXXXX for character U+XXXX.

Moved 3 items into “Trip” (1 renamed):
  Day 1/IMG_0001.JPG  →  IMG_0001.JPG
  Day 2/IMG_0001.JPG  →  IMG_0001-2.JPG    [renamed: “IMG_0001.JPG” was taken]
  "Day 2/Notes/a → b.txt"  →  "a → b.txt"

Moved 3 empty folders to the Trash:
  Day 1
  Day 2
  Day 2/Notes
```

- Each moved item, trashed folder and problem is one line, indented two spaces:
  `old path  →  new name`, `folder path`, or `path  —  what went wrong`. Paths are relative to
  the flattened folder. When nothing was moved or trashed, that section is a single sentence
  instead ("Nothing was moved…"); when there are no problems, there is no Problems section.
- A name appears as it is unless something in it could be misread: `→`, a straight or curly
  double quote, a backslash, a line break, a tab or another control or invisible character (such
  as a right-to-left mark or a zero-width space; the joiners and tags inside emoji are left as
  they are), two spaces in a row, or a space at either end. Then the whole name or
  path is in straight double quotes, with `\"`, `\\`, `\n`, `\r`, `\t` and `\uXXXX` escapes, the
  way git shows such file names, and the header line above explains this. A quoted name is also a
  valid JSON string, so a script can decode it with a JSON parser (`json.loads` in Python).
- A name shown as it is never contains two spaces in a row, so two spaces always end it. Anything
  after four more spaces, like `[renamed: …]`, is a note for people.
- A problem with the folder as a whole, such as being stopped part-way, is a line in the header.
- Names keep their exact characters (an accented letter stays composed or decomposed, as it is on
  disk), so compare them as UTF-8 bytes.
- The words are in the app's language (see [Languages](#languages)); names, paths and the `→`
  and `—` separators are the same in every language.

## Safety

- Nothing moves before you confirm, and you can stop part-way (no folders are removed then).
- Folders it refuses to flatten, and doesn't offer the menu item for:
  - the top level of any disk, and on the startup disk the top three levels:
    `/Users/you/Documents` is refused, `/Users/you/Documents/Trip` isn't;
  - your home folder (and its parents);
  - everything in `~/Library`, apart from folders inside iCloud Drive and cloud-storage drives
    (not their top levels);
  - everything in `/Applications` and `~/Applications`, and anything inside a package;
  - anything in the Trash (yours or a disk's);
  - system folders (`/System`, `/Library`, `/usr`, …).
- It works on the folder through open handles, one level at a time: it never follows a link
  inside the folder, and a subfolder that's replaced, or turned into a link, after the scan (while
  you confirm, say) is left alone, so nothing outside the folder is ever moved or trashed. The one
  exception is a gap of microseconds when an emptied folder is handed to the Trash, which macOS
  takes only by path. Working by handle also means paths longer than macOS's 1,024-byte limit move
  like any other.
- It never crosses into another disk mounted inside the folder.

## Languages

The app, the Finder menu item and the report are in English and Simplified Chinese, where the app
is called 展平文件夹. They follow the language set in System Settings › General › Language &
Region. To see the Chinese version without changing that, quit the app and open it with:

```sh
open -a "Flatten Folder" --args -AppleLanguages "(zh-Hans)"
```

The text is in String Catalogs, which Xcode edits: `Localizable.xcstrings` in `FlattenFolder/`,
`FinderExtension/` and `FlattenCore/Sources/FlattenCore/`, and `InfoPlist.xcstrings` (names, permission
prompts and the copyright line) in the first two.

This README is also in Simplified Chinese ([README.zh-Hans.md](README.zh-Hans.md)), and the test
folder's instructions come in both languages (see [Tests](#tests)).

## Requirements

- A Mac with Apple silicon (the build is arm64 only) running macOS 14 or later (built and tested on macOS 27).
- Xcode, to build. The scripts call it through `DEVELOPER_DIR`, so `xcode-select` can stay as it is.

## Build, install, enable

```sh
scripts/build.sh      # builds build/DerivedData/Build/Products/Release/Flatten Folder.app
scripts/install.sh    # copies it to ~/Applications and turns on the Finder extension
```

`install.sh` takes another destination folder as an argument (e.g. `/Applications`). To turn the
extension on or off by hand: System Settings › General › Login Items & Extensions (on macOS 14,
Privacy & Security › Extensions), or open the
app, which shows whether it's on and has a button to the right settings pane. The first time the
app is opened from an Applications folder, it turns the extension on itself; only that once, so if
you turn it off, it stays off.

To make the disk image for a release (the app and an alias of the Applications folder), give the
version:

```sh
scripts/make-dmg.sh 1.1   # builds the app as version 1.1, then build/Flatten-Folder-1.1.dmg
```

The version (like `1.1` or `1.1.2`) becomes the app's version and build number; the project
itself stays at 1.0.

Every push to `main` also publishes a release on GitHub (`.github/workflows/release.yml`). On
GitHub's Mac with Xcode 27.2 it runs the tests, builds the disk image with the next version number
after the newest release (1.0 → 1.0.1 → 1.0.2, …) and publishes it, marked Latest, with the note in
`.github/release-notes.md`. If the tests or the build fail, nothing is published. To move on to a
version such as 1.1, publish that one by hand (`scripts/make-dmg.sh 1.1`, then a GitHub release
tagged `v1.1` with the disk image); the automatic releases continue from it (1.1.1, …).

The app is signed "to run locally" (ad hoc) and isn't notarized: it runs on the Mac that built it,
and other Macs open it once it's allowed in Privacy & Security (see [Install](#install)). Opening
the app directly shows a short welcome window, and its File menu can flatten a folder without
Finder.

The first time you flatten something in Desktop, Documents, Downloads, or on a removable or network
disk, macOS asks whether *Flatten Folder* may access it.

## Uninstall

```sh
scripts/uninstall.sh  # turns off the extension and removes ~/Applications/Flatten Folder.app
```

## Tests

```sh
scripts/test.sh
```

The engine (`FlattenCore`) has its own tests that build throwaway folder trees and use a fake
Trash. They cover renames, timestamps, packages, symlinks, hidden files, `.DS_Store`, AppleDouble
files, locked and unreadable items, cancellation, the final emptiness check, folders replaced or
turned into links part-way, paths past the 1,024-byte limit, the safety rules, the report (read
back by a small parser, in English and Chinese) and a 3,000-file run.
Set `FLATTEN_TEST_DIR` to run them on another file system, e.g. a mounted exFAT disk image. They
pass on APFS, case-sensitive APFS, HFS+, exFAT and FAT32.

In Xcode: open `FlattenCore/Package.swift` and press ⌘U.

To try the app by hand:

```sh
scripts/make-test-folder.sh   # creates ~/Flatten Folder Test (or pass another path)
```

It holds a small *Edge Cases* folder (clashing names, hidden files, a package, links, Unicode
names, folders with only `.DS_Store`), a *Many Files* folder with 3,000 photos, a few items that
must not offer the menu item, and `HOW TO TEST.txt` with what to expect (`测试说明.txt` in
Chinese). Every file is dated, and each photo shows the folder it came from. The script won't
touch a folder that already exists.

## How it fits together

```
FinderExtension/   Finder Sync extension (sandboxed): adds the menu item, hands the folder to the app
FlattenFolder/     the app: confirmation, progress and results windows, and AppIcon.icon (the
                   icon, an Icon Composer document; Xcode also makes a plain icon for macOS 14–15)
FlattenCore/       Swift package with the scanning, moving and trashing logic, and its tests
Config/            Info.plists and the extension's entitlements
scripts/           build, test, install, uninstall, make a test folder or a release disk image
.github/           the workflow that publishes a release on every push to main, and its note
```

The extension can't move files (app extensions must be sandboxed), so it opens
`flattenfolder://flatten?path=…` with its containing app, which does the work. Opening that URL
can't change anything by itself: the app checks the folder and scans it, only reading, and moves
nothing until you confirm. Any app or web page can open such a link, so the confirmation names the
folder's full path; the link takes only a full path, without `.` or `..`.

The bundle identifiers are `io.github.ricebucket.FlattenFolder` and
`io.github.ricebucket.FlattenFolder.FinderExtension` (the `BUNDLE_ID_PREFIX` build setting is the
first part). macOS keys folder permissions and the extension's on/off switch to them, so they
shouldn't change between releases.

## Troubleshooting

- **No menu item:** check the extension is on (open the app). Confirm only one copy is registered
  with `pluginkit -m -v -i io.github.ricebucket.FlattenFolder.FinderExtension`; a leading `+`
  means enabled; `(no matches)` means the registration was lost, so run `scripts/install.sh`
  again. Rebuilding registers the copy in `build/` again, so re-run `scripts/install.sh` after
  each build.
- **“Flatten Folder” appears twice:** Finder is talking to two extension processes. Right after
  an install Finder often starts two; `scripts/install.sh` checks for that, stops both and
  restarts the extension until there is one. If it still happens, run the script again.
- **The app's icon is a blank grid:** macOS caches an app's icon by the date of its `.app`
  folder, which a rebuild doesn't change. `scripts/install.sh` updates that date on every
  install; for a copy put somewhere else by hand, run `touch` on the `.app`.
- **Logs:** `log stream --level debug --predicate 'subsystem BEGINSWITH "io.github.ricebucket.FlattenFolder"'`.

## License

GPL-3.0; see [LICENSE](LICENSE).
