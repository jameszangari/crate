# Crate on Intel Macs: brief for an agent on the Intel Mac

You are running on the maintainer's Intel Mac (macOS 12.7.6). Crate has an Intel build that has only been tested under
Rosetta on Apple silicon. Your job is to find out how it really behaves here, fix what you can, and leave a clear
report. Work in this repo (`jameszangari/tools`, folder `crate/`).

## Ground rules

- Commit and push on `main`. No branches, no pull requests. End commit messages with the attribution line your
  session's instructions give.
- Never run `release.py`. Releasing needs the maintainer's approval and the Developer ID keys on the other Mac.
- Don't touch the maintainer's own Crate data (`~/Library/Application Support/Crate/`) in tests. Point the backend at a
  scratch folder with `CRATE_SUPPORT` (examples below).
- Never commit build output (`build/`, `*.app` except the committed `crate/Crate.app`, which is the Apple silicon
  build and must stay as it is), virtualenvs or downloaded tools (`.venv*`, `.tools/`).
- Keep the Apple silicon version as it is. Intel-only fixes go behind `platform_machine == "x86_64"` markers in
  `requirements.txt`, `ARCH == 'x86_64'` in `build.py`, or `#available` checks in Swift. Never lower its libraries,
  its macOS 15 target or its interface to suit Intel.

## How the Intel build is made

One source, two builds. See the README's "Build from source".

