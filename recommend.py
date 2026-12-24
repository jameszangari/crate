"""Recommend: song ideas for a beat from Claude Code or Codex on the producer's own plan, or from Crate alone.

Both tools run on this Mac as the signed-in user, so no API key is involved. They can't hear audio, so Crate gives
them its listening report and two pictures of the beat; Crate's measurements are the reference and the AI says when
its own reading differs. The same built-in rules go with every request so picks stay consistent between sessions."""
import concurrent.futures
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
import urllib.parse
from pathlib import Path

RULES = """# Song, acapella and freestyle matching

You are inside Crate, a Mac app for music producers. The producer added a beat and wants songs whose vocals they can drop on it in Ableton. Crate downloads your picks from YouTube and makes acapellas from them, so name real, released songs that are on YouTube.

## What counts as a good match

Find a vocal the producer could drop into Ableton and want to keep playing after the hook comes in. Judge the **entire vocal performance**, including hooks, features, sung phrases, ad-libs and flow changes. The beat can be rearranged. Ignore mismatched intro lengths, section order and total runtime unless the producer asks for a fixed edit. A great isolated verse cannot rescue a bad full-song pairing.

Start each beat from scratch. Carry forward the evaluation method and the producer's remembered preferences about quality. Do not seed the search with past winners, recent suggestions or a standing artist list. Treat artists suggested for this beat as leads unless the producer restricts the search to them. On a retry for the same beat, retain its constraints, address what missed and bring new options; never repeat a song already suggested for this beat.

## Leave the vocal's pitch alone

The goal is a vocal that fits this beat at its **original pitch**. Pitching a voice changes its character, so it is the last resort.

- Search by key from the start: look for songs in the beat's key or its relative first, then in the close keys one note apart. The request lists them for this beat.
- Changing the vocal's tempo is fine, because warping in Ableton keeps the pitch. A modest tempo change beats any pitch change.
- Choose a song that needs a pitch change only when, after a real search, fewer than three strong vocals work at original pitch. Rank it below every pick that does, keep the shift as small as possible, and say in shortfall that the search ran short of vocals at original pitch. A famous or tempting song is not a reason.
- Being in key is not enough on its own: the vocal still has to suit the groove and mood. If the first searches turn up weak matches, search those keys further before considering a pitch change.
- Only a producer who asks for a pitched vocal changes this.

## Work before answering

1. **Establish the beat.** You cannot hear audio. Crate measured the beat and gives you a listening report plus a spectrogram and a pitch-class chart; look at both pictures when they are provided. Use the report's pulse, snare placement, half/double-time feel, tonal center, mode and any key or energy changes. Crate's key and BPM are the reference: if the report or pictures make you read them differently (for example half-time, or the relative major), say so in measurement_note and explain why, but keep Crate's values unless the evidence is clear. Preserve fractional BPM. Distinguish measured, user-supplied and estimated values.
2. **Describe the pocket.** Identify straight or swung subdivisions, kick and bass accents, phrase length, rests, melodic density and emotional delivery. Decide what the voice should do against those elements. A fast grid can carry a slow vocal. A busy lead may need clipped, mostly spoken lines that leave the melody exposed. A reflective beat may call for a softer conversational delivery. Default to rap when the beat leaves the choice open. Explore singing or melodic rap when the harmony and mood support it. Honor explicit rap-only requests.
3. **Search broadly.** Build a wider pool than the final three. Look across eras and scenes for recognizable records and less obvious fits. Exclude the original song behind a known sample by default. Respect any artist exclusions. Check whether the existing sample and new vocal compete for the same space.
4. **Verify each finalist.** Find the exact release, remix or performance. Cross-check BPM and key against reliable track-specific sources, ideally two independent sources, and list them in sources. Resolve half-time equivalents and enharmonic names before calling values disputed. Flag unresolved conflicts or unknowns. Never borrow a studio BPM for a live freestyle or invent a precise tempo, key or timestamp; use null when unknown.
5. **Compare on the same pulse.** Give the original BPM; Crate computes its equivalent on the beat's grid and the tempo change, (target BPM / equivalent source BPM − 1) × 100, positive meaning faster. For example, 78.5 against 157 is exact at double time. Prefer zero stretch, but stretch before you pitch. If the producer asks for exact matches only, exclude near matches.
6. **Check the whole performance.** Compare stressed syllables, pickups, pauses and flow switches with the drums. Check sustained hook notes, harmonies and pitched ad-libs against the chords, especially on melodic beats. A reported song key is a clue about the recording. Relative keys alone cannot prove a hook works. In a close key, check the sustained hook notes against the one note that differs. If transposition really is the last resort, justify the signed semitone shift and flag the vocal tone risk. Reject obvious clashes, persistent drift and awkward phrasing even when metadata lines up.
7. **Nothing is auditioned.** You cannot play the vocal over the beat, so frame cadence and harmony as predictions and give a specific test. Never claim to have heard an overlay.

Rank by convincing full-vocal pocket, harmonic fit and emotional delivery. Original pitch comes first, then the least tempo change among strong matches. Give more weight to harmony as the vocal or instrumental gets more melodic. Return three genuine contenders. If fewer qualify, explain the shortfall in one line in shortfall and leave out filler.

## How to fill in the answer

While you work, before each round of searches, write one short plain sentence (under 20 words) saying what you are looking for next and why, such as "The beat is half-time, so I'm after slower story raps around 70 BPM." The producer watches these live. Never name a song as a pick there.

Give the answer, with no process recap. Plain sentences, no Markdown. The producer skims this while making music, so keep every field short: lead with the point, use everyday words and stay under the word limits.
- beat_summary: one sentence, under 25 words, on the groove and the vocal delivery the beat calls for.
- felt_pulse: the BPM and felt pulse, such as "140, felt at 70 (half-time)".
- picks, best first. why: one sentence, under 20 words, with one concrete reason the vocal works against this beat. Leave out tempo and key matches, which the producer already sees next to the song. cadence, whole_vocal and ableton: under 30 words each. cadence: how the phrasing, stresses and breathing room interact with this beat. whole_vocal: how the hook, verses and any features hold up musically, naming the biggest risk. ableton: source tempo, project tempo, leave at original pitch (or, as a last resort, the signed semitone shift), and one specific alignment or listening cue. For picks 2 and 3, why ends with the tradeoff that puts it below the one before. Avoid generic praise, invented fit scores and repeating the same text across fields.
- more: every other song you came across in this search that could work on this beat, strongest first, down to the long shots, with any that need a pitch change last. The producer opens these a few at a time when the top three miss, so be complete: an open search usually turns up 10 to 20, and 30 is the most. Stay under the same limits as the picks. Do no extra searches for them, never repeat a pick, never add a song you did not come across in the search, and leave out only songs that plainly clash with the beat. why: under 15 words on what fits and what holds it back. Give original_bpm and key only as your sources had them, otherwise null. sources: the one best source.
- youtube_search: what to type into YouTube to find the original studio version (artist and song, no extra words).
- test_first: one quick test for pick 1: where to align it, what to listen for over 16 bars and what would rule it out at the hook. Under 40 words.
- verification: what was measured (by Crate), researched or left uncertain, including any disputed metadata of the three picks. Under 50 words.
"""

