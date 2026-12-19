# UB820 Subtitle Inbox

Search OpenSubtitles and put a subtitle with one tap in the folder `ub820` on the USB stick in a
Panasonic DP-UB820/UB824 running [UB820 Helper](https://github.com/troleqmaster816/ub820-external-subtitles)
with SSH enabled (key auth).

## Configuration

- **OpenSubtitles username / password / API key**: your opensubtitles.com account; create the API key
  under your profile > *API consumers*. Free accounts have a daily download limit.
- **Player IP / SSH port**: the player's fixed IP address and Helper's SSH port (2222).
- **Languages**: ISO 639-1 codes in order of preference, e.g. `nl,en`.

## One-time: the add-on's SSH key

The add-on creates its own key on first start; it is shown at the bottom of the page. Add that line to
`sub/authorized_keys` on the stick (one key per line), then power-cycle the player and start `LOADER.MKV`.

## Use

Search a title (add the year, or paste an IMDb link, if the right movie does not show up), pick the
movie, choose a folder under **Save to** and tap **To stick** on a release. On the TV: OPTIONS >
External Subtitles > `ub820`. Releases marked **BluRay** usually match discs best.

The **Files** tab manages `ub820/` on the stick: open folders, create folders, upload `.srt` files,
rename, move and delete files and empty folders. The TV menu shows at most 64 files per folder.

## Caution

Writing to the stick does not use UB820 Helper's full safety checks; see the README. Keep SSH to a
trusted network.
