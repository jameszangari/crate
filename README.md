# Crate

A local Mac app for DJs and producers with three jobs:

- **Download**: paste a YouTube link, pick MP3 or MP4, and Crate saves it already named with its BPM and key, e.g. `128 Am - Artist - Song.mp3`. It replaces Open Video Downloader.
- **Organize**: drop a library of audio files or folders to batch-detect key/BPM and keep each song and its matched vocal stems together:

```text
80 Fm - Artist - Song/
    Artist - Song.mp3
    Artist - Song (Vocals).mp3
```

- **Match**: give it a beat, and it ranks the songs in your pasted Spotify playlists whose acapella would fit it, or checks a pasted song or album.

## Install

Download the latest `Crate-…-mac-arm64.zip` from [Releases](../../releases/latest), unzip it, and move **Crate.app** to your Applications folder. It needs a Mac with Apple silicon and macOS 14 or later, and it is signed and notarized, so it opens without warnings.

Crate checks for a new version when it opens and every six hours. When one is out it asks first, then downloads it, replaces itself and reopens. **Check for Updates…** in the **Crate** menu checks right away.

## Download

1. Open **Crate** and choose **Download** (⌘1).
2. Paste a link into the field and press Return, or click **Paste & Download** when Crate spots a link on your clipboard. Several links pasted at once queue together; you can also drag a link from your browser onto the window.
3. Choose **MP3 audio** (320 kbps) or **MP4 video** (H.264/AAC, so it opens in QuickTime and DAWs), and where to **Save to** (Downloads by default). Both are remembered.
4. Each download is converted, gets metadata and cover art, then key and BPM are detected and written into the filename and into the file's tags (`TBPM`/`TKEY` or the MP4 equivalents). Two downloads run at a time.
5. Finished rows show the key (with its Camelot code, colored around the Camelot wheel) and BPM. Drag a row straight into Ableton or Finder, or use the buttons to reveal or open the file. A warning icon means the estimate may need review; hover for why.

Titles drop YouTube noise such as `(Official Video)` or `[Lyrics]`; YouTube Music "Artist - Topic" uploads get the artist added. A title that already names its BPM or key (common for type beats) uses those values. An existing file is never overwritten; a new one gets ` (2)`.