PICK = {
    'type': 'object',
    'additionalProperties': False,
    'required': ['artist', 'song', 'year', 'why', 'original_bpm', 'key', 'cadence', 'whole_vocal', 'ableton', 'youtube_search', 'sources'],
    'properties': {
        'artist': {'type': 'string'},
        'song': {'type': 'string'},
        'year': {'type': ['string', 'null']},
        'why': {'type': 'string'},
        'original_bpm': {'type': ['number', 'null']},
        'key': {'type': ['string', 'null'], 'description': 'One key name only, the best-supported reading, such as "Ebm" or "F#". Put disagreements between sources in why or verification, never here. null when unknown.'},
        'cadence': {'type': 'string'},
        'whole_vocal': {'type': 'string'},
        'ableton': {'type': 'string'},
        'youtube_search': {'type': 'string'},
        'sources': {'type': 'array', 'items': {'type': 'object', 'additionalProperties': False, 'required': ['name', 'url'], 'properties': {'name': {'type': 'string'}, 'url': {'type': 'string'}}}},
    },
}
# Runners-up carry only what the search already turned up, so writing them adds little to the wait.
MORE_FIELDS = ['artist', 'song', 'year', 'why', 'original_bpm', 'key', 'sources']
MORE = {**PICK, 'required': MORE_FIELDS, 'properties': {name: PICK['properties'][name] for name in MORE_FIELDS}}
MORE_LIMIT = 30
SCHEMA = {
    'type': 'object',
    'additionalProperties': False,
    'required': ['beat_summary', 'felt_pulse', 'measurement_note', 'picks', 'more', 'shortfall', 'test_first', 'verification'],
    'properties': {
        'beat_summary': {'type': 'string'},
        'felt_pulse': {'type': 'string'},
        'measurement_note': {'type': ['string', 'null'], 'description': 'Only when your reading of the BPM or key differs from Crate\'s measurement: what differs and what it means for choosing a vocal, under 35 words. null when you agree.'},
        'picks': {'type': 'array', 'items': PICK, 'maxItems': 3},
        'more': {'type': 'array', 'items': MORE, 'maxItems': MORE_LIMIT},
        'shortfall': {'type': ['string', 'null']},
        'test_first': {'type': 'string'},
        'verification': {'type': 'string'},
    },
}

STEPS = ['Studying your beat', 'Thinking about the pocket', 'Searching songs, checking BPM and key', 'Choosing the best three', 'Finding them on YouTube']
VERIFY_SITES = re.compile(r'tunebat|songbpm|getsongbpm|musicstax|songdata|chosic|bpmfinder|key.*bpm|bpm.*key|\bbpm\b', re.I)
LOOKUP_WORDS = re.compile(r'\b(?:bpm|key|tempo|tunebat|songbpm|getsongbpm|musicstax|songdata|chosic|bpmfinder|hooktheory)\b|\.(?:com|io|net)\b', re.I)
HOME = Path.home()
SEARCH_PATH = [str(HOME / '.local/bin'), str(HOME / '.claude/local'), '/opt/homebrew/bin', '/usr/local/bin', str(HOME / '.npm-global/bin'), str(HOME / '.bun/bin'), str(HOME / '.volta/bin'), '/usr/bin', '/bin']
INSTALL = {'claude': 'https://claude.com/product/claude-code', 'codex': 'https://developers.openai.com/codex/cli'}


def environment():
    """The signed-in user's environment with the usual install folders on PATH; apps opened from Finder get a minimal one."""
    values = dict(os.environ)
    values['PATH'] = os.pathsep.join(dict.fromkeys(SEARCH_PATH + values.get('PATH', '').split(os.pathsep)))
    values.pop('PYTHONPATH', None)
    values.pop('PYTHONNOUSERSITE', None)
    return values


def find(name):
    found = shutil.which(name, path=environment()['PATH'])
    if found:
        return found
    if name == 'codex':
        for app in (Path('/Applications/Codex.app'), HOME / 'Applications/Codex.app'):
            for candidate in (app / 'Contents/Resources/codex', app / 'Contents/MacOS/codex'):
                if candidate.is_file():
                    return str(candidate)
    return None


