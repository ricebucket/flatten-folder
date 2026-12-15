# Flatten Folder

**English** · [简体中文](README.zh-Hans.md)

Right-click a folder in Finder and choose **Flatten Folder**. Every file in the folder's
subfolders (at any depth) is moved directly into the folder, and the subfolders left empty are
moved to the Trash. Select several folders to flatten them all in one go.

<img src="docs/menu.png" width="520" alt="Finder's right-click menu for a folder named Trip, with Flatten Folder near the bottom">

## Install

1. Download the `.dmg` file from the [releases page](https://github.com/ricebucket/flatten-folder/releases), open it, and drag **Flatten Folder**
   onto **Applications**.
2. Open Flatten Folder from your Applications folder. The first time, macOS refuses to open it
   because it isn't notarized by Apple; close that message, but don't choose **Move to Trash**.
3. Open System Settings › Privacy & Security, scroll down to the note that Flatten Folder was
   blocked, click **Open Anyway**, and confirm.
4. The app opens with a short welcome. In Finder, right-click a folder and choose
   **Flatten Folder**.

It needs a Mac with Apple silicon and macOS 14 or later. Opened straight from the disk image or from
Downloads, the app asks you to move it into Applications first. To uninstall it, quit it and drag it
from Applications to the Trash.

## What happens

1. **The menu item**, **Flatten Folder**, is near the bottom of Finder's right-click menu, with
   the other Services. It appears when every selected item is a folder: not for files, packages
   (apps, bundles), symbolic links or aliases. It's on by default; System Settings › Keyboard ›
   Keyboard Shortcuts › Services › Files and Folders turns it off or gives it a shortcut.
2. **Confirmation.** The app asks *Flatten “folder”?*, with the folder's full path below, and
   nothing changes until you click **Flatten**. A folder with no subfolders gets a note that there's
   nothing to flatten instead, and a folder it refuses (see *Safety*) a note saying why.
   With several folders selected it asks once, *Flatten 3 folders?*, listing their full paths and,
   under *Can’t be flattened*, any it refuses. A folder with no subfolders is left out, and so is a
   folder inside another selected one, which flattening that one empties anyway: selecting `A` and
   `A/B/C` flattens `A`. The folders are then flattened one after the other.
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
   (see [The report file](#the-report-file)), and **Copy Report** copies the same text. Folders
   flattened together share one window and one report: the menu at its top right shows all of them
   or just one, and a Folder column says which folder each row belongs to.

   <img src="docs/results.png" width="760" alt="The results window after flattening a folder named Trip: 9 items moved, 2 of them renamed, and 5 empty folders moved to the Trash">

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

Folders flattened together make one report: the header, then a part for each folder, which starts
with its `Folder:` line and any lines about that folder as a whole, followed by its sections as
above. Here **Stop** was clicked while Trip was being flattened, so Party's turn never came:

```
Flatten Folder report
Date: December 14, 2026 at 10:41:07 AM

Folder: /Users/you/Pictures/Trip
Stopped before finishing: 1 item was not moved, and no folders were removed.

Moved 1 item into “Trip” (0 renamed):
  Day 1/IMG_0001.JPG  →  IMG_0001.JPG

No folders were moved to the Trash.

Folder: /Users/you/Pictures/Party
Stopped before starting: nothing was moved, and no folders were removed.

Nothing was moved into “Party”.

No folders were moved to the Trash.
```

## Safety

- Nothing moves before you confirm, and you can stop part-way (no folders are removed then).
  With several folders, **Stop** also leaves the ones not yet started as they are.
- Folders it refuses to flatten, saying so if you choose one:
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

The text is in String Catalogs, which Xcode edits: `Localizable.xcstrings` in `FlattenFolder/` and
`FlattenCore/Sources/FlattenCore/`, and in `FlattenFolder/` also `InfoPlist.xcstrings` (the app's
name, permission prompts and the copyright line) and `ServicesMenu.xcstrings` (the Finder menu
item).

This README is also in Simplified Chinese ([README.zh-Hans.md](README.zh-Hans.md)), and the test
folder's instructions come in both languages (see [Tests](#tests)).

## Requirements

- A Mac with Apple silicon (the build is arm64 only) running macOS 14 or later (built and tested on macOS 27).
- Xcode, to build. The scripts call it through `DEVELOPER_DIR`, so `xcode-select` can stay as it is.

## Build and install

```sh
scripts/build.sh      # builds build/DerivedData/Build/Products/Release/Flatten Folder.app
scripts/install.sh    # copies it to ~/Applications, which adds the Finder menu item
```

`install.sh` takes another destination folder as an argument (for example `/Applications`). When it
replaces version 1.0, it also turns off and unregisters that version's Finder extension.

To make the disk image for a release (the app and a link to the Applications folder), give the
version:

```sh
scripts/make-dmg.sh 1.1   # builds the app as version 1.1, then build/Flatten-Folder-1.1.dmg
```

The version (like `1.1` or `1.1.2`) becomes the app's version and build number, whatever the
project's own version is.

Every push to `main` also publishes a release on GitHub (`.github/workflows/release.yml`). On
GitHub's Mac with Xcode 27.2 it runs the tests, builds the disk image with the next version number
after the newest release (1.1 → 1.1.1 → 1.1.2, …) and publishes it, marked Latest, with the note in
`.github/release-notes.md`. If the tests or the build fail, nothing is published. To move on to a
version such as 1.2, raise the project's version (**Version** in Xcode, on the target's General
tab): when it's newer than the newest release, the next push publishes that version.

The app is signed "to run locally" (ad hoc) and isn't notarized: it runs on the Mac that built it,
and other Macs open it once it's allowed in Privacy & Security (see [Install](#install)). Opening
the app directly shows a short welcome window, and its File menu can flatten a folder without
Finder.

The first time you flatten something in Desktop, Documents, Downloads, or on a removable or network
disk, macOS asks whether *Flatten Folder* may access it.

## Uninstall

```sh
scripts/uninstall.sh  # removes ~/Applications/Flatten Folder.app, and with it the menu item
```

## Tests

```sh
scripts/test.sh
```

The engine (`FlattenCore`) has its own tests that build throwaway folder trees and use a fake
Trash. They cover renames, timestamps, packages, symlinks, hidden files, `.DS_Store`, AppleDouble
files, locked and unreadable items, cancellation, the final emptiness check, folders replaced or
turned into links part-way, paths past the 1,024-byte limit, the safety rules, the report (read
back by a small parser, in English and Chinese), several folders chosen together (one inside
another, one report for all) and a 3,000-file run.
Set `FLATTEN_TEST_DIR` to run them on another file system, for example a mounted exFAT disk image. They
pass on APFS, case-sensitive APFS, HFS+, exFAT and FAT32.

In Xcode: open `FlattenCore/Package.swift` and press Command-U.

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
FlattenFolder/     the app: Finder's menu item, confirmation, progress and results windows, and
                   AppIcon.icon (the icon, an Icon Composer document; Xcode also makes a plain
                   icon for macOS 14–15)
FlattenCore/       Swift package with the scanning, moving and trashing logic, and its tests
Config/            the app's Info.plist, which also declares the menu item
scripts/           build, test, install, uninstall, make a test folder or a release disk image
docs/              the pictures in the READMEs
.github/           the workflow that publishes a release on every push to main, and its note
```

Finder's menu item is a macOS Service, declared under `NSServices` in `Config/App-Info.plist` for
folders (`public.folder`, which leaves out packages and links). When it's chosen, macOS opens the
app if it isn't running and hands it the selected folders. The app checks and scans them, only
reading, and moves nothing until you confirm.

Version 1.0 used a Finder Sync extension for the menu item instead. Finder consults such an
extension only about folders it has registered in advance, so it registered every disk, and Finder
then showed the app's icon on those disks in its sidebar.

The bundle identifier is `io.github.ricebucket.FlattenFolder` (the `BUNDLE_ID_PREFIX` build
setting is the first part). macOS keys folder permissions and the menu item's settings to it, so it
shouldn't change between releases.

## Troubleshooting

- **No menu item:** it appears only when every selected item is a folder. Check that
  **Flatten Folder** is on in System Settings › Keyboard › Keyboard Shortcuts › Services ›
  Files and Folders. Opening the app has the system read its menu item again, as
  `scripts/install.sh` does with `/System/Library/CoreServices/pbs -update`.
- **A disk shows the app's icon in Finder's sidebar:** that came from version 1.0's Finder
  extension. Once a later version has replaced it, eject the disk and connect it again; connecting
  any disk redraws the sidebar.
- **The app's icon is a blank grid:** macOS caches an app's icon by the date of its `.app`
  folder, which a rebuild doesn't change. `scripts/install.sh` updates that date on every
  install; for a copy put somewhere else by hand, run `touch` on the `.app`.

## License

GPL-3.0; see [LICENSE](LICENSE).
