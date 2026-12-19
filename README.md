# UB820 Subtitle Inbox

Put external subtitles on the USB stick in your **Panasonic DP-UB820 / DP-UB824** without walking
the stick to your PC: from a **Home Assistant** page on your phone (with OpenSubtitles search), or
by dragging an `.srt` onto a script on Windows.

This is an add-on to **[UB820 Helper / ub820-external-subtitles](https://github.com/troleqmaster816/ub820-external-subtitles)**
by troleqmaster816, which does all the real work on the player (external subtitles, menus, SSH).
This project only adds a network "inbox": the folder `ub820/` on the stick.
Background: [issue #25](https://github.com/troleqmaster816/ub820-external-subtitles/issues/25).

```
phone / PC ──SSH──▶ player (UB820 Helper's SSH) ──ufsput──▶ USB stick: ub820/<movie>.srt
                                                              │
                     TV: OPTIONS > External Subtitles > ub820 ◀┘
```

> **Tested on:** DP-UB824 (EU variant of the UB820), firmware **1.85**.

![The Home Assistant add-on on a phone: pick the movie, pick a release, sent to the stick](docs/screenshots.png)

*The Home Assistant add-on on a phone: search and pick the movie, pick a release, and it is on the stick.*

## ⚠️ Read this first

- **Use at your own risk.** `ufsput` writes to the stick through the firmware's own `libufs`, the same
  library UB820 Helper uses, but it does **not** do Helper's full raw-volume identity checks. It relies on
  Helper's store lock and a read-back compare. Worst realistic case: a corrupted stick you have to
  reformat. Nothing is written to the player itself.
- **SSH gives root access** to the player and the player has no firewall. Use key authentication only,
  and preferably allow port 2222 only from your Home Assistant host and PC (router firewall rule).
- Not affiliated with Panasonic, OpenSubtitles or the UB820 Helper author.

## Requirements

- UB820 Helper installed on the stick and working (external subtitles show up).
- Helper's SSH module enabled with key auth: in `sub/modules.cfg`, section `[ssh]`:
  `enabled=1`, `autostart=1`, `auth=key`, and your public key(s) in `sub/authorized_keys`
  (the Windows `setup-stick.bat` does all of this for you).
- A fixed IP address for the player (DHCP reservation in your router).
- After every full power-off of the player, start `LOADER.MKV` again (Helper lives in RAM).

## Option 1: Home Assistant add-on (search on your phone)

1. Home Assistant: **Settings > Add-ons > Add-on Store > ⋮ > Repositories**, add
   `https://github.com/joku2477/ub820-subtitle-inbox`, then install **UB820 Subtitle Inbox**.
2. Configuration: your [opensubtitles.com](https://www.opensubtitles.com) username, password and
   **API key** (profile > *API consumers*), the player's IP, and languages in order of preference
   (e.g. `nl,en`). Start it and enable **Show in sidebar**.
3. Open the page. At the bottom (*SSH key of this add-on*) is the add-on's public key: add that line
   to `sub/authorized_keys` on the stick once (on Windows: paste it into `windows/addon-key.txt` and
   run `setup-stick.bat` with the stick in your PC).
4. Search a title (add the year if needed, e.g. `dune part two 2024`, or paste an IMDb link), pick the
   movie, choose the folder under **Save to**, then tap **To stick** on a release. Releases with
   **BluRay** in the name usually match discs best.
5. On the TV: **OPTIONS > External Subtitles > `ub820`** > your file. Use Helper's sync setting if the
   timing is slightly off; it is remembered per disc.

The **Files** tab is a small file manager for `ub820/` on the stick: open folders, create folders, upload
`.srt` files from your phone or PC, and rename, move or delete files and empty folders. Subfolders keep
things organized and help with the TV menu's limit of 64 files per folder.

![The Files tab on a phone: a folder's contents, the folder picker for Move, and the delete confirmation](docs/files-tab.png)

## Option 2: Windows (file browser and drag & drop)

1. Download the `windows` folder (or the whole repository as a ZIP) and put it somewhere permanent.
   Put the `ufsput` file from the [latest release](https://github.com/joku2477/ub820-subtitle-inbox/releases)
   next to the scripts.
2. With the stick in your PC, run **`setup-stick.bat`**. It creates a dedicated SSH key
   (`%USERPROFILE%\.ssh\ub820_ed25519`), writes `sub/authorized_keys`, enables SSH in
   `sub/modules.cfg` (backup kept as `modules.cfg.bak`), creates `ub820\` and adds
   *Send to > UB820 player* to the right-click menu.
3. Stick back in the player, power-cycle it, start `LOADER.MKV`.

Then:

- **`open-browser.bat`** opens a window with the inbox on the stick: open folders (double-click,
  *Up* or Backspace), **New folder**, **Upload...** or drag `.srt` files from Explorer into the window,
  **Rename**, **Move...** (folder picker) and **Delete** (files and empty folders). The player's IP is
  asked once and kept in `player-ip.txt`.

  ![The Windows file browser showing the Movies folder on the stick](docs/windows-browser.png)

- **`send-to-player.bat`**: drag an `.srt` onto it to put it in `ub820/`. Try `test-subtitle.srt` first.
- **Folders for drag & drop**: run `make-folder-shortcuts.bat` once; it creates `folders.txt`. Add one
  folder per line (e.g. `Movies`, `Series/The Office`) and run it again: you get a
  `send-to <folder>.bat` and a *Send to > UB820 - <folder>* entry for each.

The scripts use Windows' built-in OpenSSH and PowerShell, nothing to install. Commands are sent to the
player as a script on SSH's standard input, so file names with spaces or quotes are safe.

## How it works

`ufsput` is a ~5 KB ARM binary that imports only `libufs` (raw syscalls otherwise, so it does not
depend on the player's libc version):

```
ufsput ls    [dir]              # list: "d<TAB>name" or "f<TAB>size<TAB>name"
ufsput put   <file in RAM> <path>   # copy a subtitle to ub820/<path>, creating missing folders
ufsput rm    <path>             # delete a file
ufsput mkdir <dir>              # create a folder (and missing parents)
ufsput rmdir <dir>              # delete an EMPTY folder
ufsput mv    <from> <to>        # rename or move a file or folder; never overwrites
ufsput <file in RAM> <name>     # old form of put;   ufsput -d <name>: old form of rm
```

Paths are relative to `ub820/`, use `/`, and may not contain `..`, `.`, empty parts, `\` or characters
FAT does not allow, so nothing outside `ub820/` can be named. Every command takes
`/tmp/.ub820/store/usb_owner.lock` exclusively (waits up to 10 s) and always closes the folders and
files it opens: libufs keeps state shared between processes (see Helper's `hosts/bdplay/ufs_gate.h`).
`put` writes `<name>.new`, reads it back and compares, removes an older copy and renames the new file into
place. Files up to 1 MB. `ub820/` is a destination Helper's own `ub_ufs_owned()` already allows.

The stick is not mounted in Linux on this player; `libufs.so` lives in `/usr2/dtvrec/lib`, so it runs as
`LD_LIBRARY_PATH=/usr2/dtvrec/lib /tmp/ufsput …`. Both front-ends upload `ufsput` and the subtitle over
SSH to `/tmp` (RAM) and run it there.

Exit codes: 0 ok, 2 usage/bad path, 3 source, 4 lock busy/missing (is Helper running?), 5 UFS_Init,
6 libufs call failed, 7 read-back differs, 8 rename, 9 not found, 10 exists, 11 folder not empty.

## Building ufsput

```sh
sudo apt install gcc-arm-linux-gnueabihf qemu-user
cd ufsput && make && make test
```

`make test` runs it under `qemu-arm` against a fake `libufs` (39 checks: put, list, folders, move with
and without a native cross-folder rename, refusing bad names and non-empty folders, the lock). The prebuilt binary is in `ub820_subtitles/app/ufsput`.

## Repository layout

| Path | What |
|---|---|
| `ufsput/` | C source, Makefile, emulated tests |
| `ub820_subtitles/` | Home Assistant add-on (Python, served via ingress) |
| `windows/` | File browser, setup and drag-and-drop scripts (PowerShell, built-in OpenSSH) |
| `repository.yaml` | Makes this repo a Home Assistant add-on repository |

## License

MIT, see [LICENSE](LICENSE). UB820 Helper itself is MIT licensed by troleqmaster816.