def signed_in(name, path):
    try:
        if name == 'claude':
            completed = subprocess.run([path, 'auth', 'status'], capture_output=True, timeout=20, env=environment())
            return bool(json.loads(completed.stdout or b'{}').get('loggedIn'))
        completed = subprocess.run([path, 'login', 'status'], capture_output=True, timeout=20, env=environment())
        return completed.returncode == 0 and b'not logged in' not in (completed.stdout + completed.stderr).lower()
    except Exception:
        return False


def status():
    """Each tool: installed or not, signed in or not, and where to get it."""
    tools = []
    for name, label in (('claude', 'Claude Code'), ('codex', 'Codex')):
        path = find(name)
        tools.append({'id': name, 'name': label, 'installed': bool(path), 'signed_in': bool(path) and signed_in(name, path), 'install_url': INSTALL[name]})
    return tools


def claude_usage(path, folder):
    """Claude Code's own /usage report: each limit's share used and when it resets. It asks the model nothing, so it costs nothing."""
    completed = subprocess.run([path, '-p', '/usage', '--output-format', 'json', '--setting-sources', '', '--strict-mcp-config', '--no-session-persistence'],
                               capture_output=True, stdin=subprocess.DEVNULL, timeout=30, env=environment(), cwd=folder)
    return claude_limits(str(json.loads(completed.stdout).get('result') or ''))


def claude_limits(report):
    limits = []
    for what, scope, used, rest in re.findall(r'^Current (session|week)(?: \(([^)]*)\))?: (\d+(?:\.\d+)?)% used(.*)$', report, re.M):
        resets = re.search(r'resets (.+?)(?: \([^)]*\))?$', rest.strip())
        label = '5 hours' if what == 'session' else 'Week' if not scope or scope == 'all models' else f'Week, {scope}'
        limits.append({'label': label, 'used': float(used), 'resets': resets.group(1) if resets else None})
    return limits