**Catalog check.** After the scan, a released song (not a beat, instrumental, remix, or stem) is looked up on [ReccoBeats](https://reccobeats.com), which serves Spotify's key and tempo for free without an account. Tunebat and songdata.io show the same Spotify numbers but have no public API. Only the artist and title are sent, never audio. The result shows as a badge, and in Organize as a seal in the status column, a *verified* count, and a line in the row's tooltip:

- **Verified**: the catalog agrees on tempo (allowing half/double) and on key (or its relative major/minor).
- **BPM verified**: tempo agrees but the key doesn't. The scan's key is kept, because the catalog key is a separate automatic estimate, not ground truth. On 101 rap songs from this library the catalog called 51% of them major (the scan said 26%) and put 15% in C♯ major, a known artifact on drum-heavy tracks.
- **Check**: tempo disagrees, so the row is flagged for review with the catalog's value.

The catalog never changes a filename or tag value; its listing is stored in the file's `Audio Analysis` tag alongside the scan. On 175 songs here, 61% were found, with no wrong-song matches. Turn it off with **Check Songs Against Catalog** in the gear menu, or `--no-verify` in the script.

If YouTube asks you to sign in or confirm you're not a bot, open the gear menu and choose the browser you use YouTube in under **Use cookies from**. macOS may block Crate from reading another browser's data; if so, Crate downloads without cookies and says so, and you can allow it under System Settings > Privacy & Security > Full Disk Access. When YouTube changes and downloads start failing, choose **Update Downloader** (gear menu or the Crate menu): it fetches the latest yt-dlp release from GitHub, verifies its checksum, and uses it for new downloads without rebuilding the app.

## Organize

1. Open **Crate** and choose **Organize** (⌘2).
2. Bulk-select files with **Add Files…** (⌘O), select one or more directories with **Add Folders…** (⇧⌘O), or drag files/folders onto the window or Dock icon. Later, add more from the **Add** menu. New additions join the current batch. Let analysis finish before adding another batch. **Add ▸ Clear Batch** starts a fresh selection, keeping your saved destinations.
3. The bottom bar says what will happen, e.g. "Song folders are made next to the original files" and where originals are backed up. Click **Change…** to pick where song folders go, where backups are kept, and the advanced settings (below). Settings are remembered across launches, and changing one that affects the scan rescans the batch. Without a custom output, Songs/Vocals siblings consolidate under Songs and existing song folders reprocess without nesting. A custom output also relocates samples/stems, preserving their relative directories unless category sorting is enabled. Backups must be separate from input and output folders, not nested within or containing either.
4. Click **Artist**, **Song**, **Key**, or **BPM** to correct it; press Return to save. Changes apply to the entire matched song group. Hover over a row for the full destination and warnings. Artist/title tags take precedence over filenames shaped `Artist - Song`. **Needs name only** isolates missing artist/title rows (and **Filter** searches by file, artist, song, or key): fill in the blank Artist or Song instead of guessing. Unresolved song groups are left untouched, not allowed to block the rest of the batch. Enter normal keys such as `Fm`, `C#`, or `Bb minor`; Camelot keys such as `4A` are also accepted.
5. Click **Back Up & Organize N Files** (⌘Return); the line under it says which files aren't ready and stay as they are. The app verifies a backup before changing anything, writes embedded tags, and groups ready files. Matching Ableton `.asd` files follow their audio. Skipped rows remain in the preview for correction and another apply; they are also recorded in `skipped.json` in the run backup.
6. **Undo Last Run…** appears in the bar after a run and restores that run’s names and original contents, provided you have not modified its outputs. Empty output folders may remain after undo.

Backups default to `~/Music/Crate Backups/`, or your chosen destination. They are never automatically deleted. A folder on the same disk is not an off-device disaster-recovery backup.

## Match

Match finds songs whose acapella would fit a beat, in three steps:

1. **Your beat.** Open **Crate** and choose **Match** (⌘3). Drop a beat onto the window or click **Choose…**. Crate detects its key and BPM the same way as Download, keeping values its name or tags already give. You can also type or correct the **Key** (`Am`, `Bb minor`, or Camelot `8A`) and **BPM**.
2. **Add music.** In Spotify, choose **Share ▸ Copy Link** on a playlist, album, or song, paste it, and click **Add** (or press Return). The field clears so you can paste the next one; add as many as you like. Each appears in **Your music** with its cover and song count. Nothing needs signing in.
3. **Find Matches** (⌘Return) looks up every song's key and tempo and ranks them against the beat. After that, changing the beat or the limits re-ranks instantly. When you add more music, the button becomes **Update Matches** and only looks up the new songs.

**Discover** finds songs for the beat itself, with no playlist needed. Switch **Add music** to **Discover**, pick **Genres** (Hip-Hop, R&B, and Pop by default; also Latin, Dance, Rock, Country), and click **Find Songs**. In about 15–30 seconds, Crate:

1. reads Spotify's popular public playlists for those genres (RapCaviar, RNB X, Today's Top Hits, and so on) and keeps the songs in the beat's key and tempo;
2. uses the ten closest as seeds to ask [ReccoBeats](https://reccobeats.com) for similar songs, aimed at the beat's key and relative and at its tempo and half/double;
3. keeps the ones that fit and adds them to **Your music** as **For your beat**, already looked up, so matches appear straight away.

Each song says where it came from: the genre playlist it's on, or **Similar song**. Similar songs can stray from the genre, so check those by ear. A search is tied to the beat it ran for: after you change the beat, its chip shows ↻ to search again. On a 140 BPM E♭ minor beat, one search found 27 matches at ±10% tempo.

**Only the first 100 songs of a playlist can be read.** Spotify shows Crate no more without signing in, and Crate warns when a playlist hits that limit. For Liked Songs, select up to 100 in Spotify, add them to a new public playlist, and add its link; split bigger playlists the same way. Private playlists can't be read.

Everything in **Your music** is ranked together. Click an item to leave it out of the match without removing it, or ✕ to remove it; right-click for **Only This**. The ⋯ menu refreshes everything (picking up songs added to playlists since), switches everything on, or removes it all. Your music is saved in `~/Library/Application Support/Crate/match-sources.json`.

**What counts as a match** is key and tempo. A song matches when it's in the beat's key or its relative major/minor (Am or C for an Am beat), and its tempo is within the range of the beat's, counting a vocal at half or double the tempo. The line under the match count spells this out. Loosen it with:

- **Tempo**: ±3, 6, 10, or 15%, and whether half- and double-time count.
- **Key**: also neighboring keys (Camelot ±1, a fifth away, which share all but one note), or transposing the acapella up to 1–3 semitones.

**Filters** then narrow the matches, never widen them:

- **Vocals**: has vocals (default, hides songs the catalog rates mostly instrumental), mostly rap, mostly sung, or anything. Rap and sung use the catalog's speechiness, so treat them as a rough guide.
- **Energy**: low, medium, or high. **Mood**: dark (sad or tense) or bright (happy or upbeat), from the catalog's valence.
- **Playlist**: only songs from one of your added sources.

When filters hide matches, the count says so, with **Reset Filters**. A song the catalog has no value for is never hidden by that filter.

Each row shows the song's catalog key and BPM, the tempo change the acapella needs, any transposition, and a 0–100 fit score. From a row's **⋯** menu, **Download Acapella** queues the top YouTube result for "Artist Song acapella" in Download, where it is named with its key and BPM like any other download; check that it's the right one. **Search YouTube for Acapella** opens the search instead. Songs that pass the filters but aren't in the beat's key and tempo, or are missing from the catalog, are under **Show N not in your beat's key and tempo**, with how far off they are, so adding a single song still tells you whether it works.

Key and tempo come from [ReccoBeats](https://reccobeats.com) by Spotify track ID: Spotify's own audio-features endpoint is closed to new apps. They are cached in `~/Library/Application Support/Crate/spotify-features.json`, so only new songs are looked up. Songs missing from that catalog, often very new releases, can't be ranked; Find Matches says how many. As noted under Download, the catalog key is an automatic estimate that often calls minor songs major, which relative-key matching mostly absorbs; listen before you commit.

## Options

Click **Change…** at the bottom of Organize; these are under **Advanced**. To inspect a run's `results.csv` and originals, use **Open Backups Folder** in the File menu.

- **Detect key and BPM again**: normally, existing key/BPM tags and explicit filename labels are kept. Enable this option to analyze the audio instead. Missing values are analyzed automatically either way.
- **Sort samples and stems into folders**: optionally sort these by category. Song/vocal grouping is always enabled. Untagged source recordings cannot reliably be classified as “samples” versus “songs” from audio alone; keep samples inside their Samples folder when selecting a mixed library.
- **Leave flagged songs alone**: skip the entire song group if any member is flagged, avoiding a half-moved mix/vocal pair. By default, best estimates are available to apply, with warnings preserved in embedded metadata and the report.

Matched vocals and instrument stems use the corresponding source mix when it is included in the same drop. Drop the common parent folder to find song/stem pairs across subfolders. A vocal with no available mix is analyzed separately and flagged as unreliable when a key must be estimated.

## What is—and is not—known

- Key and BPM are estimates, not guaranteed ground truth. Crate analyzes up to the first 8 minutes of each track: Essentia's `bgate` key profile over the whole track. For tracks a minute or longer, tempo comes from the beats found by [Beat This!](https://github.com/CPJKU/beat_this) (a neural beat tracker from JKU Linz, MIT-licensed, run through ONNX Runtime without PyTorch); shorter loops use Essentia's multifeature beat tracker, which measured slightly better on them. The other tracker serves as a cross-check. Measured against ~400 producer-labeled files from this Mac (December 2026):

  | | Full songs/beats | Loops/samples |
  | --- | --- | --- |
  | BPM exact (whole number) | 76% (was 61% with Essentia) | 60% |
  | BPM within ±2% | 82% | 68% |
  | BPM right but half/double | +13% | +15% |
  | Key exact | 58% | 45% |
  | Key off by a fifth or relative major/minor | +20% | +29% |

  Remaining misses are mostly half/double tempo and keys a fifth apart, which share most notes. Relative major/minor, modulation, tuning, and beat switches can also be ambiguous, and supplied labels may be wrong. Check flagged rows by ear.
- Detected tempos are halved or doubled into a tempo range, 85–170 BPM by default, which fit 86% of the labeled BPMs here. Change it under the gear menu's **Tempo range** (or `--tempo-min` in the script) if you work mostly in slower R&B (70–140). Loops shorter than a minute snap to the tempo implied by their length in whole bars. Tracks a minute or longer are rounded to a whole BPM; a loop's estimate may keep one decimal.
- Unpitched percussion does not receive an invented key: its filename can be `80 - kick_drum.m4a`. Sound effects without musical key/tempo keep their original names. Missing values are not replaced with made-up values.
- Labeled decimal BPM is kept, for example `87.89 Am - Artist - Song/`; an estimate shows at most one decimal. Existing compliant full prefixes are removed from track names rather than stacked on repeated runs.
- Metadata is written according to the actual container, not just the file extension. The audio is not re-encoded. The compressed/PCM audio payload checksum is compared before and after tagging.
- MP4’s native tempo field only supports whole numbers; the exact BPM is also stored in a freeform field. MP3/WAV/AIFF use ID3 `TBPM`/`TKEY`; FLAC/OGG/OPUS use `bpm`/`initialkey` comments.
- Supported: MP3, M4A/MP4 audio, WAV, FLAC, AIFF, OGG Vorbis, and Opus. Raw AAC and archives are not processed. Backup folders, hidden files, and symlinks are skipped.
- Existing DAW projects and playlists may need relinking after files are renamed or moved. Close projects using these files before applying changes.
- Name collisions or files changed after scanning stop the apply step rather than overwriting another file. Automatic rollback is attempted on an apply error; original copies and a manifest remain in the backup folder even if rollback cannot finish.

## Optional command-line script

The app bundles its runtime; no Terminal installation is needed. The bundled script is also available:

```sh
~/Applications/Crate.app/Contents/MacOS/crate-cli "/path/to/music"
~/Applications/Crate.app/Contents/MacOS/crate-cli "/path/to/music" --apply
~/Applications/Crate.app/Contents/MacOS/crate-cli --download "https://youtu.be/…" --format mp4 --to ~/Music/Grabs
```

Without `--apply`, it only previews full destination paths. Multiple file/folder paths are accepted in one invocation. Optional flags: `--output "/path/to/organized-files"`, `--backup "/path/to/backups"`, `--force`, `--sort`, `--skip-uncertain`. Incomplete song names are skipped as whole groups. Undo a run with `--undo "/path/to/backup/manifest.json"`.

## Build from source

This build targets Apple Silicon Macs with macOS 14 or later. It was installed for this Mac and is ad-hoc signed, not notarized for public distribution.

The editable project lives in `~/Developer/tools/crate`. `python3 build.py` builds into `build/`; copy the result to `Crate.app` here to update the committed app. The installed app is independent of this folder; source changes take effect after rebuilding and reinstalling.

Source files:

- `App.swift`: SwiftUI window with the Download, Organize, and Match tabs, download queue, preview table, acapella matching, and drag-and-drop.
- `Icon.swift`: dark, text-free crate-of-records icon drawn at build time.
- `backend.py`: YouTube downloads (yt-dlp), audio analysis, embedded tags, filenames, verified backups, undo, and Spotify link lookups for Match.
- `cli.py`: command-line entry point.
- `build.py`: app packaging and installation.
- `requirements.txt`: pinned Python dependencies.
- `dark-icon.png`: preview of the current icon; edit `Icon.swift` to change the app icon.

With `uv`, FFmpeg (`ffmpeg` and `ffprobe`), Deno, and Apple command-line tools installed, run:

```sh
cd ~/Developer/tools/crate
uv venv --managed-python --python 3.11 .venv
uv pip install --python .venv/bin/python -r requirements.txt
.venv/bin/python build.py --install
```

The managed Python runtime is intentional: the build bundles its base installation, so avoid creating the build environment from a large Anaconda installation. Installing quits Crate if it is running, replaces it, and reopens it. To build without replacing the installed app, omit `--install`; the result is `build/Crate.app`.

After the initial setup, rebuild using `.venv/bin/python build.py --install`, or `bun run build:install`, which also copies the build into `Crate.app` here (`bun run build` does the same without installing). Building does not scan or modify your music library. Dependency environments and generated build output are excluded from the source copy and can be recreated with these commands.

Deno is over GitHub's 100 MB file limit, so the committed `Crate.app` leaves it out (see `.gitignore`); that copy uses Homebrew's `deno` if installed (`brew install deno`), while a local build bundles it. The build bundles the standalone Python runtime, analysis and download dependencies (yt-dlp, with Deno to solve YouTube's JavaScript challenges), FFmpeg/ffprobe, and their non-system dynamic libraries. It does not depend on the development checkout after installation. To redistribute it, review all dependency licenses and platform requirements; Essentia is AGPL-licensed, Mutagen is GPL-licensed, the Beat This! model is MIT-licensed (`models/BEAT_THIS_LICENSE`), and the FFmpeg build’s exact configuration and license are included in `FFmpeg-build.txt`. Dependency licenses and notices remain in the bundled Python distribution and package metadata.
