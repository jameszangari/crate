# Crate on an Intel Mac: test report

17 December 2026. Tested with an app built on this Mac; the `Crate-intel-test.zip` build wasn't on it.

**Mac:** MacBookPro16,1, 8-core Intel Core i9 at 2.4 GHz, 32 GB, macOS 12.7.6 (21H1320), Intel UHD Graphics 630 and
AMD Radeon Pro 5500M (8 GB). Xcode 14.2, Swift 5.7.2, macOS 13.1 SDK.

**Result:** Crate builds and runs natively on this Mac. No crashes.

## Backend

| Check | Result | Time |
|---|---|---|
| `build.py`, with its macOS 12 check of every binary | Passed | 1:38 |
| `check` | Passed | 3.4 s (61 s the very first time, with 4 s of processor time) |
| `study-beat`, a beat labelled 168 BPM G minor | Passed: 168 BPM, Gm | 14 s (with two other tests running) |
| `get-model` | Passed: used the installed Ultimate Vocal Remover's; the 67 MB download wasn't tried | 2 s |
| `download`, MP3 and MP4 | Passed: `117.09 F#m - Michael Jackson - Billie Jean`, as under Rosetta | 1:05 (with two other tests running) |
| `download` with acapella | Passed: `(Vocals)` file made; not listened to | 5:32, about 4:00 under Rosetta |
| `scan`, three WAVs | Passed | 25 s (during the acapella) |
| `apply`, then `undo` | Passed: checksums match the originals. Undo leaves the empty song folders behind | a few seconds |
| `ai-status` | Passed: Claude Code installed and signed in, Codex not installed | |

## App

| Check | Result |
|---|---|
| Opens, and switches tabs | Passed |
| Choose a beat, and its key, tempo and chips | Passed |
| Song ideas with Claude Code | Passed: three picks in about 2:30 |
| A pick's Details, New Beat, the recent beat's card | Passed |
| Narrow (700) and wide (1080) window; chips and usage meter | Passed |
| Files opened from Finder into Organize | Failed, then fixed (below) |

Not tested in the app: Get Acapella, Find Different Songs, the Download tab's downloads, editing, Back Up & Organize
and Undo in Organize, search, filters, Show More, and hovering a recent beat. The backend tests cover the work behind
downloads, acapellas, Organize and Undo.

## Fixed in 612ba56

- The app didn't compile with Xcode 14: `.snappy`, `switch` values without `return`, a menu with over ten items, the
  macOS 14 `onChange`, and a `UsageMeter` closure that the type checker didn't finish.
- Opening files from Finder opened a second window and lost one of the files (2 of 3 arrived). Now one window, all 3.
- The main buttons and the pressed "Needs name only" toggle had dark text on blue. Now white.

## Added in 57eb144: acapellas on the graphics card

| | Processor | Radeon Pro 5500M |
|---|---|---|
| One part of a song | 4.3 s | 0.33 s |
| Download with acapella, in the built app | 5:32 | 1:48 |

The vocals match the processor's to 41 dB. With the graphics card made to fail, the processor takes over. Beat analysis
gives the same result with the newer onnxruntime. Not tested: macOS 13 or later, and other graphics cards.

## Left as they are

- The window opens at 900 × 662 instead of 1080 × 760, and the gear sits beside the tabs instead of at the right edge.
- The usage meter is left-aligned, as the brief says.

## For the Apple silicon Mac

Run `bun run build` there before the next release. These Swift changes were only compiled with Xcode 14 for Intel.
They're meant to change nothing on macOS 13 and later, but that isn't tested. The committed `Crate.app` wasn't touched.