def codex_usage(path, folder):
    """Codex's current limits, from the local server its own apps talk to."""
    process = subprocess.Popen([path, 'app-server'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=environment(), cwd=folder)
    timer = threading.Timer(20, process.kill)
    timer.start()

    def send(message):
        process.stdin.write(json.dumps(message) + '\n')
        process.stdin.flush()

    try:
        send({'id': 1, 'method': 'initialize', 'params': {'clientInfo': {'name': 'crate', 'title': 'Crate', 'version': '1'}}})
        for line in process.stdout:
            message = json.loads(line)
            if message.get('id') == 1:
                send({'method': 'initialized'})
                send({'id': 2, 'method': 'account/rateLimits/read'})
            elif message.get('id') == 2:
                return codex_limits((message.get('result') or {}).get('rateLimits') or {})
        return []
    finally:
        timer.cancel()
        process.kill()
        process.wait()


def codex_limits(report):
    limits = []
    for window in (report.get('primary'), report.get('secondary')):
        if not window or window.get('usedPercent') is None:
            continue
        minutes, resets = window.get('windowDurationMins') or 0, window.get('resetsAt')
        hours = round(minutes / 60)
        label = 'Week' if minutes == 10080 else f'{hours // 24} days' if hours >= 48 else f'{hours} hours' if hours else 'Limit'
        # Same wording as Claude Code's report: “Dec 14 at 12:10am”.
        when = time.strftime('%b %-d at %-I:%M%p', time.localtime(resets)) if resets else None
        limits.append({'label': label, 'used': float(window['usedPercent']), 'resets': when and when[:-2] + when[-2:].lower()})
    return limits


def usage(folder):
    """How much of each tool's plan is used, by tool. One that can't say (signed out, an API key, an older version) is left out."""
    def read(name, reader):
        path = find(name)
        try:
            return name, reader(path, folder) if path else []
        except Exception as error:
            print(f'{name} usage: {error}', file=sys.stderr)
            return name, []

    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        return {name: limits for name, limits in pool.map(lambda item: read(*item), (('claude', claude_usage), ('codex', codex_usage))) if limits}


def sign_in(name, folder):
    """Opens the tool's own sign-in in Terminal, which hands off to the browser."""
    path = find(name)
    if not path:
        raise RuntimeError(f'{"Claude Code" if name == "claude" else "Codex"} isn’t installed.')
    script = Path(folder) / 'Sign In.command'
    command = f'"{path}" auth login' if name == 'claude' else f'"{path}" login'
    script.write_text(f'#!/bin/sh\nclear\necho "Signing in for Crate. Your browser will open; finish there."\necho\n{command}\necho\necho "Done. You can close this window and go back to Crate."\n')
    script.chmod(0o755)
    subprocess.run(['open', '-a', 'Terminal', str(script)], check=True)


# --- Tempo and key math, done by Crate so every engine shows the same numbers.

PITCHES = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']


def parse_key(key_name, value):
    value = key_name(value)
    return (PITCHES.index(value.rstrip('m')), value.endswith('m'), value) if value else None


def on_grid(original, beat_bpm):
    """The source tempo's equivalent on the beat's grid (half, same or double) and the tempo change in percent."""
    if not original or not beat_bpm:
        return None, None
    equivalent = min((original * multiple for multiple in (0.5, 1, 2)), key=lambda value: abs(math.log(beat_bpm / value)))
    return round(equivalent, 2), round((beat_bpm / equivalent - 1) * 100, 1)


def key_move(key_name, song_key, beat_key):
    """How the vocal's key relates to the beat's: same, relative or close (all usable at original pitch), or the signed
    semitone shift to the nearest of the first two. The shift is None where the hook needs a listen instead."""
    song, beat = parse_key(key_name, song_key), parse_key(key_name, beat_key)
    if not song or not beat:
        return None, None
    if song[0] == beat[0] and song[1] != beat[1]:
        # Same root, other mode (C# over C#m): no transposition fixes that; whether the hook's third rubs is a listening call.
        return 'Same root, ' + ('minor' if song[1] else 'major'), None
    target = beat[0] if song[1] == beat[1] else (beat[0] + (3 if beat[1] else 9)) % 12
    shift = (target - song[0]) % 12
    if shift > 6:
        shift -= 12
    if abs(shift) == 5:
        # A fifth apart, the two scales differ by one note, so the vocal can stay at its own pitch.
        return 'Close key', None
    relation = ('Same key' if song[1] == beat[1] else 'Relative ' + ('minor' if song[1] else 'major')) if shift == 0 else None
    return relation, shift


def pitch_rank(pick):
    """Sorts songs by how safely the vocal keeps its own pitch; needing a pitch change is the last resort."""
    if pick.get('semitones'):
        return 4
    relation = pick.get('key_relation') or ''
    return 0 if pick.get('semitones') == 0 else 1 if relation == 'Close key' else 2 if relation else 3


def natural_keys(key_name, beat_key):
    """The keys whose vocals work on the beat at original pitch: its own and relative, then the close ones."""
    names = [name + mode for name in PITCHES for mode in ('', 'm')]
    moves = {name: key_move(key_name, name, beat_key) for name in names}
    return [name for name in names if moves[name][1] == 0], [name for name in names if moves[name][0] == 'Close key']


def clean_key(backend, value):
    """A single key name, even when the AI wrote a sentence such as "C# (Spotify); Fm per AcousticBrainz", whose first reading wins."""
    if not value:
        return None
    found = backend.key_name(value) or (lambda match: match and backend.key_name(match[1]))(re.match(r'\s*([A-G](?:#|b|♯|♭)?\s*(?:minor|min|major|maj|m)?)(?![a-z])', value))
    return found or None


def finish_pick(backend, pick, beat_key, beat_bpm, check_catalog=True, deadline=None):
    """Adds Crate's own grid math and a catalog cross-check to a pick. Past the deadline the cross-check is left out."""
    pick['key'] = clean_key(backend, pick.get('key'))
    if check_catalog and (not deadline or time.time() < deadline) and pick.get('artist') and pick.get('song'):
        found = None
        # A long list of songs can trip the catalog's rate limit, which clears within seconds.
        for wait in (2, 3, None):
            try:
                found = backend.catalog_lookup(pick['artist'], pick['song'], None)
                break
            except Exception as error:
                if wait is None or (deadline and time.time() + wait > deadline) or not re.search(r'\b(?:429|50\d)\b', str(error)):
                    print(f'Catalog lookup failed: {error}', flush=True, file=sys.stderr)
                    break
                time.sleep(wait)
        # The catalog search can land on a remix or another song with a similar name; only the same title counts.
        if found and backend.simplified(found['match'].partition(' - ')[2]) != backend.simplified(re.sub(r'\s*[(\[].*?[)\]]', '', pick['song'])):
            found = None
        if found:
            agree_tempo = bool(pick.get('original_bpm')) and min(abs(math.log(found['bpm'] * multiple / pick['original_bpm'])) for multiple in (0.5, 1, 2)) < 0.02
            agree_key = backend.key_relation(pick.get('key'), found['key']) in ('same', 'relative') if pick.get('key') else False
            pick['catalog'] = {'bpm': found['bpm'], 'key': found['key'], 'match': found['match'], 'agrees_tempo': agree_tempo, 'agrees_key': agree_key, 'filled': not pick.get('key') or not pick.get('original_bpm')}
            if not pick.get('original_bpm'):
                pick['original_bpm'] = found['bpm']
            if not pick.get('key'):
                pick['key'] = found['key']
    pick['grid_bpm'], pick['tempo_change'] = on_grid(pick.get('original_bpm'), beat_bpm)
    pick['key_relation'], pick['semitones'] = key_move(backend.key_name, pick.get('key'), beat_key)
    return pick


def youtube(backend, picks, cancel):
    """Each pick's audio on YouTube, so Listen opens it and Download gets a real link. The album audio from YouTube
    Music comes first, explicit when there is an explicit version; a YouTube video only when YouTube Music has no match.
    youtube.explicit is True or False from YouTube Music, and None when Crate couldn't tell."""
    yt_dlp = backend.load_downloader()
    params = {'quiet': True, 'no_warnings': True, 'extract_flat': 'in_playlist', 'skip_download': True, 'noplaylist': True}
    try:
        params['js_runtimes'] = {'deno': {'path': backend.tool('deno')}}
    except RuntimeError:
        pass

    def video_score(entry, pick):
        """Higher for the audio upload, lower for music videos, lyric videos and other versions."""
        title = entry.get('title') or ''
        if backend.OTHER_VERSION.search(title) and not backend.OTHER_VERSION.search(pick['song']):
            return -9
        points = 0
        if re.search(r'official\s+audio|[(\[]audio[)\]]', title, re.I):
            points += 3
        # An auto-generated album track is titled with the song alone, on the artist's channel.
        if backend.song_title(title) == backend.song_title(pick['song']):
            points += 2
        if re.search(r'\bvideo\b|visuali[sz]er', title, re.I):
            points -= 3
        return points

    def lookup(pick):
        query = pick.get('youtube_search') or f"{pick['artist']} {pick['song']}"
        try:
            song = backend.find_song(pick['artist'], pick['song'], query) or (backend.find_song(pick['artist'], pick['song']) if pick.get('youtube_search') else None)
            if song:
                pick['youtube'] = {'url': f"https://www.youtube.com/watch?v={song['id']}", 'title': song['title'], 'channel': song['artists'], 'duration': song['duration'], 'explicit': song['explicit'], 'album': song['album']}
                return pick
        except Exception as error:
            print(f'YouTube Music lookup failed for {query}: {error}', flush=True, file=sys.stderr)
        try:
            with yt_dlp.YoutubeDL(params) as client:
                result = client.extract_info(f'ytsearch8:{query}', download=False, process=False)
            entries = [entry for entry in result.get('entries') or [] if entry]
            # max keeps YouTube's order among equals.
            entry = max(entries, key=lambda entry: video_score(entry, pick)) if entries else None
            if entry:
                video = entry.get('id')
                pick['youtube'] = {'url': f'https://www.youtube.com/watch?v={video}' if video else entry.get('url'), 'title': entry.get('title'), 'channel': entry.get('channel') or entry.get('uploader'), 'duration': entry.get('duration'), 'explicit': None}
        except Exception as error:
            print(f'YouTube lookup failed for {query}: {error}', flush=True, file=sys.stderr)
        if not pick.get('youtube'):
            pick['youtube'] = {'url': 'https://www.youtube.com/results?search_query=' + urllib.parse.quote(query), 'title': None, 'search': True, 'query': query, 'explicit': None}
        return pick

    with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
        return list(pool.map(lookup, picks))


def find_links(backend, arguments):
    """Looks up saved picks again, for picks found before YouTube Music and explicit versions were checked."""
    songs = json.loads(Path(arguments.request).read_text())['songs']
    found = youtube(backend, [{key: song.get(key) for key in ('artist', 'song', 'youtube_search')} for song in songs], arguments.cancel)
    backend.emit('links', links=[pick['youtube'] for pick in found])


# --- The prompt.

def prompt(request, images, key_name):
    beat = request['beat']
    lines = ['## The beat', f"Name: {beat.get('title') or 'Untitled'}", f"Crate measured: {beat.get('bpm') or 'unknown'} BPM, key {beat.get('key') or 'unknown'}, length {int(beat.get('duration') or 0) // 60}:{int(beat.get('duration') or 0) % 60:02d}."]
    matching, close = natural_keys(key_name, beat.get('key'))
    if matching:
        lines.append(f"Vocals that fit at original pitch: {' or '.join(matching)} first, then the close keys {', '.join(close)}.")
    if beat.get('warnings'):
        lines.append('Crate flagged: ' + '; '.join(beat['warnings']) + '.')
    if request.get('study') and beat.get('report'):
        lines += ['', 'Crate’s listening report:', beat['report']]
        if images:
            lines += ['', 'Pictures of the beat (open both):',
                      f'- {images[0]}: spectrogram, time left to right over the whole beat, frequency bottom (30 Hz) to top (16 kHz) on a log scale, brighter is louder.',
                      f'- {images[1]}: pitch classes over time, rows bottom to top C, C#, D, Eb, E, F, F#, G, Ab, A, Bb, B; brighter means that note is more present.']
    elif beat.get('chips'):
        lines.append('Feel: ' + ', '.join(beat['chips']) + '.')
    lines += ['', '## The request', request.get('prompt', '').strip() or 'No extra request: find the best vocals for this beat.']
    if request.get('lookups'):
        limit = request['lookups']
        lines.append(f'Look-up limit: at most {limit} look-ups in all, web searches and page reads together, so the producer gets picks sooner. Crate turns away any past that. Plan for it: spend about two thirds finding candidates and the rest checking the top three. One reliable source per pick is enough. When they run out, answer with what you have.')
    if request.get('exact'):
        lines.append('Exact matches only: the original tempo must land on the beat’s grid (same, half or double) with no tempo change, in the same or relative key at original pitch. Leave out near matches.')
    if request.get('pool'):
        if request.get('artists'):
            names = ', '.join(artist['name'] for artist in request['artists'])
            where = 'their most-played songs on Spotify' + (' and their songs in the producer’s playlists' if request.get('library') else '')
            lines += ['', f'Pick only songs by these artists: {names}. The list below is {where} (artist — song, catalog key and BPM when known). Do not suggest anything outside this list. Spread the picks across the artists when the fits allow. If fewer than three songs on the list sit on this beat, give fewer and say why in shortfall.']
        else:
            lines += ['', 'Pick only from the producer’s own playlists below (artist — song, catalog key and BPM when known). Do not suggest anything outside this list.']
        lines += [f"- {', '.join(song['artists'])} — {song['name']}" + (f" ({song.get('key') or '?'}, {song.get('bpm') or '?'} BPM)" if song.get('key') or song.get('bpm') else '') for song in request['pool'][:400]]
    if request.get('memory'):
        lines += ['', '## What the producer has said before (apply to every beat)'] + [f'- {item}' for item in request['memory']]
    if request.get('feedback'):
        lines += ['', '## Retry', 'The last picks for this beat missed: ' + request['feedback'] + '. Keep the beat’s constraints, address that, and bring new options.']
    if request.get('exclude'):
        lines += ['', 'Already suggested for this beat, never suggest again:'] + [f'- {item}' for item in request['exclude']]
    lines += ['', 'Finish with the structured output only; apart from the short live notes, write nothing else.']
    return '\n'.join(lines)


# --- Running the tools.

class Progress:
    """Tells the app which step is running, how many look-ups there have been, and what is happening right now."""

    def __init__(self, emit, limit=None, enforced=False):
        self.emit = emit
        self.limit = limit
        # Only Claude Code can be stopped at the limit; Codex is asked to keep to it.
        self.enforced = enforced
        self.step = -1
        self.lookups = 0
        self.last = None

    def to(self, step, detail=None):
        if step > self.step or detail:
            self.step = max(self.step, step)
            self.emit('recommend_progress', step=self.step, steps=STEPS, detail=detail)

    def activity(self, kind, text):
        """kind is search, check, read, look, think, write or note (a sentence from the AI itself)."""
        text = ' '.join((text or '').split())[:240]
        if text and text != self.last:
            self.last = text
            self.emit('recommend_activity', activity=kind, text=text)

    def count(self):
        """False once the limit is used up: Crate turns the look-up away, so it neither counts nor shows."""
        if self.enforced and self.limit and self.lookups >= self.limit:
            self.activity('think', f'Used all {self.limit} look-ups, so it’s going with what it found')
            return False
        self.lookups += 1
        self.to(2, f'{self.lookups}/{self.limit} look-ups' if self.limit and self.lookups <= self.limit else f'{self.lookups} {"look-up" if self.lookups == 1 else "look-ups"}')
        return True

    def search(self, query):
        if not self.count():
            return
        query = query or ''
        # Search operators and site names say nothing to a producer; the song or sound being looked up does.
        words = re.sub(r'\bsite:\S+|[“”"]|\b(?:OR|AND)\b', ' ', query)
        checking = bool(VERIFY_SITES.search(words))
        if checking:
            subject = ' '.join(LOOKUP_WORDS.sub(' ', words).split()).strip(' ,;:-–—&')
            # With a tempo or key named and no song, it is hunting for candidates.
            if subject and not re.search(r'\b(?:songs?|list|tracks?|playlist|camelot)\b|\d\s*$', subject, re.I):
                return self.activity('check', f'Checking BPM and key: {subject}')
        if words.strip():
            self.activity('search', 'Searching: ' + ' '.join(words.split()))

    def read(self, url):
        if not self.count():
            return
        site = re.sub(r'^www\.', '', urllib.parse.urlparse(url or '').netloc)
        if site:
            self.activity('read', f'Reading {site}')


def friendly(name, text):
    label = 'Claude Code' if name == 'claude' else 'Codex'
    lowered = text.lower()
    if re.search(r'not logged in|log ?in|authenticat|401|unauthori|oauth|credential', lowered):
        return f'{label} isn’t signed in. Choose Sign In… under “Ideas by”, then try again.'
    if re.search(r'rate.?limit|usage limit|quota|429|out of credits|limit reached', lowered):
        return f'Your {label} plan has hit its usage limit for now. Try again after it resets, or switch “Ideas by” to Crate only.'
    if re.search(r'network|enotfound|econn|timed? ?out|offline', lowered):
        return f'{label} couldn’t reach the internet. Check your connection and try again.'
    return f'{label} stopped without an answer. ' + (text.strip().splitlines()[-1][:300] if text.strip() else 'Try again.')


def stream(arguments, folder, cancelled, on_line):
    """Runs a tool, handing each stdout line to on_line; stops it when Crate cancels."""
    log = open(Path(folder) / 'ai-stderr.log', 'w')
    process = subprocess.Popen(arguments, cwd=folder, stdout=subprocess.PIPE, stderr=log, stdin=subprocess.DEVNULL, env=environment(), text=True, bufsize=1)
    try:
        for line in process.stdout:
            try:
                cancelled()
            except BaseException:
                process.terminate()
                raise
            line = line.strip()
            if line:
                on_line(line)
        process.wait(timeout=30)
    finally:
        if process.poll() is None:
            process.kill()
        log.close()
    return process.returncode, (Path(folder) / 'ai-stderr.log').read_text(errors='replace')


# Claude Code runs this before each web search or page read; exit code 2 turns the look-up away and tells Claude why.
LIMIT_HOOK = r'''
import fcntl, sys
limit = int(sys.argv[1])
with open(sys.argv[2], 'a+') as counter:
    fcntl.flock(counter, fcntl.LOCK_EX)
    counter.seek(0)
    used = len(counter.read())
    counter.write('.')
if used >= limit:
    print(f'Look-up limit reached: all {limit} are used. Do not search or read pages again. Write the answer now with what you found, and say in verification what is left unchecked.', file=sys.stderr)
    sys.exit(2)
'''


def limit_settings(folder, limit):
    """Settings for Claude Code that hold it to the look-up limit."""
    script = Path(folder) / 'lookup-limit.py'
    script.write_text(LIMIT_HOOK)
    command = ' '.join(shlex.quote(part) for part in (sys.executable, '-I', str(script), str(limit), str(Path(folder) / 'lookups-used')))
    return json.dumps({'hooks': {'PreToolUse': [{'matcher': 'WebSearch|WebFetch', 'hooks': [{'type': 'command', 'command': command}]}]}})


def run_claude(path, text, folder, images, progress, cancelled):
    result = {}
    errors = []
    running = set()

    def on_line(line):
        try:
            event = json.loads(line)
        except ValueError:
            return
        kind = event.get('type')
        if kind == 'assistant':
            for block in (event.get('message') or {}).get('content') or []:
                if block.get('type') == 'tool_use':
                    name, tool_input = block.get('name'), block.get('input') or {}
                    running.add(block.get('id'))
                    if name == 'Read':
                        progress.to(0)
                        progress.activity('look', 'Looking at which notes the beat uses' if 'pitch' in tool_input.get('file_path', '') else 'Looking at the beat’s spectrogram')
                    elif name == 'WebSearch':
                        progress.search(tool_input.get('query'))
                    elif name == 'WebFetch':
                        progress.read(tool_input.get('url'))
                elif block.get('type') == 'text':
                    progress.activity('note', block.get('text'))
        elif kind == 'user':
            content = (event.get('message') or {}).get('content')
            for block in content if isinstance(content, list) else []:
                running.discard(block.get('tool_use_id'))
        elif kind == 'stream_event':
            # Partial messages show when a stretch of thinking or the final write-up begins, which can each run half a minute.
            detail = event.get('event') or {}
            block = detail.get('content_block') or {}
            if detail.get('type') == 'content_block_start' and block.get('type') == 'thinking' and not running:
                progress.to(1)
                progress.activity('think', 'Weighing up what it found' if progress.lookups else 'Thinking about the pocket')
            elif detail.get('type') == 'content_block_start' and block.get('name') == 'StructuredOutput':
                progress.to(3)
                progress.activity('write', 'Writing up the picks')
        elif kind == 'result':
            result.update(event)
        if event.get('error'):
            errors.append(str(event.get('error')))

    arguments = [path, '-p', '--output-format', 'stream-json', '--verbose', '--include-partial-messages', '--json-schema', json.dumps(SCHEMA), '--system-prompt', RULES,
                 '--tools', 'Read,WebSearch,WebFetch', '--allowedTools', 'Read(./**)', 'WebSearch', 'WebFetch', '--permission-mode', 'dontAsk',
                 '--setting-sources', '', '--strict-mcp-config', '--no-session-persistence', '--disable-slash-commands']
    if progress.limit:
        arguments += ['--settings', limit_settings(folder, progress.limit)]
    arguments.append(text)
    progress.to(0)
    code, log = stream(arguments, folder, cancelled, on_line)
    answer = result.get('structured_output')
    if not answer and result.get('result'):
        try:
            answer = json.loads(result['result'])
        except ValueError:
            answer = None
    if result.get('is_error') or not isinstance(answer, dict):
        raise RuntimeError(friendly('claude', ' '.join(errors + [str(result.get('result') or ''), str(result.get('api_error_status') or ''), log])))
    return answer


def run_codex(path, text, folder, images, progress, cancelled):
    schema = Path(folder) / 'answer-schema.json'
    schema.write_text(json.dumps(SCHEMA))
    last = Path(folder) / 'answer.json'
    errors = []

    def on_line(line):
        try:
            event = json.loads(line)
        except ValueError:
            return
        item = event.get('item') or {}
        kind = item.get('type') or item.get('item_type') or ''
        done = event.get('type') == 'item.completed'
        if 'web_search' in kind:
            # The query is only known once a search finishes.
            if done:
                action = item.get('action') or {}
                if action.get('url'):
                    progress.read(action['url'])
                else:
                    progress.search(item.get('query'))
            else:
                progress.to(2)
        elif kind == 'reasoning':
            progress.to(1)
            progress.activity('think', re.sub(r'[*#`]', '', item.get('text') or '').strip().split('\n')[0])
        elif kind == 'agent_message' and done:
            progress.to(1)
            # The last message is the answer itself, as JSON.
            if not (item.get('text') or '').lstrip().startswith('{'):
                progress.activity('note', item.get('text'))
        elif kind in ('command_execution', 'file_read'):
            progress.to(0)
        if event.get('type') in ('error', 'turn.failed'):
            errors.append(str(event.get('message') or (event.get('error') or {}).get('message') or json.dumps(event)))

    arguments = [path, 'exec', '--json', '--ephemeral', '--ignore-user-config', '--skip-git-repo-check', '--sandbox', 'read-only', '--output-schema', str(schema), '--output-last-message', str(last),
                 '-c', 'approval_policy="never"', '-c', 'web_search="live"', '-c', 'tools.web_search=true']
    for image in images:
        arguments += ['--image', image]
    # --image takes every value that follows it, so “--” keeps the prompt from being read as another picture.
    arguments += ['--', RULES + '\n\n' + text]
    progress.to(0)
    code, log = stream(arguments, folder, cancelled, on_line)
    try:
        answer = json.loads(last.read_text())
    except (OSError, ValueError):
        answer = None
    if not isinstance(answer, dict):
        # Codex logs routine notices too, so its own error wins over the log.
        raise RuntimeError(friendly('codex', errors[-1] if errors else log))
    return answer


def crate_only(backend, request, arguments, progress):
    """Without an AI: popular and similar songs in the beat's key and tempo, or the producer's playlist songs that fit."""
    beat = request['beat']
    beat_key, beat_bpm = backend.key_name(beat.get('key')), beat.get('bpm')
    progress.to(2)
    if request.get('pool') is not None:
        pool = [song for song in request['pool'] if song.get('key') and song.get('bpm')]
    else:
        pool, _ = backend.discover_tracks(['Hip-Hop', 'R&B', 'Pop'], beat_key, beat_bpm, arguments.cancel, lambda message, done, total: progress.to(2, message))
    progress.to(3)
    excluded = {backend.simplified(item) for item in request.get('exclude') or []}
    fits = []
    for song in pool:
        if not backend.key_fits(song['key'], beat_key) or not backend.tempo_fits(song['bpm'], beat_bpm):
            continue
        if backend.simplified(f"{', '.join(song['artists'])} — {song['name']}") in excluded:
            continue
        grid, change = on_grid(song['bpm'], beat_bpm)
        relation, shift = key_move(backend.key_name, song['key'], beat_key)
        if request.get('exact') and (abs(change or 0) > 0.5 or (beat_key and shift != 0)):
            continue
        fits.append(((pitch_rank({'key_relation': relation, 'semitones': shift}), backend.fit_distance(song, beat_key, beat_bpm)), song))
    # Different artists first; when the producer named artists, a second pass fills in with more songs by them.
    ranked = [song for _, song in sorted(fits, key=lambda item: item[0])]
    chosen, artists = [], set()
    for song in ranked:
        lead = backend.simplified(song['artists'][0] if song['artists'] else '')
        if lead not in artists:
            artists.add(lead)
            chosen.append(song)
    if request.get('artists'):
        chosen += [song for song in ranked if song not in chosen]
    picks = []
    for song in chosen:
        picks.append({'artist': ', '.join(song['artists']), 'song': song['name'], 'year': None, 'why': None, 'original_bpm': song['bpm'], 'key': song['key'],
                      'cadence': None, 'whole_vocal': None, 'ableton': None, 'youtube_search': f"{song['artists'][0] if song['artists'] else ''} {song['name']}", 'sources': []})
        if len(picks) == 3 + MORE_LIMIT:
            break
    picks, more = picks[:3], picks[3:]
    return {'beat_summary': None, 'felt_pulse': None, 'measurement_note': None, 'picks': picks, 'more': more,
            'shortfall': None if len(picks) == 3 else ('Only found ' + (f'{len(picks)} song' + ('s' if len(picks) != 1 else '') if picks else 'nothing') + ' in this key and tempo' + (' among these artists’ most-played songs. Try adding another artist, with “Key and tempo” set to “Can be adjusted”, or connect Claude Code or Codex.' if request.get('artists') else '. Try with “Key and tempo” set to “Can be adjusted”, or connect Claude Code or Codex for a wider search.')),
            'test_first': None, 'verification': 'Key and BPM from the ReccoBeats catalog (Spotify’s values). Chosen by key and tempo only, without listening to the vocals.'}


def song_pool(backend, request, arguments):
    """The songs picks must come from, with catalog key and BPM, or None when the search is open.

    Named artists bring their most-played songs, plus their songs in the producer's playlists when that option is on;
    otherwise the playlists alone."""
    def artists_of(song):
        return song.get('artists') or [name.strip() for name in (song.get('artist') or '').split(', ') if name.strip()]

    library = [{'id': song.get('id'), 'name': song.get('name') or '', 'artists': artists_of(song)} for song in request.get('library') or []]
    if request.get('artists'):
        names = {backend.simplified(artist['name']) for artist in request['artists']}
        songs = [{'id': track.get('id'), 'name': track.get('name') or '', 'artists': track.get('artists') or [artist['name']]} for artist in request['artists'] for track in artist.get('tracks') or []]
        songs += [song for song in library if names & {backend.simplified(name) for name in song['artists']}]
    elif request.get('library'):
        songs = library
    else:
        return None
    unique = list({song['id'] or song['name']: song for song in songs if song['name']}.values())
    features = backend.audio_features([song['id'] for song in unique if song['id']], arguments.cancel)
    return [{**song, **{name: features[song['id']][name] for name in ('key', 'bpm') if song['id'] in features}} for song in unique]


def run(backend, arguments):
    request = json.loads(Path(arguments.request).read_text())
    folder = Path(arguments.request).parent
    engine = request.get('engine') or 'crate'
    progress = Progress(backend.emit, request.get('lookups') or None, engine == 'claude')
    images = [image for image in request['beat'].get('images') or [] if request.get('study') and Path(image).is_file()]
    # The tool only reads inside its working folder, so the pictures are copied into it.
    local = []
    for image in images:
        target = folder / Path(image).name
        shutil.copyfile(image, target)
        local.append(target.name)

    def cancelled():
        backend.cancelled(arguments.cancel)

    started = time.time()
    request['pool'] = song_pool(backend, request, arguments)
    if engine == 'crate':
        answer = crate_only(backend, request, arguments, progress)
    else:
        path = find(engine)
        if not path:
            raise RuntimeError(f'{"Claude Code" if engine == "claude" else "Codex"} isn’t installed anymore. Choose Change… under “Ideas by”.')
        text = prompt(request, local, backend.key_name)
        (folder / 'prompt.txt').write_text(text)
        answer = (run_claude if engine == 'claude' else run_codex)(path, text, str(folder), [str(folder / name) for name in local], progress, cancelled)
    picks = [pick for pick in answer.get('picks') or [] if pick.get('artist') and pick.get('song')][:3]
    # Runners-up that repeat a pick or an earlier suggestion would only waste a row.
    seen = {backend.simplified(f"{pick['artist']} — {pick['song']}") for pick in picks} | {backend.simplified(item) for item in request.get('exclude') or []}
    top = len(picks)
    for song in answer.get('more') or []:
        name = backend.simplified(f"{song.get('artist')} — {song.get('song')}")
        if song.get('artist') and song.get('song') and name not in seen and len(picks) < top + MORE_LIMIT:
            seen.add(name)
            picks.append(song)
    progress.to(3)
    beat = request['beat']
    cancelled()
    progress.to(4)
    # The catalog slows down after a dozen or so songs, so it runs alongside YouTube, top picks first, with a limit on the rest.
    deadline = time.time() + 12
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        checks = [pool.submit(finish_pick, backend, pick, beat.get('key'), beat.get('bpm'), engine != 'crate', None if index < top else deadline) for index, pick in enumerate(picks)]
        picks = youtube(backend, picks, arguments.cancel)
        for check in checks:
            check.result()
    cancelled()
    # The catalog may have filled in a key, so the order is settled here: a vocal that needs a pitch change goes after those that don't.
    best, more = (sorted(songs, key=lambda pick: bool(pick.get('semitones'))) for songs in (picks[:top], picks[top:]))
    if best and best[0] is not picks[0]:
        answer['test_first'] = None  # It was written for the song that led before.
    answer['picks'], answer['more'] = best, more
    backend.emit('recommendations', engine=engine, answer=answer, seconds=round(time.time() - started))
