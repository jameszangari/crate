# Crate

A local Mac app for DJs and producers with three jobs, in the order you use them:

- **Recommend**: give it a beat, and Claude Code or Codex (or Crate on its own) suggests three songs whose vocal would sit on it, with the tempo and key change each needs. One click sends a pick to Download.
- **Download**: paste a YouTube link, and Crate saves the song named with its BPM and key, makes its acapella, and puts both in one song folder, e.g. `140 Abm - Central Cee - Doja/` with `Central Cee - Doja.mp3` and `Central Cee - Doja (Vocals).mp3`. It replaces Open Video Downloader and Ultimate Vocal Remover.
- **Organize**: drop a library of audio files or folders to batch-detect key/BPM and keep each song and its matched vocal stems together:

```text
80 Fm - Artist - Song/
    Artist - Song.mp3
    Artist - Song (Vocals).mp3
```

![Three vocal picks for a beat in Crate's Recommend tab, each with its tempo change, key and Get Acapella](docs/picks.png)

## Install

Download the latest Crate from [Releases](../../releases/latest): `Crate-…-mac-arm64.zip` for a Mac with Apple silicon (M1 or later), or `Crate-…-mac-intel.zip` for an Intel Mac. Unzip it and move **Crate.app** to your Applications folder. It needs macOS 15 or later on Apple silicon, or macOS 12 or later on Intel, and it is signed and notarized, so it opens without warnings.

Crate checks for a new version when it opens and every six hours. When one is out it asks first, then downloads it, replaces itself and reopens. **Check for Updates…** in the **Crate** menu checks right away.

## Recommend

![The Recommend start screen: drop a beat, see which AI comes up with ideas and how much of its plan is used, and browse recent beats filtered to 150 BPM and up](docs/start.png)

Crate opens on **Recommend** (⌘1). Drop a beat onto the window or click **Choose a Beat…**. In a few seconds Crate measures its key and BPM the same way as Download, and listens for the groove: where the snare lands (normal backbeat or half-time), how busy the kick is, hi-hat swing, how the energy changes every 8 bars, and which notes it uses most. The chips under the beat's name show what it found; a dashed key or BPM chip is a guess. The play button beside them plays the beat (⌘P), with a slider to jump around in it.

**Artists.** When you already know who should be on the beat, add up to five under **Artists**: type a name and press Return (or paste the artist's Spotify link). If several Spotify artists share the name, pick the right one by their photo and best-known songs. The picks then come only from those artists' 10 most-played songs on Spotify, including songs they're featured on, plus their songs in your playlists when **Top 10 + my playlists** is chosen under Options. If fewer than three of those songs fit the beat, you get fewer picks and a note saying why. Recently used artists sit under the field for one click.

![A beat ready for Get Song Ideas, with suggestions, artists and the options](docs/recommend.png)

Then, optionally, say what you're after ("female vocals", "like early Drake") or tap a suggestion, and click **Get Song Ideas** (⌘Return). A progress bar estimates the time left from your recent searches, a checklist shows the step and how many look-ups it has made, and a live feed shows what it's looking for and which song or site it's checking. It usually takes 1–3 minutes; **Stop** cancels. You can switch tabs meanwhile: the Recommend tab shows a dot when the picks are ready, and a notification says so if Crate isn't in front.

The answer describes the beat, then gives three picks, best first. Each shows its BPM and key, whether it fits as is or what to change, and one line on why. An orange mark means Spotify's catalog has different numbers. **Details** adds how the flow sits in the pocket, risks across the whole vocal, where to place it in Ableton, what to try first, and the sources. **About this beat** holds the AI's other notes on the beat and how sure it is. **Show 5 More** under the picks opens the other songs the same search came across, five at a time until there are none left, with no new search. **Listen** opens the song on YouTube: the album audio from YouTube Music rather than the music video, and the explicit version when there is one. A pick marked **Not explicit** has no explicit version on YouTube Music; **Explicit unknown** means Crate couldn't find it there and picked a YouTube upload, preferring an official audio upload over a music video. **Get Acapella** fills in Download with the song, an acapella, and a song folder ticked: check the options there and press **Download**.

**Who comes up with ideas.** Crate uses an AI tool already on your Mac, with your own plan, and needs no API keys. Click **Change** next to "Ideas by" (or **Ideas By** in the gear menu) to choose:

- **Claude Code** or **Codex**: if one isn't installed, **Get It** opens its install page; if it isn't signed in, **Sign In** opens Terminal with its own browser sign-in. The same built-in rules guide both, so answers stay consistent between beats and between tools. They search the web for each song's BPM and key, and Crate double-checks them. Under **Ideas by**, a small meter shows how much of your plan's 5-hour and weekly limits is used, as reported by the tool itself; choose **Change** to see both tools and when their limits reset. Checking uses none of your plan.
- **Crate only**: no AI. Picks popular songs from Spotify's genre playlists that are in the beat's key and tempo, a quicker but rougher match.

Neither tool can listen to audio. With **Full beat details** chosen under **Options**, Crate sends its listening report and two pictures of the beat: a spectrogram and a chart of which notes play over time. Crate's key and BPM stay the reference; when the AI reads the pictures differently it says so under **About this beat**. The audio file itself is never sent.

**Options** (remembered):

- **Pick songs from** Anywhere or **My playlists**: paste Spotify playlist or album links (Share ▸ Copy Link); picks come only from those songs. Only the first 100 songs of a playlist can be read, and private playlists can't.
- **Key and tempo** Can be adjusted: picks are vocals that fit at their original pitch, in the beat's key, its relative, or a close key one note apart (marked **Close key**: check the hook). The tempo may change. A song that needs a pitch change is a last resort, listed after the ones that don't. **Must already match**: no tempo or pitch changes at all, so you may get fewer picks.
- **Look-ups** No limit, or **Up to 30**, **20** or **10** web searches and page reads, for picks sooner. The AI plans its search around the limit and answers with what it found; it checks each pick less, so read the verification note. Claude Code is stopped at the limit; Codex is only asked to keep to it.
- **Claude Code (or Codex) gets** Full beat details or **Just the basics** (name, key, BPM and feel). Full details are recommended, so the AI doesn't have to guess at the drums and melody.

**Find Different Songs** asks what missed (too busy, wrong mood, too well known, the flow doesn't sit, wrong era, or anything else) and brings new songs. With **Remember this for future beats** ticked, Crate keeps that as a preference for every beat; it remembers what you like, never which songs won. Review or remove those in **What Crate Remembers…** in the gear menu. **Change Request** changes the request for the same beat and **Back to Your Picks** returns to the last answer. **New Beat**, at the top left, goes back to the start, where your recent beats keep their picks.

![Hovering a recent beat shows its feel, picks and when they were made](docs/recent-peek.png)

**Recent beats** on the welcome screen lists every beat you've added, with or without picks, and reopens it without listening or asking again. Search by beat, song or artist, filter by key, BPM or whether it has picks, and sort by most recent (the default), date added, name, BPM or key. **Show More** and **Show All** open the rest. Hover over one to see its picks and what you asked for. Remove one with its ✕, or all of them and the recent artists with **Clear Recent Beats & Artists** in **What Crate Remembers…**. They stay on this Mac in `~/Library/Application Support/Crate/`.

## Download

![Two finished downloads, each with its acapella in a song folder](docs/download.png)

1. Open **Crate** and choose **Download** (⌘2), or click **Get Acapella** on a Recommend pick.
2. Paste a link into the field and press Return, or click **Paste & Download** when Crate spots a link on your clipboard. Several links pasted at once queue together; you can also drag a link from your browser onto the window.
3. Choose **Audio** (320 kbps MP3), **Video** (MP4 with H.264/AAC, so it opens in QuickTime and DAWs), or **Both** (an MP3 and an MP4 of the same song, the acapella made from the audio), and where to **Save to** (Downloads by default). Both choices are remembered.
4. Each download is converted, gets metadata and cover art, then key and BPM are detected and written into the filename and into the file's tags (`TBPM`/`TKEY` or the MP4 equivalents). Two downloads run at a time.
5. With **Also make an acapella (vocals only)** ticked, Crate pulls out the vocals as a 320 kbps MP3 named `… (Vocals).mp3`. With **Put both in their own song folder** ticked, the song and its acapella (and the video, with **Both**) move into a folder named `BPM Key - Artist - Song` in the Save to folder. Each song's card shows the steps as they happen, then the folder and files: drag a file straight into your DAW, or click **Show in Finder**. Both choices are remembered.

**Acapellas.** Crate runs the same model as Ultimate Vocal Remover's *MDX-Net Inst HQ 3*, with UVR's settings, so the vocals match what UVR makes (on a test song they correlate at 0.997). It uses the Mac's graphics chip; a 3-minute song takes about 30 seconds on Apple silicon (on an Intel Mac it depends on the graphics card, and Crate uses the processor if that is faster), and acapellas are made one at a time while other downloads keep going. The model is a 67 MB file: if UVR is installed with that model, Crate uses UVR's copy; otherwise Crate offers to download it the first time it opens, or later with **Get it** under the checkbox or in the gear menu. It is saved to `~/Library/Application Support/Crate/models` and checked against its SHA-256.

**When Crate needs an answer.** A song folder is named after the artist, so when Crate can't tell who the artist is, the song's card asks before making the folder; the download and acapella finish first. If Crate isn't the app in front, a notification says so and the Dock icon shows how many songs are waiting. In the gear menu, **When Crate Isn't Sure** can also ask when the key or tempo is a guess. Otherwise a guess shows a **?** on its key or BPM badge: click the badges to correct them, and the folder and files are renamed to match.
The key badge also shows the key's Camelot code, colored around the Camelot wheel. A warning icon or a **?** means the estimate may need review.

Titles drop YouTube noise such as `(Official Video)` or `[Lyrics]`; YouTube Music "Artist - Topic" uploads get the artist added. The BPM in the folder, filenames and tags is measured from the downloaded audio itself, because an upload can run slightly faster or slower than the release or than sites such as songdata.io say. A BPM in the title only settles half or double time, or stands in when the audio has no dependable beat. A key named in the title (common for type beats) is used. Crate listens to each video once: downloading the same one again, for example to add an acapella, reuses its measured key and BPM. Numbers the AI found on websites during a Recommend search are never used for this, because they describe the song, not necessarily this upload. An existing file is never overwritten; a new one gets ` (2)`.

**Catalog check.** After the scan, a released song (not a beat, instrumental, remix, or stem) is looked up on [ReccoBeats](https://reccobeats.com), which serves Spotify's key and tempo for free without an account. Tunebat and songdata.io show the same Spotify numbers but have no public API. Only the artist and title are sent, never audio. The result shows as a badge, and in Organize as a seal in the status column, a *verified* count, and a line in the row's tooltip:

- **Verified**: the catalog agrees on tempo (allowing half/double) and on key (or its relative major/minor).
- **BPM verified**: tempo agrees but the key doesn't. The scan's key is kept, because the catalog key is a separate automatic estimate, not ground truth. On 101 rap songs from this library the catalog called 51% of them major (the scan said 26%) and put 15% in C♯ major, a known artifact on drum-heavy tracks.
- **Catalog: 140 BPM**: this file runs at a slightly different speed than the catalog's version. Crate keeps the file's measured tempo, which is the one that lines up in your DAW.
- **Check**: tempo disagrees, so the row is flagged for review with the catalog's value.

The catalog never changes a filename or tag value; its listing is stored in the file's `Audio Analysis` tag alongside the scan. On 175 songs here, 61% were found, with no wrong-song matches. Turn it off with **Check Songs Against Catalog** in the gear menu, or `--no-verify` in the script.

If YouTube asks you to sign in or confirm you're not a bot, open the gear menu and choose the browser you use YouTube in under **Use cookies from**. macOS may block Crate from reading another browser's data; if so, Crate downloads without cookies and says so, and you can allow it under System Settings > Privacy & Security > Full Disk Access. When YouTube changes and downloads start failing, choose **Update Downloader** (gear menu or the Crate menu): it fetches the latest yt-dlp release from GitHub, verifies its checksum, and uses it for new downloads without rebuilding the app.

## Organize

![Songs and their vocals previewed with key, BPM and new names](docs/organize.png)

1. Open **Crate** and choose **Organize** (⌘3).
2. Bulk-select files with **Add Files…** (⌘O), select one or more directories with **Add Folders…** (⇧⌘O), or drag files/folders onto the window or Dock icon. Later, add more from the **Add** menu. New additions join the current batch. Let analysis finish before adding another batch. **Add ▸ Clear Batch** starts a fresh selection, keeping your saved destinations.
3. The bottom bar says what will happen, e.g. "Song folders are made next to the original files" and where originals are backed up. Click **Change…** to pick where song folders go, where backups are kept, and the advanced settings (below). Settings are remembered across launches, and changing one that affects the scan rescans the batch. Without a custom output, Songs/Vocals siblings consolidate under Songs and existing song folders reprocess without nesting. A custom output also relocates samples/stems, preserving their relative directories unless category sorting is enabled. Backups must be separate from input and output folders, not nested within or containing either.
4. Click **Artist**, **Song**, **Key**, or **BPM** to correct it; press Return to save. Changes apply to the entire matched song group. Hover over a row for the full destination and warnings. Artist/title tags take precedence over filenames shaped `Artist - Song`. **Needs name only** isolates missing artist/title rows (and **Filter** searches by file, artist, song, or key): fill in the blank Artist or Song instead of guessing. Unresolved song groups are left untouched, not allowed to block the rest of the batch. Enter normal keys such as `Fm`, `C#`, or `Bb minor`; Camelot keys such as `4A` are also accepted.
5. To make acapellas for songs that don't have one, tick **Make one** in the **Acapella** column, or click **Tick All Missing**. Songs that already have a `(Vocals)` file in the batch show **Has one**. Each acapella goes in its song's folder, and **Undo Last Run…** deletes them.
6. Click **Back Up & Organize N Files** (⌘Return); the line under it says which files aren't ready and stay as they are. The app verifies a backup before changing anything, writes embedded tags, and groups ready files. Matching Ableton `.asd` files follow their audio. Skipped rows remain in the preview for correction and another apply; they are also recorded in `skipped.json` in the run backup.
7. **Undo Last Run…** appears in the bar after a run and restores that run’s names and original contents, provided you have not modified its outputs. Empty output folders may remain after undo.

Backups default to `~/Music/Crate Backups/`, or your chosen destination. They are never automatically deleted. A folder on the same disk is not an off-device disaster-recovery backup.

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
- Detected tempos are halved or doubled into a tempo range, 85–170 BPM by default, which fit 86% of the labeled BPMs here. Change it under the gear menu's **Tempo range** (or `--tempo-min` in the script) if you work mostly in slower R&B (70–140). Loops shorter than a minute snap to the tempo implied by their length in whole bars. Tracks a minute or longer keep up to two decimals when the beat is steady, such as `142.38`, and a whole number when it is within measuring error of one; when the beat drifts, the BPM is a rounded average and the track is flagged. On 33 labeled beats the measured tempo was within 0.03 BPM each time.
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
~/Applications/Crate.app/Contents/MacOS/crate-cli --download "https://youtu.be/…" --format both --to ~/Music/Grabs
```

Without `--apply`, it only previews full destination paths. Multiple file/folder paths are accepted in one invocation. Optional flags: `--output "/path/to/organized-files"`, `--backup "/path/to/backups"`, `--force`, `--sort`, `--skip-uncertain`. Incomplete song names are skipped as whole groups. Undo a run with `--undo "/path/to/backup/manifest.json"`.

## Build from source

This build targets Apple Silicon Macs with macOS 15 or later (`bun run build:intel` makes one for Intel Macs with macOS 12 or later). It was installed for this Mac and is ad-hoc signed, not notarized for public distribution.

The editable project lives in `~/Developer/tools/crate`. `python3 build.py` builds into `build/`; copy the result to `Crate.app` here to update the committed app. The installed app is independent of this folder; source changes take effect after rebuilding and reinstalling.

Source files:

- `App.swift`: SwiftUI window with the Download and Organize tabs, download queue, preview table, acapella matching, and drag-and-drop.
- `Recommend.swift`: the Recommend tab, the Claude Code/Codex connection, recent beats and remembered preferences.
- `Icon.swift`: dark, text-free crate-of-records icon drawn at build time.
- `backend.py`: YouTube downloads (yt-dlp), audio analysis, embedded tags, filenames, song folders, verified backups, undo, and Spotify link lookups.
- `listen.py`: the beat's listening report, spectrogram and pitch chart for Recommend.
- `recommend.py`: Recommend's built-in rules and answer format, running Claude Code or Codex, checking each pick's BPM and key, and finding it on YouTube.
- `vocals.py`: acapellas, running UVR's MDX-Net Inst HQ 3 model with onnxruntime as UVR does, and fetching that model.
- `cli.py`: command-line entry point.
- `build.py`: app packaging and installation.
- `tools.py`: the standalone FFmpeg and the Intel Python and tools the builds bundle.
- `Compat.swift`: stand-ins for newer SwiftUI features, so the Intel build runs on macOS 12.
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

After the initial setup, rebuild using `.venv/bin/python build.py --install`, or `bun run build:install`, which also copies the build into `Crate.app` here (`bun run build` does the same without installing). `bun run build:intel` (see [docs/INTEL.md](docs/INTEL.md)) builds the Intel version into `build/intel/` on an Apple silicon Mac: `tools.py` sets up an Intel Python in `.venv-x86_64` and Intel copies of FFmpeg, Deno and SDL2 in `.tools/x86_64/` the first time. Both builds bundle standalone FFmpeg from `.tools/`, not Homebrew's, which only runs on the building Mac's macOS, and stop if any bundled binary needs a newer macOS than the build supports. Local builds are stamped in `Info.plist` with the branch, commit, whether there were uncommitted changes (`-dirty`), and when they were built: Crate then shows an orange **DEV** tag beside the gear (hover it for the build), the gear menu and **About Crate** show the same line, and `--install` prints it. Release builds made by `release.py` carry no stamp. Building does not scan or modify your music library. Dependency environments and generated build output are excluded from the source copy and can be recreated with these commands.

Deno is over GitHub's 100 MB file limit, so the committed `Crate.app` leaves it out (see `.gitignore`); that copy uses Homebrew's `deno` if installed (`brew install deno`), while a local build bundles it. The build bundles the standalone Python runtime, analysis and download dependencies (yt-dlp, with Deno to solve YouTube's JavaScript challenges), FFmpeg/ffprobe, and their non-system dynamic libraries. It does not depend on the development checkout after installation. To redistribute it, review all dependency licenses and platform requirements; Essentia is AGPL-licensed, Mutagen is GPL-licensed, the Beat This! model is MIT-licensed (`models/BEAT_THIS_LICENSE`), and the FFmpeg build’s exact configuration and license are included in `FFmpeg-build.txt`. Dependency licenses and notices remain in the bundled Python distribution and package metadata.