| | Apple silicon | Intel |
|---|---|---|
| Built by | `bun run build` (`.venv`, arm64) | `bun run build:intel` (`.venv-x86_64`, x86_64) |
| Output | `build/Crate.app`, copied to `Crate.app` | `build/intel/Crate.app` |
| Minimum macOS | 15 (essentia's arm64 wheel) | 12 |
| essentia / numpy / onnxruntime | 2.1b6.dev1389 / 2.4.6 / 1.32.0 | 2.1b6.dev1110 / 1.26.4 / 1.19.2 |
| FFmpeg, ffprobe, Deno | standalone, in `.tools/arm64/` | standalone, plus SDL2, in `.tools/x86_64/` |
| Release zip | `Crate-<version>-mac-arm64.zip` | `Crate-<version>-mac-intel.zip` |

- `tools.py <arch>` downloads the standalone tools and, for Intel, makes `.venv-x86_64` with `uv` and
  `MACOSX_DEPLOYMENT_TARGET=12.0`, so pip picks wheels that run on macOS 12.
- `build.py` builds for the machine its Python runs as (`platform.machine()`), and stops if any bundled binary asks
  for a newer macOS than the build's target (`newer_than`).
- The Intel essentia wheel leaves out `libSDL2`, which its bundled SDL 1.2 layer loads at import. Without it,
  `import essentia` hangs forever on an invisible error dialog. `build.py` copies SDL2 from `.tools/x86_64/` into
  `essentia/.dylibs/`. If the backend ever hangs at start-up, check this first.
- `Compat.swift` stands in for SwiftUI features newer than macOS 12: `Flow` (FlowLayout), `Stack` (AnyLayout),
  `FirstThatFits` (ViewThatFits), `GrowingField` (multi-line TextField), `onChanged`, `buttonMenu`,
  `windowToolbarBackground`, `reservingLines`, `pause(milliseconds:)`. `CrateMain` picks a `Window` scene on macOS 13+
  and a `WindowGroup` (`CrateAppMonterey`) on 12. The picks page deals cards into stacks instead of `ColumnsLayout`.
- `Updater.swift` picks the release zip whose name contains `-mac-intel` or `-mac-arm64`, matching the Mac it runs on.

## Building the app here

Xcode 14.2 (Swift 5.7, macOS 13.1 SDK) on macOS 12.7.6 builds the whole app in under two minutes. `uv` must be on the PATH:

```sh
cd crate
uv venv --managed-python --python 3.11 .venv
.venv/bin/python tools.py x86_64
.venv-x86_64/bin/python build.py    # build/intel/Crate.app
```

Keep the Swift code to what Swift 5.7 accepts: `return` in `switch` cases that give a value, at most ten views in one
builder, and `#if compiler(>=5.9)` around anything that needs the macOS 14 SDK. If compiling never ends, a view is
too much for the older type checker; write out its closure's parameter type or move a calculation out of it.

You can still change the Python side here. The backend is plain Python inside the app:
`/Applications/Crate.app/Contents/Resources/{backend,recommend,listen,vocals}.py`. Edit a copy in the repo, copy it
into the app to test, and commit the repo copy. After changing anything inside the app, re-sign it ad hoc:
`codesign --force --deep --sign - /Applications/Crate.app`.

Building the Python runtime natively also works: `cd crate && .venv/bin/python tools.py x86_64` needs `uv` and an
x86_64 Python 3.11 venv at `.venv` (`uv venv --managed-python --python 3.11 .venv`).

## Install the test build

```sh
ditto -x -k ~/Downloads/Crate-intel-test.zip /Applications/
xattr -dr com.apple.quarantine /Applications/Crate.app   # the test build isn't notarized
open /Applications/Crate.app
```

## Test checklist

Test the backend with a scratch support folder, then the app. Note how long each step takes.

```sh
cd /Applications/Crate.app/Contents/Resources
export T=~/crate-intel-test; mkdir -p $T/out $T/support
./runtime/bin/python3 -B backend.py check        # one "ready" line with versions
# Key and tempo of a beat on disk:
echo '{"path":"/path/to/beat.wav","folder":"'$T'/beat","tempo_minimum":85}' > $T/beat.json
CRATE_SUPPORT=$T/support ./runtime/bin/python3 -B backend.py study-beat --request $T/beat.json --cancel $T/c
# Download with an acapella (gets the 67 MB vocal model first if UVR isn't installed):
CRATE_SUPPORT=$T/support ./runtime/bin/python3 -B backend.py get-model --cancel $T/c
echo '{"url":"ytsearch1:Michael Jackson Billie Jean audio","format":"mp3","output_directory":"'$T'/out","acapella":true}' > $T/dl.json
time CRATE_SUPPORT=$T/support ./runtime/bin/python3 -B backend.py download --request $T/dl.json --cancel $T/c
echo '{"url":"ytsearch1:Michael Jackson Billie Jean audio","format":"both","output_directory":"'$T'/out"}' > $T/both.json
CRATE_SUPPORT=$T/support ./runtime/bin/python3 -B backend.py download --request $T/both.json --cancel $T/c
CRATE_SUPPORT=$T/support ./runtime/bin/python3 -B backend.py ai-status --cancel $T/c   # which AI tools Crate sees
```

Under Rosetta on Apple silicon, the download named the file `117.09 F#m - Michael Jackson - Billie Jean.mp3`, made
the `(Vocals)` file, and took about 4 minutes with the acapella. "jit (prod. Jefe) {155bpm}" studied as 155 BPM, G minor.

Then in the app, on each tab:

- **Recommend:** drop a beat, get song ideas (Claude Code or Codex if installed here, otherwise Crate's own picks),
  open a pick's Details, Get Acapella, Find Different Songs, New Beat. On the start screen, search, the four filter
  menus, Show More and Show All, and hovering a recent beat.
- **Download:** paste a YouTube link, try MP3, MP4 and Both, with and without an acapella.
- **Organize:** add a folder of a few songs, check the key and BPM in the table, edit a cell, Apply, then Undo.
- Resize the window narrow and wide. Check the chips, the filter row and the usage meter, which use `Flow`'s
  macOS 12 fallback, and the picks columns.

## Known limits

- Acapellas use the graphics card through Core ML, on macOS 12 and later. onnxruntime 1.19.2 is the last version whose
  Intel build runs on macOS 12 (1.20 and later need 13.3). `vocals.py` rewrites the model in memory first, because Core ML
  turns down its MatMul and ConvTranspose and would otherwise get it in 28 pieces, slower than the processor. Each time,
  the first part of the song runs on both, and Crate keeps the graphics card only if it is faster and agrees. So a Mac
  with a weak graphics chip may still use the processor, about 5 minutes a song. Only tested on a Radeon Pro 5500M.
- The older essentia could judge a borderline key or tempo differently from the Apple silicon version.
- On macOS 12: the usage meter is left-aligned (the fallback flow fills the width), menus are borderless, the request
  box is one line, and the Organize header always stacks.
- Claude Code and Codex may not support macOS 12. Without them Crate falls back to its own picks.

## Where to look when something breaks

- Backend stderr per run: `~/Library/Application Support/Crate/Sessions/<id>/<operation>-stderr.log`.
- App crashes: `~/Library/Logs/DiagnosticReports/Crate-*.ips`.
- A hang: `sample <pid> 3` on the `python3` or `Crate` process shows where it's stuck.
- Missing symbols at launch (`Symbol not found`, `dyld`): a binary needs newer macOS. Run
  `otool -l <file> | grep -A3 'LC_BUILD_VERSION\|LC_VERSION_MIN'` on it, then pin an older wheel for x86_64 in
  `requirements.txt` or replace the tool in `tools.py`.

## Report

Write `crate/docs/intel-test-report.md`, commit it and push it. Include:

- this Mac's model, processor, macOS version and graphics (`system_profiler SPHardwareDataType SPDisplaysDataType`)
- each checklist item: passed or failed, how long it took, and the exact error for failures
- what you fixed, with commits
- what needs the Apple silicon Mac to rebuild (Swift changes)
