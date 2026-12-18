import argparse
import concurrent.futures
import contextlib
import csv
import fcntl
import hashlib
import importlib.metadata
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zipfile
from collections import Counter
from pathlib import Path

import essentia
import essentia.standard as algorithms
import numpy as np
from mutagen import File
from mutagen.aiff import AIFF
from mutagen.flac import FLAC
from mutagen.id3 import TBPM, TKEY, TXXX, TPE1, TIT2
from mutagen.mp3 import MP3
from mutagen.mp4 import MP4, MP4FreeForm
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE

import listen
import recommend
import vocals


EXTENSIONS = {'.mp3', '.m4a', '.mp4', '.wav', '.wave', '.flac', '.aif', '.aiff', '.ogg', '.opus'}
ID3_CONTAINERS = (MP3, WAVE, AIFF)
VORBIS_CONTAINERS = (FLAC, OggVorbis, OggOpus)
SUPPORT = Path(os.environ.get('CRATE_SUPPORT', str(Path.home() / 'Library/Application Support/Crate')))
BACKUPS = Path(os.environ.get('CRATE_BACKUPS', str(Path.home() / 'Music/Crate Backups')))
DOWNLOADER = SUPPORT / 'yt-dlp'
DOWNLOADER_RELEASE = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/'
CATALOG = 'https://api.reccobeats.com/v1/'
SPOTIFY_FEATURES = SUPPORT / 'spotify-features.json'
PITCHES = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']
NOT_A_SONG = re.compile(r'type beat|\bbeat\b|instrumental|\bprod\b|karaoke|remix|slowed|sped up|reverb|nightcore|\bloops?\b|\bsamples?\b|\bstems?\b|acapella|a cappella|\bvocals?\b|\bfree\b|\bdemo\b', re.I)
TITLE_NOISE = re.compile(r'\s*[(\[](?:official\s+)?(?:music\s+|lyric\s+|hd\s+|4k\s+)?(?:video|audio|visuali[sz]er|lyrics?|hd|4k|hq|(?:4k|hd) remaster(?:ed)?)(?:\s+video)?[)\]]', re.I)
SUFFIX = re.compile(r'\s*\[(?:~?[A-G][#b]?m?|Unknown key|No key)\s*-\s*(?:~?\d+(?:\.\d+)?|Unknown)\s*BPM\]$', re.I)
PREFIX = re.compile(r'^\d{2,3}(?:\.\d+)?\s+[A-G][#b]?m?\s+-\s+', re.I)
# UVR names its output “1_<input name>_(Vocals)”, so a downloaded “140 Abm - Artist - Song” comes back with its key/BPM label behind an index.
LABELS = re.compile(r'^(?:\d{1,3}_)?(?:\d{2,3}(?:\.\d+)?\s+[A-G][#b]?m?\s+-\s+)+', re.I)
MINOR_KEYS = ['Abm', 'Ebm', 'Bbm', 'Fm', 'Cm', 'Gm', 'Dm', 'Am', 'Em', 'Bm', 'F#m', 'C#m']
MAJOR_KEYS = ['B', 'F#', 'C#', 'Ab', 'Eb', 'Bb', 'F', 'C', 'G', 'D', 'A', 'E']
ENHARMONIC = {'Db': 'C#', 'D#': 'Eb', 'Gb': 'F#', 'G#': 'Ab', 'A#': 'Bb', 'Cb': 'B', 'E#': 'F'}
essentia.log.infoActive = False
essentia.log.warningActive = False


class Cancelled(Exception):
    pass


def emit(kind, **values):
    print(json.dumps({'event': kind, **values}, ensure_ascii=False), flush=True)


def save_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.tmp')
    temporary.write_text(json.dumps(value, indent=2, ensure_ascii=False))
    temporary.replace(path)


def checksum(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def tool(name):
    bundled = Path(__file__).resolve().parent / 'tools' / name
    # Apps opened from Finder get a minimal PATH; check Homebrew too, since a cloned app omits Deno (too big for GitHub).
    candidate = str(bundled) if bundled.exists() else shutil.which(name, path=os.pathsep.join([os.environ.get('PATH', ''), '/opt/homebrew/bin', '/usr/local/bin']))
    if not candidate:
        raise RuntimeError(f'{name} is missing. Reinstall the app or install FFmpeg for the script.')
    return candidate


def command(arguments):
    completed = subprocess.run(arguments, capture_output=True, timeout=240)
    if completed.returncode:
        message = completed.stderr.decode(errors='replace').strip()
        raise RuntimeError(message[-1600:] or 'Audio tool failed')
    return completed.stdout


def audio_checksum(path):
    return command([tool('ffmpeg'), '-v', 'error', '-i', str(path), '-map', '0:a:0', '-c:a', 'copy', '-f', 'hash', '-hash', 'sha256', '-']).decode().strip()


def decode(path, start, duration):
    raw = command([tool('ffmpeg'), '-v', 'error', '-ss', str(start), '-i', str(path), '-t', str(duration), '-f', 'f32le', '-ac', '1', '-ar', '44100', '-'])
    return np.frombuffer(raw, dtype=np.float32).copy()


def key_name(value):
    value = str(value or '').strip().replace('♯', '#').replace('♭', 'b')
    value = re.sub(r'^([a-g])[ _-]?(sharp|flat)', lambda match: match[1] + ('#' if match[2].lower() == 'sharp' else 'b'), value, flags=re.I)
    camelot = re.fullmatch(r'(1[0-2]|[1-9])([AB])', value, re.I)
    if camelot:
        return (MINOR_KEYS if camelot[2].upper() == 'A' else MAJOR_KEYS)[int(camelot[1]) - 1]
    match = re.fullmatch(r'([a-g])([#b]?)\s*(minor|min|major|maj|m)?', value, re.I)
    if not match:
        return None
    note = match[1].upper() + match[2].lower()
    return ENHARMONIC.get(note, note) + ('m' if (match[3] or '').lower() in {'minor', 'min', 'm'} else '')


def numeric_bpm(value):
    try:
        result = float(str(value))
        return result if math.isfinite(result) and 10 <= result <= 400 else None
    except (TypeError, ValueError):
        return None


def strip_labels(name):
    """Removes every key/BPM label Crate or UVR left on a name, however many times it was relabeled."""
    previous = None
    while previous != name:
        previous = name
        name = LABELS.sub('', SUFFIX.sub('', name)).rstrip()
    return name


def base_name(path):
    return strip_labels(Path(path).stem)


def labels(path):
    name = Path(path).stem
    bpm = None
    key = None
    generated = re.search(r'\[(~?[A-G][#b]?m?|Unknown key|No key)\s*-\s*(~?\d+(?:\.\d+)?|Unknown)\s*BPM\]$', name, re.I)
    if generated:
        key = key_name(generated[1].lstrip('~'))
        bpm = numeric_bpm(generated[2].lstrip('~'))
    prefixed = re.match(r'^(?:\d{1,3}_)?(\d{2,3}(?:\.\d+)?)\s+([A-G][#b]?m?)\s+-\s+', name, re.I)
    if prefixed:
        bpm, key = numeric_bpm(prefixed[1]), key_name(prefixed[2])
    bpm_match = re.search(r'(\d{2,3}(?:\.\d+)?)\s*bpm\b|\bBPM\s*(\d{2,3}(?:\.\d+)?)', name, re.I)
    if bpm_match:
        bpm = numeric_bpm(bpm_match[1] or bpm_match[2])
    # Producers often spell accidentals out, as in “dsharpmin” or “B flat major”; only before a mode word, so “a flat earth” is left alone.
    spelled = re.sub(r'(?<![A-Za-z])([A-Ga-g])[ _-]?(sharp|flat)(?=[ _-]*(?:minor|min|major|maj|m)(?![A-Za-z]))', lambda match: match[1] + ('#' if match[2].lower() == 'sharp' else 'b'), name, flags=re.I)
    key_match = re.search(r'(?<![A-Za-z])([A-Ga-g][#b]?)[ _-]*(minor|min|major|maj|m)(?![A-Za-z])', spelled)
    if key_match:
        key = key_name(key_match[1] + key_match[2])
        # A bare number right beside a key label, as in “140 dsharpmin”, is the tempo.
        beside = re.search(r'(?<![\d.])(\d{2,3})[ _-]+$', spelled[:key_match.start()]) or re.match(r'[ _-]+(\d{2,3})(?![\d.])', spelled[key_match.end():])
        if bpm is None and beside and 50 <= int(beside[1]) <= 220:
            bpm = numeric_bpm(beside[1])
    named_key = re.search(r'bpm-([A-G][#b]?m?)-', name, re.I)
    if named_key:
        key = key_name(named_key[1])
    sample = re.search(r'(?:Piano|Flute|Pad-Synth)-(\d{2,3})-([A-G][#b]?m?)-', name, re.I)
    songstarter = re.search(r'_(\d{2,3})_songstarter', name, re.I)
    camelot = re.match(r'(1[0-2]|[1-9])([AB])[ _-]+(\d{2,3})[ _-]+', name, re.I)
    trailing = re.search(r'-(\d{2,3})-([A-G][#b]?m?)$', name, re.I)
    if sample or trailing:
        match = sample or trailing
        bpm, key = numeric_bpm(match[1]), key_name(match[2])
    if songstarter:
        bpm = numeric_bpm(songstarter[1])
    if camelot:
        bpm, key = numeric_bpm(camelot[3]), key_name(camelot[1] + camelot[2])
    return bpm, key


def normalize(path):
    name = unicodedata.normalize('NFKD', base_name(path))
    name = re.sub(r'\s*\(Version \d+\)$', '', name, flags=re.I)
    name = ''.join(character for character in name if not unicodedata.combining(character))
    name = re.sub(r'^(?:1_)+', '', name)
    name = re.sub(r'^\d{1,2}[AB][ _-]+\d{2,3}[ _-]+', '', name, flags=re.I)
    name = re.sub(r'_mel_band_roformer.*$', '', name, flags=re.I)
    name = re.sub(r'\[\d{4}-\d{2}-\d{2}[^\]]*\]', '', name)
    name = re.sub(r'[_ ]no[_ ]drums.*$', '', name, flags=re.I)
    name = re.sub(r'[_ ]original$', '', name, flags=re.I)
    name = re.sub(r'[_ ]Instrumental(?=[_ ]|$)', '', name, flags=re.I)
    name = re.sub(r'\([^)]*(?:vocals|acapella|instrumental|official video|audio|visualizer)[^)]*\)', '', name, flags=re.I)
    name = re.sub(r'[_ -]+(?:acapella.*|dry lead vocals only.*)$', '', name, flags=re.I)
    name = re.sub(r'\d{2,3}(?:\.\d+)?\s*bpm', '', name, flags=re.I)
    name = re.sub(r'-\d{2,3}-[A-G][#b]?m?$', '', name)
    return ''.join(character for character in name.casefold() if character.isalnum())


def inspect(path):
    media = File(path)
    if not isinstance(media, (MP4, *ID3_CONTAINERS, *VORBIS_CONTAINERS)):
        raise RuntimeError('Unsupported audio container; file left unchanged')
    tags = media.tags or {}
    warnings = []
    prior_analysis = ''
    if isinstance(media, MP4):
        precise = (tags.get('----:com.apple.iTunes:BPM') or [b''])[0]
        bpm = numeric_bpm(bytes(precise).decode(errors='replace')) or numeric_bpm((tags.get('tmpo') or [None])[0])
        key = key_name(bytes((tags.get('----:com.apple.iTunes:initialkey') or [b''])[0]).decode(errors='replace'))
        prior_analysis = bytes((tags.get('----:com.apple.iTunes:Audio Analysis') or [b''])[0]).decode(errors='replace')
    elif isinstance(media, ID3_CONTAINERS):
        bpm = numeric_bpm(tags.get('TBPM'))
        key = key_name(tags.get('TKEY'))
        prior_analysis = str(tags.get('TXXX:Audio Analysis', ''))
    else:
        bpm = numeric_bpm((tags.get('bpm') or tags.get('tempo') or [None])[0])
        key = key_name((tags.get('initialkey') or tags.get('key') or [None])[0])
        prior_analysis = (tags.get('audio_analysis') or [''])[0]
    if prior_analysis:
        try:
            previous = json.loads(prior_analysis)
            review = previous.get('warnings', previous.get('review', []))
            if isinstance(review, str):
                review = [] if review.startswith('No algorithm') else [review]
            warnings.extend(review)
        except (ValueError, TypeError):
            warnings.append('Existing analysis information is not machine-readable')
    duration = float(media.info.length)
    if duration <= 0:
        raw = command([tool('ffprobe'), '-v', 'error', '-show_entries', 'format=duration', '-of', 'json', str(path)])
        duration = float(json.loads(raw)['format']['duration'])
    if isinstance(media, MP4):
        artist = str((tags.get('\xa9ART') or [''])[0])
        title = str((tags.get('\xa9nam') or [''])[0])
    elif isinstance(media, ID3_CONTAINERS):
        artist, title = str(tags.get('TPE1', '')), str(tags.get('TIT2', ''))
    else:
        artist = str((tags.get('artist') or [''])[0])
        title = str((tags.get('title') or [''])[0])
    return {'container': type(media).__name__, 'duration': duration, 'existing_bpm': bpm, 'existing_key': key, 'existing_artist': artist, 'existing_title': title, 'warnings': warnings}


def excluded(path):
    return any(part.startswith('.') or 'backup' in part.lower() or part in {'_organization_report', 'Crate Backups'} for part in path.parts)


def discover(paths):
    found = {}
    roots = {}
    for requested in paths:
        path = Path(requested).expanduser().absolute()
        if path.is_symlink():
            continue
        candidates = path.rglob('*') if path.is_dir() else [path]
        for candidate in candidates:
            if candidate.suffix.lower() not in EXTENSIONS or not candidate.is_file() or candidate.is_symlink():
                continue
            relative = candidate.relative_to(path) if path.is_dir() else Path(candidate.name)
            if excluded(relative):
                continue
            resolved = candidate.resolve()
            found[str(resolved)] = resolved
            roots[str(resolved)] = str(path.resolve() if path.is_dir() else path.parent.resolve())
    return [(path, roots[name]) for name, path in sorted(found.items())]


def classify(record):
    name = record['base_name']
    percussion = bool(re.search(r'_(?:hi-hats|snare_drum|ride|crash|toms|all_drums|kick_drum|drums)$', name, re.I)) and not name.lower().endswith('_no_drums')
    effect = bool(re.search(r'sound effect|free sound|phone dial|telephone ring|one[ _-]shot.*(?:kick|snare|hat)', name, re.I))
    vocal = bool(re.search(r'\(Vocals\)|acapella|dry lead vocals|_vocals$', name, re.I))
    sample = bool(re.search(r'clearance required|songstarter|looperman|^(?:1_)?(?:Piano|Flute|Pad-Synth)-', name, re.I))
    stem_set = next((part for part in Path(record['source']).parts[:-1] if part.lower().endswith('_stems')), None)
    category = f'Stems/{stem_set}' if stem_set else 'Samples/Sound Effects' if effect else 'Samples/Vocals' if sample and vocal else 'Vocals' if vocal else 'Samples' if sample else 'Songs'
    return {'percussion': percussion, 'effect': effect, 'vocal': vocal, 'sample': sample, 'category': category, 'stem_set': stem_set}


def detect_key(audio):
    # bgate over the whole track scored best on a labeled test set (producer-labeled beats, songs, and loops);
    # voting across profiles, including temperley, was worse than bgate alone.
    note, scale, strength = algorithms.KeyExtractor(profileType='bgate', hpcpSize=36)(audio)
    return key_name(note + ('m' if scale == 'minor' else '')), float(strength)


def loop_tempo(bpm, duration):
    """Snaps a short loop's tempo to the one its length implies, since loops are cut to whole bars."""
    if duration >= 60:
        return bpm
    candidates = [240 * bars / duration * multiple for bars in (1, 2, 4, 8, 16, 32) for multiple in (0.5, 1, 2)]
    nearest = min(candidates, key=lambda candidate: abs(math.log(candidate / bpm)))
    return nearest if abs(math.log(nearest / bpm)) < 0.04 else bpm


def fold_tempo(bpm, minimum):
    """Halves or doubles into [minimum, 2 × minimum), the way DJ software settles half/double-time ambiguity."""
    while bpm < minimum:
        bpm *= 2
    while bpm >= minimum * 2:
        bpm /= 2
    return bpm


BEAT_MODEL = Path(__file__).resolve().parent / 'models'
beat_session = None


def track_beats(audio):
    """Beat times in seconds from Beat This! (CPJKU, MIT), run through ONNX Runtime on 22.05 kHz audio."""
    global beat_session
    if beat_session is None:
        import onnxruntime
        options = onnxruntime.SessionOptions()
        options.intra_op_num_threads = 2
        options.log_severity_level = 3
        beat_session = onnxruntime.InferenceSession(str(BEAT_MODEL / 'beat_this.onnx'), options, providers=['CPUExecutionProvider']), np.load(BEAT_MODEL / 'beat_this_mel.npy')
    session, mel = beat_session
    n_fft, hop, chunk, border = 1024, 441, 1500, 6
    padded = np.pad(audio, n_fft // 2, mode='reflect')
    frames = np.lib.stride_tricks.sliding_window_view(padded, n_fft)[::hop]
    window = np.hanning(n_fft + 1)[:-1].astype(np.float32)
    spectrogram = np.log1p(1000 * (np.abs(np.fft.rfft(frames * window, axis=1)) / np.sqrt(n_fft)) @ mel).astype(np.float32)
    # The model sees 30 s chunks; overlapping borders are discarded and earlier chunks win, as in beat_this.inference.
    starts = np.arange(-border, len(spectrogram) - border, chunk - 2 * border)
    if len(spectrogram) > chunk - 2 * border:
        starts[-1] = len(spectrogram) - (chunk - border)
    logits = np.full(len(spectrogram), -1000.0, dtype=np.float32)
    for start in reversed(starts):
        piece = spectrogram[max(start, 0):min(start + chunk, len(spectrogram))]
        piece = np.pad(piece, ((max(0, -start), max(0, min(border, start + chunk - len(spectrogram)))), (0, 0)))
        prediction = session.run(None, {'spect': piece[None]})[0][0][border:-border]
        logits[start + border:start + border + len(prediction)] = prediction
    peaks = np.nonzero((logits == np.lib.stride_tricks.sliding_window_view(np.pad(logits, 3, constant_values=-np.inf), 7).max(axis=1)) & (logits > 0))[0]
    groups = np.split(peaks, np.nonzero(np.diff(peaks) > 1)[0] + 1) if len(peaks) else []
    return np.array([group.mean() for group in groups]) / 50


# Below this, beats drift too much (live drums, tape, speech) for one exact tempo to mean anything.
STEADY = 0.5


def exact_tempo(bpm):
    """Two decimals, or the whole number when it is within measuring error: 142.38 stays, 139.99 is 140."""
    return float(round(bpm)) if abs(bpm - round(bpm)) <= 0.05 else round(bpm, 2)


def beat_tempo(audio):
    """Tempo from tracked beats, and how steadily they keep to it (0 to 1), or None.

    The typical spacing gives a first value. The exact one is the grid that lines up with the most beats over the whole
    song, which came within 0.03 BPM on 33 labeled beats and isn't thrown off by gaps or doubled beats."""
    beats = track_beats(algorithms.Resample(inputSampleRate=44100, outputSampleRate=22050)(audio))
    intervals = np.diff(beats)
    if len(intervals) < 8:
        return None
    median = np.median(intervals)
    steady = intervals[(intervals > median * 0.8) & (intervals < median * 1.2)]
    if len(steady) < 8:
        return None
    periods = steady.mean() * np.linspace(0.97, 1.03, 12001)
    fits = np.array([abs(np.exp(2j * np.pi * beats / period).mean()) for period in periods])
    best = int(fits.argmax())
    return float(60 / (periods[best] if fits[best] >= STEADY else steady.mean())), float(fits[best])


def detect_tempo(audio, duration, minimum):
    detected, ticks, confidence, estimates, intervals = algorithms.RhythmExtractor2013(method='multifeature')(audio)
    tracked = steady = None
    if duration >= 60:
        # Beat This! scored 76% exact on labeled songs against 61% for Essentia; Essentia stays for loops, where it is slightly better.
        try:
            tracked, steady = beat_tempo(audio) or (None, None)
        except Exception as error:
            print(f'Beat tracker unavailable: {error}', file=sys.stderr, flush=True)
    if tracked:
        # An upload can be slightly faster or slower than the release, so a steady tempo keeps its decimals.
        bpm = fold_tempo(exact_tempo(tracked), minimum) if steady >= STEADY else float(round(fold_tempo(tracked, minimum)))
        alternate = float(detected)
    else:
        if detected <= 0:
            return None, ['No dependable beat detected'], {}
        bpm = fold_tempo(loop_tempo(float(detected), duration), minimum)
        bpm = float(round(bpm)) if abs(bpm - round(bpm)) < 0.3 else round(bpm, 1)
        alternate = float(algorithms.PercivalBpmEstimator(sampleRate=22050)(audio[::2].copy()))
    warnings = []
    if alternate > 0 and min(abs(math.log(alternate * multiple / bpm)) for multiple in (0.5, 1, 2)) > 0.045:
        warnings.append('Tempo algorithms disagree')
    if tracked and steady < STEADY:
        warnings.append('Tempo drifts, so the BPM is an average')
    if not tracked and confidence < 1.2:
        warnings.append('Low beat-tracking confidence')
    return bpm, warnings, {'rhythm_bpm': float(detected), 'rhythm_confidence': float(confidence), 'alternate_bpm': alternate, 'tracked_bpm': tracked, 'tempo_steadiness': steady}


def analyze(record, force, tempo_minimum=85):
    result = dict(record)
    result['warnings'] = [] if force else list(record['warnings'])
    supplied_bpm = None if force else record['existing_bpm'] or record['filename_bpm']
    supplied_key = None if force else record['existing_key'] or record['filename_key']
    result.update(bpm=supplied_bpm, key=supplied_key, bpm_source='existing tag' if record['existing_bpm'] and not force else 'filename' if supplied_bpm else 'audio estimate', key_source='existing tag' if record['existing_key'] and not force else 'filename' if supplied_key else 'audio estimate')
    if record['effect']:
        result.update(bpm=None, key=None, bpm_source='not applicable', key_source='not applicable')
        result['warnings'] = ['Sound effect: key and tempo are not assigned']
        return result
    if record['percussion']:
        result.update(key=None, key_source='not applicable: unpitched percussion')
    need_key = not result['key'] and not record['percussion']
    need_bpm = not result['bpm']
    if need_key or need_bpm:
        audio = decode(record['source'], 0, min(record['duration'], 480))
        if len(audio) < 44100 or np.max(np.abs(audio)) < 1e-5:
            result['warnings'] = sorted(set([*result['warnings'], 'Audio is silent or too short to analyze']))
            return result
        if need_key:
            result['key'], strength = detect_key(audio)
            result['key_strength'] = strength
            if strength < 0.6:
                result['warnings'].append('Low key-detection strength')
            if record['duration'] > 165:
                half = len(audio) // 2
                if detect_key(audio[:half])[0] != detect_key(audio[half:])[0]:
                    result['warnings'].append('Different sections suggest different keys')
            if record['vocal']:
                result['warnings'].append('Isolated vocal without matching mix: key is unreliable')
        if need_bpm:
            result['bpm'], warnings, details = detect_tempo(audio, record['duration'], tempo_minimum)
            result['warnings'].extend(warnings)
            result.update(details)
            if record['duration'] < 12:
                result['warnings'].append('Short clip: tempo is unreliable')
    result['warnings'] = sorted(set(result['warnings']))
    return result


def measure_download(record, tempo_minimum):
    """Key and BPM of a downloaded file. The BPM comes from its own audio, since an upload can run at another speed than
    the title or any website says. A BPM in the title only settles half or double time, or stands in when the audio
    can't give a dependable tempo."""
    titled = record['filename_bpm']
    record = analyze({**record, 'existing_bpm': None, 'filename_bpm': None}, False, tempo_minimum)
    if not titled or record['effect']:
        return record
    measured = record.get('bpm')
    octave = min((measured * multiple for multiple in (0.5, 1, 2)), key=lambda value: abs(math.log(value / titled))) if measured else None
    if octave and abs(math.log(octave / titled)) < 0.06:
        record['bpm'] = round(octave, 2)
    elif not measured or record['duration'] < 60:
        record.update(bpm=titled, bpm_source='video title')
    else:
        record['warnings'] = sorted(set([*record['warnings'], f'The title says {titled:g} BPM but the audio measures {measured:g}']))
    return record


# Raise this whenever key or tempo detection changes, so songs measured the old way are listened to again.
MEASURING = 1


def remembered_measurement(video, record, tempo_minimum, on_scan):
    """measure_download, run once per online video: downloading the same one again reuses what its audio measured.
    Only Crate's own measurements are kept, never key or BPM a website or the AI reported."""
    source = {'method': MEASURING, 'tempo_minimum': tempo_minimum, **{name: record[name] for name in ('base_name', 'filename_bpm', 'filename_key', 'existing_key')}}
    memory = None
    if video.get('id') and video.get('extractor_key'):
        memory = SUPPORT / 'Measured' / (re.sub(r'[^\w-]', '_', f"{video['extractor_key']}-{video['id']}")[:150] + '.json')
        try:
            saved = json.loads(memory.read_text())
            # MP3 and MP4 copies differ by a few hundredths of a second; more means the video itself was changed.
            if saved['source'] == source and abs(saved['duration'] - record['duration']) < 0.5:
                return {**record, **saved['measured']}
        except (OSError, ValueError, KeyError, TypeError):
            pass
    on_scan()
    result = measure_download(record, tempo_minimum)
    if memory:
        try:
            save_json(memory, {'source': source, 'duration': record['duration'], 'measured': {name: value for name, value in result.items() if name not in record or record[name] != value}})
        except (OSError, TypeError, ValueError) as error:
            print(f'Could not remember the measurement: {error}', file=sys.stderr, flush=True)
    return result


def safe_component(value):
    return re.sub(r'\s+', ' ', re.sub(r'[/\x00-\x1f:]', ' - ', str(value))).strip(' .')


def track_identity(record):
    name = re.sub(r'^(?:1_)+', '', record['base_name'])
    name = re.sub(r'^(?:1[0-2]|[1-9])[AB][ _-]+\d{2,3}[ _-]+(?:1_)?', '', name, flags=re.I)
    name = re.sub(r'_-(?=_)', ' - ', name).replace('_', ' ')
    name = re.sub(r'[_ ]*\(Vocals\)$|[_ ]vocals$', '', name, flags=re.I)
    artist, separator, title = re.sub(r'(?<=\S)-\s+', ' - ', name).partition(' - ')
    tagged_artist = record.get('existing_artist', '').strip()
    video_title = bool(TITLE_NOISE.search(record.get('existing_title', '')))
    tagged_title = strip_labels(TITLE_NOISE.sub('', record.get('existing_title', '')).strip())
    # yt-dlp tags a video's channel as artist and its whole title, “Artist - Song (Official Video)”, as title.
    # When the title is a video's, or starts with the artist the filename or tag names, the title's own artist wins over the channel.
    named, _, song = tagged_title.partition(' - ')
    if song and (video_title or named.casefold() in {artist.strip().casefold() if separator else '', tagged_artist.casefold()}):
        tagged_artist, tagged_title = named, song
    artist = tagged_artist or (artist if separator else 'Unknown Artist')
    title = tagged_title or (title if separator else name)
    title = re.sub(r'\s*\((?:Vocals|Instrumental|Version \d+)\)', '', title, flags=re.I)
    return safe_component(artist), safe_component(title)


def musical_prefix(record):
    return ' '.join(part for part in [f"{float(record['bpm']):.2f}".rstrip('0').rstrip('.') if record.get('bpm') else '', record.get('key') or ''] if part)


def needs_name(record):
    return record.get('grouped') and any(not safe_component(record.get(field, '')) or field == 'artist' and safe_component(record.get(field, '')).casefold() == 'unknown artist' for field in ['artist', 'title'])


def group_folder(record):
    prefix = musical_prefix(record)
    name = f"{record['artist']} - {record['title']}"
    return f'{prefix} - {name}' if prefix else name


def track_title(record):
    title = record['title']
    if record.get('track_variant'):
        title += ' (Instrumental)'
    if record['vocal']:
        title += ' (Vocals)'
    if record.get('version', 1) > 1:
        title += f" (Version {record['version']})"
    return title


def prepare_groups(records, request):
    by_id = {record['id']: record for record in records}
    for record in records:
        if request.get('output_directory'):
            record['output_root'] = str(Path(request['output_directory']).expanduser().resolve())
        selected_root = Path(record['root'])
        relative_parts = Path(record['source']).relative_to(selected_root).parts[:-1]
        sample_folder = selected_root.name == 'Samples' or 'Samples' in relative_parts or selected_root.parent.name == 'Samples' and selected_root.name in {'Source Recordings', 'Loops', 'Sound Effects', 'Vocals'}
        if record['sample'] or record['effect'] or record['stem_set'] or record['category'].startswith('Samples') or sample_folder:
            continue
        leader = record
        visited = set()
        while leader.get('inherit_from') in by_id and leader['id'] not in visited:
            visited.add(leader['id'])
            leader = by_id[leader['inherit_from']]
        artist, title = track_identity(leader)
        source_parent = Path(leader['source']).parent
        root = Path(leader['root'])
        if request.get('output_directory'):
            root = Path(request['output_directory']).expanduser().resolve()
        elif PREFIX.match(source_parent.name):
            root = source_parent.parent
        elif source_parent.name in {'Songs', 'Vocals'}:
            root = source_parent.parent / 'Songs'
        elif root != source_parent:
            root = root / 'Songs'
        variant = bool(re.search(r'instrumental|no[_ ]drums', record['base_name'], re.I))
        record.update(grouped=True, group_id=leader['id'], group_root=str(root), artist=artist, title=title, track_variant=variant, key=leader['key'], bpm=leader['bpm'])
        if not leader.get('existing_artist') or not leader.get('existing_title'):
            record['warnings'] = sorted(set([*record['warnings'], 'Artist/title parsed from filename: verify artist and song order']))
        if record['id'] != leader['id']:
            record['key_source'] = 'matching mix: ' + Path(leader['source']).name
            record['bpm_source'] = 'matching mix: ' + Path(leader['source']).name
        if artist == 'Unknown Artist':
            record['warnings'] = sorted(set([*record['warnings'], 'Artist is missing: edit Artist before applying']))
        if record['vocal'] and leader['id'] == record['id']:
            record['warnings'] = sorted(set([*record['warnings'], 'No matching original mix was selected']))
    occupied = set()
    for record in sorted(records, key=lambda item: (not bool(re.search(r'\(Version \d+\)$', item['base_name'])), item['source'])):
        if not record.get('grouped'):
            continue
        existing_version = re.search(r'\(Version (\d+)\)$', record['base_name'])
        record['version'] = int(existing_version[1]) if existing_version else 1
        while str(destination(record, False)).casefold() in occupied:
            record['version'] += 1
        occupied.add(str(destination(record, False)).casefold())
        if record['version'] > 1:
            record['warnings'] = sorted(set([*record['warnings'], 'Multiple versions: a numbered filename preserves every file']))


def proposed_name(record):
    if record.get('grouped'):
        return f"{safe_component(record['artist'])} - {safe_component(track_title(record))}{Path(record['source']).suffix}"
    if record['effect'] or not record.get('key') and not record.get('bpm'):
        return Path(record['source']).name
    parts = []
    if record.get('bpm'):
        parts.append(f"{float(record['bpm']):.2f}".rstrip('0').rstrip('.'))
    if record.get('key'):
        parts.append(record['key'])
    return f"{' '.join(parts)} - {record['base_name']}{Path(record['source']).suffix}"


def destination(record, organize):
    if record.get('grouped'):
        return Path(record['group_root']) / safe_component(group_folder(record)) / proposed_name(record)
    parent = Path(record['source']).parent
    if record.get('output_root'):
        root = Path(record['root'])
        relative = parent.relative_to(root)
        if root.name in {'Samples', 'Stems'}:
            relative = Path(root.name) / relative
        parent = Path(record['output_root']) / relative
    if organize:
        root = Path(record['root'])
        if root.name in {'Songs', 'Vocals', 'Samples', 'Stems'}:
            root = root.parent
        if record['stem_set']:
            root_parts = root.parts
            stem_index = next((index for index, part in enumerate(root_parts) if part == record['stem_set']), None)
            if stem_index is not None:
                root = Path(*root_parts[:stem_index])
            if root.name == 'Stems':
                root = root.parent
        parent = Path(record.get('output_root') or root) / record['category']
    return parent / proposed_name(record)


def cancelled(path):
    if Path(path).exists():
        raise Cancelled('Cancelled; no uncommitted changes were applied')


def same_file(first, second):
    try:
        return os.path.samefile(first, second)
    except OSError:
        return False


def free_path(target):
    """target, or “name (2)” and onward if something else is already there."""
    candidate, number = Path(target), 2
    while candidate.exists():
        candidate = Path(target).with_name(f'{Path(target).stem} ({number}){Path(target).suffix}')
        number += 1
    return candidate


def file_song(files, artist, title, key, bpm, root, provenance):
    """Moves a song and its acapella into “<BPM key> - Artist - Title/” under root, tagging each, and
    removes the song folder they came from once it is empty. files: [(path, is_vocals)]. Returns the new paths."""
    root = Path(root).expanduser().resolve()
    placed = []
    for path, vocal in files:
        path = Path(path)
        record = {'source': str(path), 'grouped': True, 'group_root': str(root), 'artist': safe_component(artist), 'title': safe_component(title), 'key': key, 'bpm': bpm, 'vocal': vocal, 'track_variant': False, 'version': 1, 'warnings': [], 'bpm_source': 'audio estimate', 'key_source': 'audio estimate', **provenance}
        target = destination(record, False)
        while target.exists() and not same_file(target, path) or str(target).casefold() in {str(other).casefold() for other in placed}:
            record['version'] += 1
            target = destination(record, False)
        write_tags(path, record)
        target.parent.mkdir(parents=True, exist_ok=True)
        if str(target) != str(path):
            if same_file(target, path):
                os.rename(path, target)
            else:
                shutil.move(path, target)
        placed.append(target)
    for path, _ in files:
        parent = Path(path).parent
        # Only a song folder Crate named, never the folder the user keeps songs in.
        if parent != root and PREFIX.match(parent.name) and all(placed_path.parent != parent for placed_path in placed):
            (parent / '.DS_Store').unlink(missing_ok=True)
            try:
                parent.rmdir()
            except OSError:
                pass
    return placed


@contextlib.contextmanager
def one_at_a_time(cancel):
    """Makes one acapella at a time across downloads, so two don't fight over the graphics chip."""
    SUPPORT.mkdir(parents=True, exist_ok=True)
    with (SUPPORT / 'acapella.lock').open('w') as lock:
        waiting = False
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if not waiting:
                    emit('download_progress', phase='Waiting for the other acapella to finish', fraction=None, step='acapella')
                    waiting = True
                cancelled(cancel)
                time.sleep(0.5)
        try:
            yield
        finally:
            fcntl.flock(lock, fcntl.LOCK_UN)


def acapella_progress(phase, done, total):
    emit('download_progress', phase=phase, fraction=done / total if total else None, step='acapella')


def scan(arguments):
    request = json.loads(Path(arguments.request).read_text())
    found = discover(request['paths'])
    if not found:
        raise RuntimeError('No supported audio files found. Drop audio files or a folder containing them.')
    records = []
    errors = []
    total = len(found)
    emit('progress', message=f'Inspecting {total} audio files', completed=0, total=total)
    for index, (path, root) in enumerate(found, 1):
        cancelled(arguments.cancel)
        try:
            before = path.stat()
            fingerprint = checksum(path)
            sidecar = Path(str(path) + '.asd')
            record = {'id': str(uuid.uuid4()), 'source': str(path), 'root': root, 'base_name': base_name(path), 'sha256': fingerprint, 'size': before.st_size, 'mtime_ns': before.st_mtime_ns, **inspect(path)}
            record['filename_bpm'], record['filename_key'] = labels(path)
            record.update(classify(record))
            keyless_prefix = re.match(r'^(\d{2,3}(?:\.\d+)?)\s+-\s+(.+)$', record['base_name'])
            if record['percussion'] and keyless_prefix and record['existing_bpm'] and abs(float(keyless_prefix[1]) - record['existing_bpm']) < 0.01:
                record['base_name'] = keyless_prefix[2]
            key_only_prefix = re.match(r'^([A-G][#b]?m?)\s+-\s+(.+)$', record['base_name'])
            if key_only_prefix and not record['existing_bpm'] and key_name(key_only_prefix[1]) == record['existing_key']:
                record['base_name'] = key_only_prefix[2]
            if sidecar.is_file() and not sidecar.is_symlink():
                record['sidecar'] = {'source': str(sidecar), 'sha256': checksum(sidecar)}
            records.append(record)
        except Exception as error:
            errors.append({'source': str(path), 'error': str(error)})
        if index % 20 == 0:
            emit('progress', message=f'Inspected {index}/{total}', completed=index, total=total)
    by_normalized = {}
    for record in sorted(records, key=lambda item: (item['vocal'], 'instrumental' in item['base_name'].lower(), bool(item['stem_set']), not item['base_name'].lower().endswith('_original'))):
        if not record['vocal'] and not record['percussion'] and not record['effect']:
            by_normalized.setdefault(normalize(record['source']), record)
    for record in records:
        parent = by_normalized.get(normalize(record['source']))
        if record['stem_set'] and parent is None:
            originals = [candidate for candidate in records if candidate['stem_set'] == record['stem_set'] and candidate['base_name'].lower().endswith('_original')]
            parent = originals[0] if len(originals) == 1 else None
        if parent and parent['id'] != record['id']:
            record['inherit_from'] = parent['id']
    force = bool(request.get('force', False))
    independent = [record for record in records if not record.get('inherit_from')]
    results = {}
    workers = min(4, max(1, (os.cpu_count() or 2) // 2))
    with concurrent.futures.ProcessPoolExecutor(max_workers=workers) as executor:
        tempo_minimum = float(request.get('tempo_minimum') or 85)
        pending = {executor.submit(analyze, record, force, tempo_minimum): record for record in independent}
        try:
            for completed, future in enumerate(concurrent.futures.as_completed(pending), 1):
                cancelled(arguments.cancel)
                record = pending[future]
                try:
                    results[record['id']] = future.result()
                except Exception as error:
                    errors.append({'source': record['source'], 'error': str(error)})
                emit('progress', message=f'Analyzed {completed}/{len(independent)} source mixes', completed=completed, total=len(independent))
        except Cancelled:
            for future in pending:
                future.cancel()
            raise
    by_id = {record['id']: record for record in records}
    def resolve(record, trail=()):
        if record['id'] in results:
            return results[record['id']]
        parent_id = record.get('inherit_from')
        if not parent_id or record['id'] in trail:
            return None
        parent = resolve(by_id[parent_id], (*trail, record['id']))
        if parent is None:
            return None
        result = {**record, 'warnings': list(parent['warnings']), 'sections': []}
        for field in ['key', 'bpm']:
            supplied = None if force else record['existing_' + field] or record['filename_' + field]
            result[field] = supplied or parent[field]
            result[field + '_source'] = 'existing tag' if record['existing_' + field] and not force else 'filename' if supplied else 'matching mix: ' + Path(parent['source']).name
        if result['percussion']:
            result['key'] = None
            result['key_source'] = 'not applicable: unpitched percussion'
            result['warnings'] = [warning for warning in result['warnings'] if 'key' not in warning.lower()]
        results[record['id']] = result
        return result
    output = []
    for record in records:
        result = resolve(record)
        if result is not None:
            result['new_name'] = proposed_name(result)
            result['destination'] = str(destination(result, bool(request.get('organize', False))))
            output.append(result)
    prepare_groups(output, request)
    if request.get('verify', True):
        leaders = [record for record in output if record.get('grouped') and record['group_id'] == record['id'] and not needs_name(record) and not record['vocal']]
        emit('progress', message=f'Checking {len(leaders)} songs against the catalog', completed=0, total=max(1, len(leaders)))
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as executor:
            for completed, _ in enumerate(executor.map(verify, leaders), 1):
                cancelled(arguments.cancel)
                if completed % 5 == 0:
                    emit('progress', message=f'Checked {completed}/{len(leaders)} songs against the catalog', completed=completed, total=len(leaders))
        by_group = {record['id']: record for record in leaders if record.get('catalog')}
        for record in output:
            leader = by_group.get(record.get('group_id'))
            if leader and leader is not record:
                record['catalog'] = leader['catalog']
                record['warnings'] = sorted(set([*record['warnings'], *(warning for warning in leader['warnings'] if warning.startswith('Catalog'))]))
    with_vocals = {record['group_id'] for record in output if record.get('grouped') and record['vocal']}
    for record in output:
        record['new_name'] = proposed_name(record)
        record['destination'] = str(destination(record, bool(request.get('organize', False))))
        # Songs only: a mix can get an acapella unless its song already has one in this batch.
        record['acapella'] = None if not record.get('grouped') or record['vocal'] else 'has' if record['group_id'] in with_vocals else None if record.get('track_variant') else 'can'
    plan = {'schema': 2, 'created': time.time(), 'request': request, 'records': output, 'errors': errors}
    save_json(arguments.plan, plan)
    emit('scanned', plan=arguments.plan, count=len(output), errors=len(errors))


def write_tags(path, record):
    media = File(path)
    if media.tags is None:
        media.add_tags()
    provenance = json.dumps({'bpm_source': record['bpm_source'], 'key_source': record['key_source'], 'warnings': record['warnings'], **({'catalog': record['catalog']} if record.get('catalog', {}).get('match') else {})})
    bpm, key = record.get('bpm'), record.get('key')
    if record.get('grouped') or record.get('tag_identity'):
        title = track_title(record) if record.get('grouped') else record['title']
        if isinstance(media, MP4):
            media.tags['\xa9ART'], media.tags['\xa9nam'] = [record['artist']], [title]
        elif isinstance(media, ID3_CONTAINERS):
            media.tags.setall('TPE1', [TPE1(encoding=3, text=[record['artist']])])
            media.tags.setall('TIT2', [TIT2(encoding=3, text=[title])])
        else:
            media.tags['artist'], media.tags['title'] = [record['artist']], [title]
    if isinstance(media, MP4):
        if bpm:
            media.tags['tmpo'] = [round(bpm)]
            media.tags['----:com.apple.iTunes:BPM'] = [MP4FreeForm(f'{bpm:g}'.encode())]
        if key:
            media.tags['----:com.apple.iTunes:initialkey'] = [MP4FreeForm(key.encode())]
        media.tags['----:com.apple.iTunes:Audio Analysis'] = [MP4FreeForm(provenance.encode())]
    elif isinstance(media, ID3_CONTAINERS):
        if bpm:
            media.tags.setall('TBPM', [TBPM(encoding=3, text=[f'{bpm:g}'])])
        if key:
            media.tags.setall('TKEY', [TKEY(encoding=3, text=[key])])
        media.tags.add(TXXX(encoding=3, desc='Audio Analysis', text=[provenance]))
    elif isinstance(media, VORBIS_CONTAINERS):
        if bpm:
            media.tags['bpm'] = [f'{bpm:g}']
        if key:
            media.tags['initialkey'] = [key]
        media.tags['audio_analysis'] = [provenance]
    else:
        raise RuntimeError('Unsupported metadata container')
    media.save()


def exclusive_copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open('xb') as output, Path(source).open('rb') as original:
        shutil.copyfileobj(original, output, length=1024 * 1024)
    shutil.copystat(source, target)


def replace_from_copy(source, target):
    descriptor, name = tempfile.mkstemp(prefix='.crate-', suffix=target.suffix, dir=target.parent)
    os.close(descriptor)
    temporary = Path(name)
    try:
        shutil.copy2(source, temporary)
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def write_report(folder, plan):
    with (folder / 'results.csv').open('w', newline='') as stream:
        writer = csv.writer(stream)
        writer.writerow(['Original file', 'New file', 'Key', 'BPM', 'Key source', 'BPM source', 'Review'])
        for record in plan['records']:
            writer.writerow([record['source'], record['destination'], record.get('key') or '', record.get('bpm') or '', record['key_source'], record['bpm_source'], '; '.join(record['warnings'])])
        for record in plan.get('errors', []):
            writer.writerow([record['source'], '', '', '', '', '', record['error']])


def apply(arguments):
    plan = json.loads(Path(arguments.plan).read_text())
    request = plan['request']
    flagged_groups = {record.get('group_id') for record in plan['records'] if record['warnings'] and record.get('group_id')}
    incomplete_groups = {record.get('group_id') for record in plan['records'] if needs_name(record)}
    selected = [record for record in plan['records'] if not needs_name(record) and (not record.get('grouped') or record.get('group_id') not in incomplete_groups) and (not request.get('skip_uncertain') or not record['warnings'] and record.get('group_id') not in flagged_groups)]
    selected_ids = {record['id'] for record in selected}
    skipped = [record for record in plan['records'] if record['id'] not in selected_ids]
    if not selected:
        raise RuntimeError('No files are ready. Fill in Artist and Song for rows marked “Needs name”, or turn off “Skip review warnings”. No files changed.')
    operations = []
    targets = set()
    group_values = {}
    for record in selected:
        cancelled(arguments.cancel)
        if request.get('output_directory'):
            record['output_root'] = str(Path(request['output_directory']).expanduser().resolve())
            if record.get('grouped'):
                record['group_root'] = record['output_root']
        else:
            record.pop('output_root', None)
        if record.get('grouped'):
            record['group_root'] = str(Path(record['group_root']).expanduser().resolve())
            for field in ['artist', 'title']:
                record[field] = safe_component(record.get(field, ''))
        for field in ['key', 'bpm']:
            supplied = record.get(field)
            normalized = key_name(supplied) if field == 'key' else numeric_bpm(supplied)
            if supplied not in (None, '') and normalized is None:
                raise RuntimeError(f"Invalid {field} for {Path(record['source']).name}")
            record[field] = normalized
        if record.get('grouped'):
            values = tuple(record.get(field) for field in ['artist', 'title', 'key', 'bpm', 'group_root'])
            previous = group_values.setdefault(record['group_id'], values)
            if previous != values:
                raise RuntimeError('Paired tracks have conflicting edits. Rescan and edit either member to update the whole song folder.')
        source = Path(record['source'])
        target = destination(record, bool(request.get('organize')))
        record['destination'] = str(target)
        if any(len(os.fsencode(part)) > 255 for part in target.parts):
            raise RuntimeError(f'Filename is too long: {target.name}. Shorten the original name and scan again.')
        items = [(source, target, record['sha256'], record)]
        if record.get('sidecar'):
            sidecar = record['sidecar']
            items.append((Path(sidecar['source']), Path(str(target) + '.asd'), sidecar['sha256'], None))
        for original, renamed, fingerprint, audio_record in items:
            if str(renamed).casefold() in targets:
                raise RuntimeError(f'Filename collision; nothing changed: {renamed}')
            targets.add(str(renamed).casefold())
            if renamed != original and renamed.exists():
                raise RuntimeError(f'A destination already exists; nothing changed: {renamed}')
            if original.is_symlink() or checksum(original) != fingerprint:
                raise RuntimeError(f'File changed since scan; rescan before applying: {original}')
            operations.append({'source': str(original), 'destination': str(renamed), 'sha256': fingerprint, 'record': audio_record})
    backup_root = Path(request.get('backup_directory') or BACKUPS).expanduser().resolve()
    protected_roots = [Path(path).expanduser().resolve() for path in request.get('paths', []) if Path(path).expanduser().is_dir()]
    if request.get('output_directory'):
        protected_roots.append(Path(request['output_directory']).expanduser().resolve())
    if any(backup_root == root or backup_root.is_relative_to(root) or root.is_relative_to(backup_root) for root in protected_roots):
        raise RuntimeError('Choose a backup folder separate from your input and output folders, not inside or containing either. No files changed.')
    job = backup_root / (time.strftime('%Y-%m-%d_%H-%M-%S') + '_' + uuid.uuid4().hex[:6])
    job.mkdir(parents=True, exist_ok=False)
    manifest = {'schema': 1, 'status': 'preparing', 'created': time.time(), 'backup': str(job), 'operations': operations}
    manifest_path = job / 'manifest.json'
    touched = []
    try:
        for index, operation in enumerate(operations, 1):
            cancelled(arguments.cancel)
            source = Path(operation['source'])
            backup = job / 'originals' / source.relative_to(source.anchor)
            backup.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, backup)
            if checksum(backup) != operation['sha256']:
                raise RuntimeError(f'Backup verification failed: {source}')
            operation['backup_file'] = str(backup)
            emit('progress', message=f'Backing up {index}/{len(operations)} files', completed=index, total=len(operations))
        save_json(manifest_path, manifest)
        for index, operation in enumerate(operations, 1):
            cancelled(arguments.cancel)
            if operation['record'] is None:
                continue
            record = operation['record']
            staged = job / 'staging' / f"{index}{Path(operation['source']).suffix}"
            staged.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(operation['backup_file'], staged)
            write_tags(staged, record)
            actual = inspect(staged)
            if record.get('grouped'):
                expected_title = track_title(record)
                if actual['existing_artist'] != record['artist'] or actual['existing_title'] != expected_title:
                    raise RuntimeError(f"Could not verify artist/title tags: {operation['source']}")
            if record['key'] and actual['existing_key'] != record['key']:
                raise RuntimeError(f"Could not verify key tag: {operation['source']}")
            if record['bpm'] and abs(actual['existing_bpm'] - record['bpm']) > 0.0001:
                raise RuntimeError(f"Could not verify BPM tag: {operation['source']}")
            if audio_checksum(staged) != audio_checksum(operation['backup_file']):
                raise RuntimeError(f"Audio verification failed: {operation['source']}")
            operation['staged'] = str(staged)
            operation['result_sha256'] = checksum(staged)
            emit('progress', message=f'Verifying tags and unchanged audio: {index}/{len(operations)}', completed=index, total=len(operations))
        for operation in operations:
            if checksum(operation['source']) != operation['sha256']:
                raise RuntimeError(f"Source changed while processing: {operation['source']}")
        manifest['status'] = 'committing'
        save_json(manifest_path, manifest)
        for index, operation in enumerate(operations, 1):
            cancelled(arguments.cancel)
            source = Path(operation['source'])
            target = Path(operation['destination'])
            payload = Path(operation.get('staged', operation['backup_file']))
            target.parent.mkdir(parents=True, exist_ok=True)
            if source == target:
                touched.append(operation)
                replace_from_copy(payload, source)
            else:
                with target.open('xb') as output:
                    touched.append(operation)
                    with payload.open('rb') as stream:
                        shutil.copyfileobj(stream, output, length=1024 * 1024)
                shutil.copystat(payload, target)
                if checksum(target) != operation.get('result_sha256', operation['sha256']):
                    raise RuntimeError(f'Could not verify renamed file: {target}')
                source.unlink()
            operation['result_sha256'] = checksum(target)
            operation['committed'] = True
            save_json(manifest_path, manifest)
            emit('progress', message=f'Renaming {index}/{len(operations)} files', completed=index, total=len(operations))
        manifest['status'] = 'complete'
        save_json(manifest_path, manifest)
        save_json(SUPPORT / 'last-run.json', {'manifest': str(manifest_path)})
        write_report(job, {**plan, 'records': selected})
        save_json(job / 'skipped.json', skipped)
        made, failed = make_acapellas(arguments, request, operations, targets, manifest, manifest_path)
        emit('applied', count=len(selected), skipped=[record['id'] for record in skipped], backup=str(job), manifest=str(manifest_path), report=str(job / 'results.csv'), acapellas=made, acapella_errors=failed)
    except BaseException:
        failures = []
        for operation in reversed(touched):
            source, target = Path(operation['source']), Path(operation['destination'])
            try:
                source.parent.mkdir(parents=True, exist_ok=True)
                replace_from_copy(operation['backup_file'], source)
                if source != target:
                    target.unlink(missing_ok=True)
            except Exception as error:
                failures.append(str(error))
        manifest['status'] = 'rollback_failed' if failures else 'rolled_back'
        manifest['rollback_errors'] = failures
        save_json(manifest_path, manifest)
        if failures:
            emit('error', message='Automatic rollback needs attention. Originals are safe in ' + str(job))
        raise
    finally:
        shutil.rmtree(job / 'staging', ignore_errors=True)


def make_acapellas(arguments, request, operations, targets, manifest, manifest_path):
    """After a completed apply, writes an acapella beside each song Organize was asked to make one for.
    The organizing already stands; a failed acapella is reported, not rolled back. Undo deletes these files."""
    wanted = set(request.get('acapella_ids') or [])
    jobs = [operation for operation in operations if operation['record'] and operation['record']['id'] in wanted and operation.get('committed')]
    if not jobs:
        return 0, []
    model = vocals.find_model(SUPPORT)
    if model is None:
        return 0, ['The vocal remover isn’t installed, so no acapellas were made.']
    created = manifest.setdefault('acapellas', [])
    failed = []
    for index, operation in enumerate(jobs, 1):
        record, mix = operation['record'], Path(operation['destination'])
        vocal_record = {**record, 'vocal': True, 'version': 1, 'source': str(Path(record['source']).with_suffix('.mp3'))}
        if record.get('grouped'):
            target = destination(vocal_record, False)
            while target.exists() or str(target).casefold() in targets:
                vocal_record['version'] += 1
                target = destination(vocal_record, False)
        else:
            target = free_path(mix.with_name(f'{mix.stem} (Vocals).mp3'))
        label = f'Making acapella {index} of {len(jobs)}: {mix.stem}'
        try:
            with one_at_a_time(arguments.cancel):
                vocals.make_acapella(mix, target, model, tool('ffmpeg'), progress=lambda done, total: emit('progress', message=label, completed=index - 1 + done / total, total=len(jobs)), cancelled=lambda: cancelled(arguments.cancel))
            write_tags(target, vocal_record)
            created.append({'path': str(target), 'sha256': checksum(target)})
            save_json(manifest_path, manifest)
        except Cancelled:
            target.unlink(missing_ok=True)
            failed.append('Stopped before making the remaining acapellas.')
            break
        except Exception as error:
            target.unlink(missing_ok=True)
            failed.append(f'{mix.name}: {error}')
    return len(jobs) - len(failed), failed


def undo(arguments):
    manifest_path = Path(arguments.manifest)
    manifest = json.loads(manifest_path.read_text())
    if manifest['status'] != 'complete':
        raise RuntimeError('This run is not eligible for automatic undo. Its original files remain in the backup folder.')
    for operation in manifest['operations']:
        source, target = Path(operation['source']), Path(operation['destination'])
        if checksum(operation['backup_file']) != operation['sha256']:
            raise RuntimeError('Backup verification failed; no files changed')
        if not target.is_file() or checksum(target) != operation['result_sha256']:
            raise RuntimeError(f'File changed since this run; undo stopped to protect your work: {target}')
        if source != target and source.exists():
            raise RuntimeError(f'The original name is now occupied; no files changed: {source}')
    for made in manifest.get('acapellas', []):
        if Path(made['path']).exists() and checksum(made['path']) != made['sha256']:
            raise RuntimeError(f"Acapella changed since this run; undo stopped to protect your work: {made['path']}")
    for made in manifest.get('acapellas', []):
        Path(made['path']).unlink(missing_ok=True)
    for index, operation in enumerate(reversed(manifest['operations']), 1):
        source, target = Path(operation['source']), Path(operation['destination'])
        source.parent.mkdir(parents=True, exist_ok=True)
        if source == target:
            replace_from_copy(operation['backup_file'], source)
        else:
            exclusive_copy(operation['backup_file'], source)
            target.unlink()
        emit('progress', message=f'Restoring {index}/{len(manifest["operations"])} files', completed=index, total=len(manifest['operations']))
    manifest['status'] = 'undone'
    save_json(manifest_path, manifest)
    (SUPPORT / 'last-run.json').unlink(missing_ok=True)
    emit('undone', backup=str(manifest_path.parent))


def version_tuple(value):
    return tuple(int(part) for part in re.findall(r'\d+', value or ''))


def downloader_versions():
    bundled = importlib.metadata.version('yt-dlp')
    updated = None
    try:
        with zipfile.ZipFile(DOWNLOADER) as archive:
            match = re.search(r"__version__\s*=\s*'([^']+)'", archive.read('yt_dlp/version.py').decode())
            updated = match and match[1]
    except (OSError, KeyError, zipfile.BadZipFile):
        pass
    return bundled, updated


def load_downloader():
    """Imports yt-dlp, preferring a newer release from update-downloader over the bundled copy."""
    bundled, updated = downloader_versions()
    if updated and version_tuple(updated) > version_tuple(bundled):
        sys.path.insert(0, str(DOWNLOADER))
    import yt_dlp
    return yt_dlp


def fetch(url, timeout, headers=None, data=None):
    import ssl
    import certifi
    context = ssl.create_default_context(cafile=certifi.where())
    request = urllib.request.Request(url, data=data, headers={'User-Agent': 'Crate/2.0 (personal music organizer)', 'Accept': '*/*', **(headers or {})})
    for attempt in range(2):
        try:
            with urllib.request.urlopen(request, timeout=timeout, context=context) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            if attempt or error.code not in (429, 500, 502, 503):
                raise
            time.sleep(min(10, float(error.headers.get('Retry-After') or 2)))


def simplified(value):
    return ''.join(character for character in unicodedata.normalize('NFKD', value).casefold() if character.isalnum())


# Other versions of a song that a search for the song itself shouldn't land on, unless the song's name asks for one.
OTHER_VERSION = re.compile(r'slowed|sped|reverb|nightcore|\bcover\b|karaoke|instrumental|acapella|a cappella|\b8d\b|1 hour|remix|\blive\b|\bclean\b|radio edit|tribute|originally performed|lyrics?\b', re.I)
FEATURING = re.compile(r'\s*[(\[](?:feat|ft|with)\.?\s[^)\]]*[)\]]|\s+(?:feat|ft)\.?\s.*$', re.I)
# YouTube Music's “Songs” filter: album tracks only, no music videos.
MUSIC_SONGS = 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D'


def song_title(value):
    """A song's title for comparing: without featured artists, and with “&” read as “and”."""
    return simplified(FEATURING.sub('', value).replace('&', ' and '))


def music_search(query, timeout=15):
    """Songs on YouTube Music for a search: the album audio rather than music videos, each with its explicit mark."""
    body = {'context': {'client': {'clientName': 'WEB_REMIX', 'clientVersion': '1.20241211.01.00', 'hl': 'en', 'gl': 'US'}}, 'query': query, 'params': MUSIC_SONGS}
    headers = {'Content-Type': 'application/json', 'Origin': 'https://music.youtube.com', 'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'}
    data = json.loads(fetch('https://music.youtube.com/youtubei/v1/search?prettyPrint=false', timeout, headers, json.dumps(body).encode()))
    songs = []

    def walk(value):
        if isinstance(value, dict):
            item = value.get('musicResponsiveListItemRenderer')
            if item is not None:
                video = (item.get('playlistItemData') or {}).get('videoId')
                columns = [''.join(run.get('text', '') for run in column.get('musicResponsiveListItemFlexColumnRenderer', {}).get('text', {}).get('runs', [])) for column in item.get('flexColumns', [])]
                details = columns[1].split(' • ') if len(columns) > 1 else []
                if video and columns and len(details) >= 2:
                    minutes, _, seconds = details[-1].rpartition(':')
                    songs.append({'id': video, 'title': columns[0], 'artists': details[0], 'album': details[1] if len(details) > 2 else None,
                                  'duration': int(minutes or 0) * 60 + int(seconds) if seconds.isdigit() and (minutes or '0').isdigit() else None,
                                  'explicit': 'MUSIC_EXPLICIT_BADGE' in json.dumps(item.get('badges') or [])})
                return
            for child in value.values():
                walk(child)
        elif isinstance(value, list):
            for child in value:
                walk(child)

    walk(data)
    return songs


def find_song(artist, song, query=None):
    """The song itself on YouTube Music, explicit when there is an explicit version, or None. Title and artist must
    match, so a remix, cover or another artist's song with the same name doesn't count."""
    title = song_title(song)
    lead = simplified(re.split(r'\s*(?:,|&|\bx\b|\bfeat\.?|\bft\.?|\band\b)\s*', artist, flags=re.I)[0])
    wanted = OTHER_VERSION.search(song)
    found = [item for item in music_search(query or f'{artist} {song}')
             if song_title(item['title']) == title and (wanted or not OTHER_VERSION.search(item['title']))
             and lead and (lead in simplified(item['artists']) or simplified(item['artists']) in simplified(artist))]
    # YouTube Music's own order otherwise, so the album version stays ahead of a compilation's.
    return min(found, key=lambda item: not item['explicit']) if found else None


def top_song(query):
    """For a bare search: YouTube Music's top song, or its explicit version when it has one, or None."""
    songs = [item for item in music_search(query) if not OTHER_VERSION.search(item['title'])]
    if not songs:
        return None
    same = [item for item in songs if song_title(item['title']) == song_title(songs[0]['title']) and item['artists'] == songs[0]['artists']]
    return min(same, key=lambda item: not item['explicit'])


def catalog_lookup(artist, title, duration):
    """Finds a released song on ReccoBeats, which serves Spotify-style key and tempo, matching artist, title, and length.

    Returns None without a confident match."""
    title = re.sub(r'\s+(?:feat|ft)\.?\s.*$', '', TITLE_NOISE.sub('', re.sub(r'\s*[(\[](?:feat|ft|with|prod)\.?\s[^)\]]*[)\]]', '', title, flags=re.I)), flags=re.I).strip()
    lead = simplified(re.split(r'\s*(?:,|&|\bx\b|\bfeat\.?|\bft\.?|\band\b)\s*', artist, flags=re.I)[0])
    # Searching by title alone is reliable; adding the artist often returns nothing.
    hits = json.loads(fetch(CATALOG + 'track/search?size=50&searchText=' + urllib.parse.quote(title), 15)).get('content', [])

    def score(hit):
        names = [simplified(item['name']) for item in hit['artists']]
        points = 2 if simplified(hit['trackTitle']) == simplified(title) else 1 if simplified(title) in simplified(hit['trackTitle']) else -9
        points += 3 if lead in names or any(name and name in simplified(artist) for name in names) else -9
        if hit.get('durationMs') and duration:
            gap = abs(hit['durationMs'] / 1000 - duration)
            # Music videos often run longer than the album version, so only a large gap rules a match out.
            points += 1 if gap < 4 else 0 if gap < 15 else -1 if gap < 90 else -4
        return points

    for hit in [hit for hit in sorted(hits, key=score, reverse=True) if score(hit) >= 4][:3]:
        features = json.loads(fetch(CATALOG + 'audio-features?ids=' + hit['id'], 15)).get('content') or []
        if features and features[0].get('key', -1) >= 0 and features[0].get('tempo'):
            feature = features[0]
            names = ', '.join(item['name'] for item in hit['artists'])
            return {'match': f"{names} - {hit['trackTitle']}", 'url': hit.get('href'), 'key': key_name(PITCHES[feature['key']] + ('' if feature['mode'] == 1 else 'm')), 'bpm': round(float(feature['tempo']), 2)}
    return None


def key_relation(first, second):
    def parse(value):
        value = key_name(value)
        return (PITCHES.index(value.rstrip('m')), value.endswith('m')) if value else None
    first, second = parse(first), parse(second)
    if not first or not second:
        return None
    if first == second:
        return 'same'
    (first_pitch, first_minor), (second_pitch, second_minor) = first, second
    if first_minor != second_minor and (first_pitch - second_pitch) % 12 == (3 if second_minor else 9):
        return 'relative'
    return 'different'


def verify(record):
    """Compares key/BPM with the released song's catalog values. The catalog never overrides the scan:
    it is itself an automatic estimate, and on a test library of rap songs it called half of them major."""
    artist, title = record.get('artist') or '', record.get('title') or ''
    if not artist.strip() or not title.strip() or artist.casefold() == 'unknown artist' or NOT_A_SONG.search(f'{artist} {title}'):
        record['catalog'] = {'status': 'skipped'}
        return
    try:
        found = catalog_lookup(artist, title, record.get('duration'))
    except Exception as error:
        print(f'Catalog lookup failed: {error}', file=sys.stderr, flush=True)
        return
    if not found:
        record['catalog'] = {'status': 'not found'}
        return
    tempo = None
    if record.get('bpm'):
        ratio = min(abs(math.log(found['bpm'] * multiple / record['bpm'])) for multiple in (0.5, 1, 2))
        # A steady tempo measured from the file is exact, so a small gap means this is a faster or slower version of the song.
        exact = record.get('bpm_source') == 'audio estimate' and (record.get('tempo_steadiness') or 0) >= STEADY
        tempo = 'same' if ratio < (0.006 if exact else 0.02) else 'version' if exact and ratio < 0.12 else 'different'
    key = key_relation(record.get('key'), found['key'])
    found['tempo_match'], found['key_match'] = tempo, key
    found['status'] = 'verified' if tempo not in ('different', 'version') and key in ('same', 'relative', None) and (tempo or key) else 'tempo verified' if tempo == 'same' else 'other version' if tempo == 'version' else 'differs'
    record['catalog'] = found
    if tempo == 'different':
        record['warnings'] = sorted(set([*record['warnings'], f"Catalog tempo differs: {found['bpm']:g} BPM for {found['match']}"]))


def probe(path):
    """What inspect returns, from FFmpeg alone, for audio that mutagen can't open; there are no existing tags to read."""
    try:
        duration = float(json.loads(command([tool('ffprobe'), '-v', 'error', '-show_entries', 'format=duration', '-of', 'json', str(path)]))['format']['duration'])
    except Exception:
        raise RuntimeError('Crate can’t read this audio file. Export it as WAV or MP3 and try again.') from None
    return {'container': 'unknown', 'duration': duration, 'existing_bpm': None, 'existing_key': None, 'existing_artist': '', 'existing_title': '', 'warnings': []}


def analyze_beat(arguments):
    """Key and tempo of the beat that Match ranks songs against, keeping labels its name or tags already give."""
    request = json.loads(Path(arguments.request).read_text())
    path = Path(request['path'])
    emit('progress', message=f'Detecting key and BPM of {path.name}')
    try:
        details = inspect(path)
    except Exception:
        # Match only listens to the beat, so a file Crate can't tag (an unusual WAV, AAC, and so on) is fine if FFmpeg can decode it.
        details = probe(path)
    record = {'id': str(uuid.uuid4()), 'source': str(path), 'root': str(path.parent), 'base_name': base_name(path), **details}
    record['filename_bpm'], record['filename_key'] = labels(path)
    record.update(classify(record))
    record = analyze(record, False, float(request.get('tempo_minimum') or 85))
    emit('beat', path=str(path), title=record['base_name'], key=record.get('key'), bpm=record.get('bpm'), warnings=record['warnings'])


def study_beat(arguments):
    """Recommend's look at a beat: key and BPM as Match measured them, then a listening report and two pictures
    for the AI, kept in a folder of their own so past beats reopen without studying them again."""
    request = json.loads(Path(arguments.request).read_text())
    path = Path(request['path'])
    emit('progress', message='Measuring key and tempo', step=0)
    try:
        details = inspect(path)
    except Exception:
        details = probe(path)
    record = {'id': str(uuid.uuid4()), 'source': str(path), 'root': str(path.parent), 'base_name': base_name(path), **details}
    record['filename_bpm'], record['filename_key'] = labels(path)
    record.update(classify(record))
    record['vocal'] = False
    record = analyze(record, False, float(request.get('tempo_minimum') or 85))
    cancelled(arguments.cancel)
    emit('progress', message='Listening for the groove', step=1)
    duration = min(record['duration'], 360)
    audio = decode(path, 0, duration)
    if len(audio) < 44100 * 5:
        raise RuntimeError('This beat is too short to study. Use at least a few bars.')
    try:
        beats = track_beats(algorithms.Resample(inputSampleRate=44100, outputSampleRate=22050)(audio))
    except Exception as error:
        print(f'Beat tracker unavailable: {error}', file=sys.stderr, flush=True)
        beats = None
    cancelled(arguments.cancel)
    folder = Path(request['folder'])
    folder.mkdir(parents=True, exist_ok=True)
    strength = record.get('key_strength')
    if strength is None and record.get('key'):
        strength = detect_key(audio)[1]
    study = listen.study(audio, duration, record.get('bpm') or 0, record.get('key'), strength, beats, detect_key, folder)
    (folder / 'beat-report.txt').write_text(study['report'])
    emit('studied', path=str(path), title=record['base_name'], key=record.get('key'), bpm=record.get('bpm'), duration=record['duration'],
         warnings=record['warnings'], key_source=record['key_source'], bpm_source=record['bpm_source'], **study)


def recommend_operation(arguments):
    recommend.run(sys.modules[__name__], arguments)


def find_links(arguments):
    recommend.find_links(sys.modules[__name__], arguments)


def ai_status(arguments):
    emit('ai', tools=recommend.status())


def ai_usage(arguments):
    # An empty folder to run in, so neither tool picks up a project's settings.
    with tempfile.TemporaryDirectory() as folder:
        emit('ai_usage', usage=recommend.usage(folder))


def ai_sign_in(arguments):
    request = json.loads(Path(arguments.request).read_text())
    recommend.sign_in(request['tool'], Path(arguments.request).parent)
    emit('signing_in', tool=request['tool'])


def audio_features(ids, cancel, progress=None):
    """Spotify-style key and tempo by Spotify track ID from ReccoBeats, cached since a release's values don't change.

    Songs missing from the catalog are retried after a month, in case it has added them, and entries cached before
    mood and vocal style were kept are fetched again."""
    cache = json.loads(SPOTIFY_FEATURES.read_text()) if SPOTIFY_FEATURES.exists() else {}
    missing = [track for track in dict.fromkeys(ids) if track not in cache or cache[track].get('missing', time.time()) < time.time() - 30 * 86400 or ('key' in cache[track] and 'valence' not in cache[track])]
    for start in range(0, len(missing), 40):
        cancelled(cancel)
        batch = missing[start:start + 40]
        found = {}
        for feature in json.loads(fetch(CATALOG + 'audio-features?ids=' + ','.join(batch), 20)).get('content') or []:
            if feature.get('key', -1) >= 0 and feature.get('tempo'):
                found[(feature.get('href') or '').rsplit('/', 1)[-1]] = {'key': key_name(PITCHES[feature['key']] + ('' if feature['mode'] == 1 else 'm')), 'bpm': round(float(feature['tempo']), 2), **{name: feature.get(name) for name in ('instrumentalness', 'energy', 'valence', 'speechiness', 'danceability')}}
        for track in batch:
            cache[track] = found.get(track) or {'missing': time.time()}
        save_json(SPOTIFY_FEATURES, cache)
        if progress:
            progress(start + len(batch), len(missing))
    return {track: cache[track] for track in ids if 'key' in cache.get(track, {})}


EMBED_LIMIT = 100
SPOTIFY_LINK = re.compile(r'(?:open\.spotify\.com/(?:intl-[a-z-]+/)?|spotify:)(track|album|playlist)[/:]([A-Za-z0-9]{22})', re.I)
ARTIST_LINK = re.compile(r'(?:open\.spotify\.com/(?:intl-[a-z-]+/)?|spotify:)artist[/:]([A-Za-z0-9]{22})', re.I)
ARTIST_LIMIT = 5


def spotify_source(kind, identifier):
    """A song, album, or public playlist from Spotify's embed page, which needs no sign-in but lists at most 100 songs."""
    page = fetch(f'https://open.spotify.com/embed/{kind}/{identifier}', 20, {'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'}).decode()
    found = re.search(r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>', page, re.S)
    entity = found and ((json.loads(found[1])['props']['pageProps'].get('state') or {}).get('data') or {}).get('entity')
    if not entity:
        if kind == 'artist':
            raise RuntimeError('Spotify couldn’t find that artist.')
        raise RuntimeError('Spotify couldn’t open that playlist. Check that it’s public, not private.' if kind == 'playlist' else f'Spotify couldn’t find that {"song" if kind == "track" else kind}.')
    name = entity.get('name') or entity.get('title') or 'Untitled'
    images = (entity.get('coverArt') or {}).get('sources') or (entity.get('visualIdentity') or {}).get('image') or []
    image = max(images, key=lambda item: item.get('maxWidth') or item.get('width') or 0)['url'] if images else None
    if kind == 'track':
        artists = [artist['name'] for artist in entity.get('artists') or []]
        tracks = {identifier: {'id': identifier, 'name': name, 'artists': artists, 'duration': (entity.get('duration') or 0) / 1000, 'image': image, 'sources': [name]}}
        return {'kind': 'track', 'id': identifier, 'name': name, 'subtitle': ', '.join(artists), 'image': image, 'limited': False, 'tracks': list(tracks.values())}
    tracks = {}
    for item in entity.get('trackList') or []:
        track = (item.get('uri') or '').rpartition(':')[2]
        if item.get('entityType', 'track') == 'track' and len(track) == 22:
            # Artists are joined with a comma and a no-break space, so names like “Tyler, The Creator” survive the split.
            artists = [artist.strip() for artist in (item.get('subtitle') or '').split(',\xa0') if artist.strip()]
            tracks.setdefault(track, {'id': track, 'name': item.get('title') or 'Unknown song', 'artists': artists, 'duration': (item.get('duration') or 0) / 1000, 'image': image if kind == 'album' else None, 'sources': [name]})
    if kind == 'artist':
        # An artist's embed page lists their ten most-played songs, including ones they're featured on.
        return {'kind': 'artist', 'id': identifier, 'name': name, 'image': image, 'tracks': list(tracks.values())[:10]}
    return {'kind': kind, 'id': identifier, 'name': name, 'subtitle': entity.get('subtitle') if kind == 'album' else None, 'image': image, 'limited': len(entity.get('trackList') or []) >= EMBED_LIMIT, 'tracks': list(tracks.values())}


def spotify_lookup(arguments):
    """Reads pasted Spotify links into sources for Match: their names, covers, and songs. No sign-in needed."""
    found = list(dict.fromkeys((kind.lower(), identifier) for kind, identifier in SPOTIFY_LINK.findall(json.loads(Path(arguments.request).read_text())['text'])))
    if not found:
        raise RuntimeError('That isn’t a Spotify link. In Spotify, choose Share ▸ Copy Link on a playlist, album, or song, then paste it here.')
    sources, failed = [], []
    for index, (kind, identifier) in enumerate(found, 1):
        cancelled(arguments.cancel)
        emit('progress', message=f'Reading link {index} of {len(found)}…' if len(found) > 1 else 'Reading link…', completed=index - 1, total=len(found))
        try:
            source = spotify_source(kind, identifier)
            source['updated'] = time.time()
            sources.append(source)
        except (RuntimeError, urllib.error.URLError) as error:
            if len(found) == 1:
                raise
            failed.append(str(error))
    emit('lookup', sources=sources, failed=failed)


def artist_search(arguments):
    """Spotify artists for a typed name or a pasted artist link, each with a photo and their ten most-played songs.

    The name search goes through ReccoBeats, which returns look-alikes ("Mos Def" twice, "feat. Mos Def"), so exact names
    come first and every candidate's own page is read, letting the producer tell them apart by their best-known songs."""
    text = json.loads(Path(arguments.request).read_text())['text'].strip()
    linked = ARTIST_LINK.findall(text)
    if linked:
        ids = list(dict.fromkeys(linked))[:ARTIST_LIMIT]
    else:
        if not text:
            raise RuntimeError('Type an artist’s name.')
        emit('progress', message='Searching…')
        found = json.loads(fetch(CATALOG + 'artist/search?' + urllib.parse.urlencode({'searchText': text, 'size': 15}), 20)).get('content') or []
        wanted = simplified(text)
        candidates = []
        for item in found:
            identifier = (item.get('href') or '').rstrip('/').rsplit('/', 1)[-1]
            if len(identifier) == 22 and identifier not in [c[1] for c in candidates]:
                name = simplified(item.get('name') or '')
                candidates.append((0 if name == wanted else 1 if name.startswith(wanted) else 2, identifier))
        ids = [identifier for _, identifier in sorted(candidates, key=lambda item: item[0])][:6]
    cancelled(arguments.cancel)
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        pages = list(pool.map(lambda identifier: _try(lambda: spotify_source('artist', identifier)), ids))
    # A look-alike with no songs of its own is noise.
    artists = [page for page in pages if page and page['tracks']]
    if not artists:
        raise RuntimeError(f'Couldn’t find “{text}” on Spotify. Check the spelling, or paste the artist’s Spotify link (Share ▸ Copy Link).')
    emit('artists', artists=artists)


def _try(action):
    try:
        return action()
    except (RuntimeError, urllib.error.URLError, OSError, ValueError, KeyError):
        return None


def spotify_features(arguments):
    """Catalog key and tempo for Spotify song IDs; songs the catalog lacks are listed as missing."""
    ids = json.loads(Path(arguments.request).read_text())['ids']
    found = audio_features(ids, arguments.cancel, lambda done, total: emit('progress', message=f'Looking up key and tempo: {done} of {total} songs', completed=done, total=total))
    emit('features', features=found, missing=[track for track in ids if track not in found])


# Public Spotify editorial playlists Discover starts from, readable through the embed page without signing in.
GENRE_PLAYLISTS = {
    'Hip-Hop': ['37i9dQZF1DX0XUsuxWHRQd', '37i9dQZF1DX2RxBh64BHjQ', '37i9dQZF1DWY4xHQp97fN6', '37i9dQZF1DX186v583rmzp', '37i9dQZF1DWVA1Gq4XHa6U'],
    'R&B': ['37i9dQZF1DX4SBhb3fqCJd', '37i9dQZF1DWYmmr74INQlb'],
    'Pop': ['37i9dQZF1DXcBWIGoYBM5M', '37i9dQZF1DWUa8ZRTfalHk', '37i9dQZF1DX5Ejj0EkURtP'],
    'Latin': ['37i9dQZF1DX10zKzsJ2jva'],
    'Dance': ['37i9dQZF1DX4dyzvuaRJ0n'],
    'Rock': ['37i9dQZF1DXcF6B6QPhFDv'],
    'Country': ['37i9dQZF1DX1lVhptIYRda'],
}


def catalog_json(path):
    return json.loads(fetch(CATALOG + path, 20))


def key_fits(key, beat_key):
    """Whether a song's key is within Match's loosest key rule: the beat's key or relative, a Camelot neighbor, or up to 3 semitones away."""
    def parse(value):
        value = key_name(value)
        return (PITCHES.index(value.rstrip('m')), value.endswith('m')) if value else None
    song, beat = parse(key), parse(beat_key)
    if not beat:
        return True
    if not song:
        return False
    target = beat[0] if song[1] == beat[1] else (beat[0] + (3 if beat[1] else 9)) % 12
    nearest = min((target - song[0]) % 12, (song[0] - target) % 12)
    return nearest <= 3 or (song[1] == beat[1] and (beat[0] - song[0]) % 12 in (5, 7))


def tempo_fits(bpm, beat_bpm):
    return not beat_bpm or bool(bpm) and min(abs(beat_bpm / (bpm * multiple) - 1) for multiple in (0.5, 1, 2)) <= 0.15


def fit_distance(feature, beat_key, beat_bpm):
    """How far a song is from the beat, for picking seeds: tempo gap, plus a step for each key move away from same or relative."""
    tempo = min(abs(beat_bpm / (feature['bpm'] * multiple) - 1) for multiple in (0.5, 1, 2)) if beat_bpm else 0
    if not beat_key:
        return tempo
    song, beat = key_name(feature['key']), key_name(beat_key)
    pitch, minor = PITCHES.index(song.rstrip('m')), song.endswith('m')
    beat_pitch, beat_minor = PITCHES.index(beat.rstrip('m')), beat.endswith('m')
    target = beat_pitch if minor == beat_minor else (beat_pitch + (3 if beat_minor else 9)) % 12
    return tempo + 0.05 * min((target - pitch) % 12, (pitch - target) % 12)


def discover_tracks(genres, beat_key, beat_bpm, cancel, report):
    """Songs in the beat's key and tempo, starting from the beat alone, with how many were checked.

    Crate reads popular public playlists in the chosen genres and keeps the songs that fit the beat. Those closest to it
    seed ReccoBeats recommendations aimed at the beat's key and relative, at its tempo and half/double, which only land
    near the target, so Crate keeps the ones that actually fit. report(message, done, total) shows progress."""
    beat_key = key_name(beat_key)
    genres = [genre for genre in genres or GENRE_PLAYLISTS if genre in GENRE_PLAYLISTS] or list(GENRE_PLAYLISTS)
    playlists = [playlist for genre in genres for playlist in GENRE_PLAYLISTS[genre]]
    steps = len(playlists) + 3
    candidates, seen = {}, set()

    def collect(track, name, artists, duration, source):
        # The catalog lists some songs more than once, under separate releases.
        identity = simplified(name) + '|' + simplified(artists[0] if artists else '')
        if identity not in seen:
            seen.add(identity)
            candidates[track] = {'id': track, 'name': name, 'artists': artists, 'duration': duration, 'via': source}

    for index, playlist in enumerate(playlists, 1):
        cancelled(cancel)
        report(f'Reading {", ".join(genres)} playlists ({index} of {len(playlists)})…', index - 1, steps)
        try:
            source = spotify_source('playlist', playlist)
        except (RuntimeError, urllib.error.URLError) as error:
            print(f'Skipped playlist {playlist}: {error}', file=sys.stderr, flush=True)
            continue
        for track in source['tracks']:
            collect(track['id'], track['name'], track['artists'], track['duration'], source['name'])
    report('Checking key and tempo of popular songs…', len(playlists), steps)
    features = audio_features(list(candidates), cancel)
    pool = sorted((track for track in candidates if track in features), key=lambda track: fit_distance(features[track], beat_key, beat_bpm))
    # The closest popular songs seed recommendations, in two groups of five for variety.
    seed_groups = [pool[:5], pool[5:10]]
    keys = [None]
    if beat_key:
        pitch, minor = PITCHES.index(beat_key.rstrip('m')), beat_key.endswith('m')
        keys = [(pitch, 0 if minor else 1), ((pitch + (3 if minor else 9)) % 12, 1 if minor else 0)]
    tempos = [beat_bpm] + [tempo for tempo in (beat_bpm / 2, beat_bpm * 2) if 60 <= tempo <= 200] if beat_bpm else [None]
    searches = [(seeds, key, tempo) for seeds in seed_groups if seeds for key in keys for tempo in tempos]
    for index, (seeds, key, tempo) in enumerate(searches, 1):
        cancelled(cancel)
        report(f'Finding similar songs ({index} of {len(searches)})…', len(playlists) + index / len(searches), steps)
        query_string = {'size': 100, 'seeds': ','.join(seeds)}
        if key:
            query_string.update(key=key[0], mode=key[1])
        if tempo:
            query_string['tempo'] = round(tempo, 1)
        try:
            hits = catalog_json('track/recommendation?' + urllib.parse.urlencode(query_string)).get('content') or []
        except urllib.error.HTTPError as error:
            print(f'Recommendation failed: {error}', file=sys.stderr, flush=True)
            continue
        for hit in hits:
            collect(hit['href'].rsplit('/', 1)[-1], hit['trackTitle'], [artist['name'] for artist in hit['artists']], (hit.get('durationMs') or 0) / 1000, 'Similar song')
    features = audio_features(list(candidates), cancel, lambda done, total: report(f'Checking key and tempo: {done} of {total} songs', len(playlists) + 2 + done / total, steps))
    # Each song says where it came from: a genre playlist it's on, or a recommendation.
    tracks = [{**entry, **features[track]} for track, entry in candidates.items() if track in features and key_fits(features[track]['key'], beat_key) and tempo_fits(features[track]['bpm'], beat_bpm)]
    return tracks, len(candidates)


def spotify_discover(arguments):
    request = json.loads(Path(arguments.request).read_text())
    beat_key, beat_bpm = key_name(request.get('key')), request.get('bpm')
    genres = [genre for genre in request.get('genres') or GENRE_PLAYLISTS if genre in GENRE_PLAYLISTS] or list(GENRE_PLAYLISTS)
    found, checked = discover_tracks(genres, beat_key, beat_bpm, arguments.cancel, lambda message, done, total: emit('progress', message=message, completed=done, total=total))
    name = 'For your beat'
    tracks = [{**{key: value for key, value in entry.items() if key != 'via'}, 'looked_up': True, 'sources': [name, entry['via']]} for entry in found]
    label = ' · '.join(part for part in (beat_key, f'{beat_bpm:g} BPM' if beat_bpm else None) if part)
    source = {'kind': 'discover', 'id': 'discover-beat', 'name': name, 'subtitle': ', '.join(genres), 'image': None, 'limited': False, 'genres': genres,
              'beat': {'key': beat_key, 'bpm': beat_bpm}, 'label': label, 'checked': checked, 'updated': time.time(), 'tracks': tracks}
    emit('lookup', sources=[source], failed=[])


def update_downloader(arguments):
    emit('progress', message='Checking for a newer downloader…', completed=0, total=2)
    sums = fetch(DOWNLOADER_RELEASE + 'SHA2-256SUMS', 30).decode()
    expected = next((line.split()[0] for line in sums.splitlines() if line.split()[-1:] == ['yt-dlp']), None)
    if not expected:
        raise RuntimeError('The yt-dlp release did not list a checksum; nothing changed')
    emit('progress', message='Downloading the latest yt-dlp…', completed=1, total=2)
    data = fetch(DOWNLOADER_RELEASE + 'yt-dlp', 180)
    if hashlib.sha256(data).hexdigest() != expected:
        raise RuntimeError('The downloaded yt-dlp failed checksum verification; nothing changed')
    DOWNLOADER.parent.mkdir(parents=True, exist_ok=True)
    temporary = DOWNLOADER.with_name(DOWNLOADER.name + '.tmp')
    temporary.write_bytes(data)
    with zipfile.ZipFile(temporary) as archive:
        match = re.search(r"__version__\s*=\s*'([^']+)'", archive.read('yt_dlp/version.py').decode())
    if not match:
        temporary.unlink()
        raise RuntimeError('The downloaded yt-dlp is not readable; nothing changed')
    temporary.replace(DOWNLOADER)
    bundled = importlib.metadata.version('yt-dlp')
    emit('downloader', version=max(match[1], bundled, key=version_tuple), bundled=bundled)


def clean_title(info):
    title = TITLE_NOISE.sub('', info.get('track') or info.get('title') or info.get('id') or 'Download').strip()
    artists = info.get('artists') or ([info['artist']] if info.get('artist') else [])
    channel = info.get('channel') or info.get('uploader') or ''
    if not artists and channel.endswith(' - Topic'):
        artists = [channel.removesuffix(' - Topic')]
    if artists and ' - ' not in title:
        title = f"{', '.join(artists)} - {title}"
    title = safe_component(title) or 'Download'
    while len(title.encode()) > 200:
        title = title[:-1].rstrip(' .')
    return title


def claim(path, target):
    """Moves a finished download to target, or to “name (2)” and onward if target is taken."""
    candidate, number = target, 2
    while True:
        try:
            os.link(path, candidate)
            path.unlink()
            return candidate
        except FileExistsError:
            candidate = target.with_name(f'{target.stem} ({number}){target.suffix}')
            number += 1
        except OSError:
            if candidate.exists():
                candidate = target.with_name(f'{target.stem} ({number}){target.suffix}')
                number += 1
                continue
            os.rename(path, candidate)
            return candidate


class DownloadLog:
    def __init__(self):
        self.messages = []

    def debug(self, message):
        if not message.startswith('[debug] '):
            print(message, file=sys.stderr, flush=True)

    def info(self, message):
        print(message, file=sys.stderr, flush=True)

    def warning(self, message):
        print(message, file=sys.stderr, flush=True)

    def error(self, message):
        self.messages.append(message)
        print(message, file=sys.stderr, flush=True)


def download_error(error, log):
    message = re.sub(r'\x1b\[[0-9;]*m', '', str(error) or (log.messages[-1] if log.messages else 'Download failed'))
    message = re.sub(r'^ERROR:\s*', '', message).strip()
    if re.search(r'sign in|not a bot|cookies', message, re.I):
        message += '\n\nYouTube wants a signed-in session. In Options, choose the browser you use YouTube in so Crate can borrow its cookies.'
    elif re.search(r'private|unavailable|removed|copyright|not available', message, re.I):
        pass
    else:
        message += '\n\nIf YouTube changed something, choose Crate ▸ Update Downloader and try again.'
    return message


def cookie_notice(browser, error):
    name = browser.split(':')[0].capitalize()
    if re.search(r'could not find|not permitted|permission', str(error), re.I):
        return f"Couldn't read {name}'s cookies, so downloaded without them. To allow it, add Crate in System Settings > Privacy & Security > Full Disk Access."
    return f"Couldn't read {name}'s cookies, so downloaded without them."


def download(arguments):
    def stop(*_):
        Path(arguments.cancel).touch()
        raise Cancelled('Download cancelled')
    signal.signal(signal.SIGTERM, stop)
    request = json.loads(Path(arguments.request).read_text())
    yt_dlp = load_downloader()
    both = request.get('format') == 'both'
    video = request.get('format') == 'mp4' or both
    output = Path(request.get('output_directory') or Path.home() / 'Downloads').expanduser().resolve()
    output.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix='.crate-download-', dir=output))
    options = ['--no-playlist', '--embed-metadata', '--embed-thumbnail', '--ffmpeg-location', str(Path(tool('ffmpeg')).parent), '--paths', str(work), '--output', '%(id)s.%(ext)s']
    if video:
        options += ['--format', 'bv*[vcodec^=avc1]+ba[ext=m4a]/bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b', '--merge-output-format', 'mp4']
        # With Both, a remux would run after the audio is extracted and turn the MP3 back into a video.
        options += [] if both else ['--remux-video', 'mp4']
    if not video or both:
        # Both: the MP3 is made from the downloaded video, which is kept.
        options += ['--extract-audio', '--audio-format', 'mp3', '--audio-quality', '320K'] + (['--keep-video'] if both else [])
    if request.get('cookies_browser'):
        options += ['--cookies-from-browser', request['cookies_browser']]
    log = DownloadLog()
    last = [0.0]

    def on_progress(status):
        cancelled(arguments.cancel)
        if status['status'] != 'downloading' or time.monotonic() - last[0] < 0.2:
            return
        last[0] = time.monotonic()
        total = status.get('total_bytes') or status.get('total_bytes_estimate')
        done = status.get('downloaded_bytes') or 0
        audio_only = (status.get('info_dict') or {}).get('vcodec') == 'none'
        emit('download_progress', phase='Downloading audio' if audio_only and video else 'Downloading', fraction=min(1, done / total) if total else None, speed=status.get('speed'), eta=status.get('eta'))

    def on_postprocess(status):
        cancelled(arguments.cancel)
        if status['status'] == 'started':
            phase = {'ExtractAudio': 'Converting to MP3', 'Merger': 'Merging video and audio', 'VideoRemuxer': 'Preparing MP4', 'EmbedThumbnail': 'Adding cover art', 'Metadata': 'Writing metadata'}.get(status['postprocessor'])
            if phase:
                emit('download_progress', phase=phase, fraction=None)

    params = yt_dlp.parse_options(options).ydl_opts
    params.update(logger=log, quiet=True, noprogress=True, ignoreerrors=False, progress_hooks=[on_progress], postprocessor_hooks=[on_postprocess])
    try:
        params['js_runtimes'] = {'deno': {'path': tool('deno')}}
    except RuntimeError:
        pass
    try:
        emit('download_progress', phase='Looking up link', fraction=None)
        if params.get('cookiesfrombrowser'):
            # macOS can block reading another browser's data. Most videos download fine without cookies.
            try:
                with yt_dlp.YoutubeDL(params) as client:
                    client.cookiejar
            except Exception as error:
                params.pop('cookiesfrombrowser')
                emit('download_notice', message=cookie_notice(request['cookies_browser'], error))
        try:
            url = request['url']
            if url.startswith('ytsearch'):
                # Recommend sends a search when it couldn't find the song. Try YouTube Music's songs first, for the album
                # audio rather than a music video; a search result is a playlist that yields no files, so take its top video.
                try:
                    song = top_song(url.partition(':')[2])
                except Exception as error:
                    print(f'YouTube Music search failed: {error}', flush=True, file=sys.stderr)
                    song = None
                if song:
                    url = 'https://www.youtube.com/watch?v=' + song['id']
            if url.startswith('ytsearch'):
                with yt_dlp.YoutubeDL(params) as client:
                    top = next(iter(client.extract_info(url, download=False, process=False).get('entries') or []), None)
                if not top:
                    raise RuntimeError('YouTube found nothing for ' + url.partition(':')[2])
                url = top.get('url') or top['webpage_url']
            with yt_dlp.YoutubeDL(params) as client:
                info = client.extract_info(url, download=False)
                cancelled(arguments.cancel)
                entries = [entry for entry in info.get('entries') or [info] if entry]
                thumbnail = info.get('thumbnail') or next((entry.get('thumbnail') for entry in entries if entry.get('thumbnail')), None)
                emit('download_info', title=info.get('title') or request['url'], channel=info.get('channel') or info.get('uploader') or '', thumbnail=thumbnail, duration=info.get('duration'), count=len(entries))
                info = client.process_ie_result(info, download=True)
        except yt_dlp.utils.DownloadError as error:
            cancelled(arguments.cancel)
            raise RuntimeError(download_error(error, log)) from None
        entries = [entry for entry in info.get('entries') or [info] if entry]
        files = [(Path(item['filepath']), entry) for entry in entries for item in entry.get('requested_downloads') or [] if item.get('filepath') and Path(item['filepath']).is_file()]
        if not files:
            raise RuntimeError('The download finished without producing a file')
        for index, (path, entry) in enumerate(files, 1):
            cancelled(arguments.cancel)
            title = clean_title(entry)
            record = {'id': str(uuid.uuid4()), 'source': str(path), 'root': str(work), 'base_name': title, **inspect(path)}
            record['filename_bpm'], record['filename_key'] = labels(Path(title + path.suffix))
            record.update(classify(record))
            record = remembered_measurement(entry, record, float(request.get('tempo_minimum') or 85),
                                            lambda: emit('download_progress', phase='Detecting key and BPM' + (f' ({index}/{len(files)})' if len(files) > 1 else ''), fraction=None))
            artists = entry.get('artists') or ([entry['artist']] if entry.get('artist') else [])
            if artists and entry.get('track'):
                record.update(artist=', '.join(artists), title=entry['track'])
            else:
                artist, separator, song = title.partition(' - ')
                record.update(artist=artist if separator else '', title=song if separator else title)
            # Tag the song's own artist and title, not the channel and video title, so Organize names its folder from them.
            record['tag_identity'] = bool(record['artist'])
            if request.get('verify', True):
                emit('download_progress', phase='Checking the catalog', fraction=None)
                verify(record)
            write_tags(path, record)
            saved = claim(path, output / proposed_name(record))
            movie = None
            if both:
                kept = next((other for other in path.parent.glob(path.stem + '.*') if other.suffix.lower() in ('.mp4', '.mkv', '.webm', '.mov')), None)
                if kept:
                    write_tags(kept, record)
                    movie = claim(kept, output / proposed_name({**record, 'source': str(kept)}))
            acapella = None
            if request.get('acapella'):
                model = vocals.find_model(SUPPORT)
                if model is None:
                    emit('download_notice', message='Skipped the acapella: the vocal remover isn’t installed. Choose Get it under “Also make an acapella”.')
                else:
                    acapella = free_path(saved.with_name(f'{saved.stem} (Vocals).mp3'))
                    with one_at_a_time(arguments.cancel):
                        emit('download_progress', phase='Making the acapella', fraction=0, step='acapella')
                        vocals.make_acapella(saved, acapella, model, tool('ffmpeg'), progress=lambda done, total: acapella_progress('Making the acapella', done, total), cancelled=lambda: cancelled(arguments.cancel))
                    write_tags(acapella, {**record, 'title': record['title'] + ' (Vocals)'} if record.get('tag_identity') else record)
            folder = request.get('song_folder')
            unsure = {'key': any('key' in warning.lower() for warning in record['warnings']), 'bpm': any(re.search(r'tempo|bpm', warning, re.I) for warning in record['warnings'])}
            named = bool(record.get('artist', '').strip()) and record['artist'].casefold() != 'unknown artist' and bool(record.get('title', '').strip())
            needs_name = bool(folder) and (not named or request.get('ask') == 'unsure' and bool(record['warnings']))
            provenance = {field: record[field] for field in ('bpm_source', 'key_source', 'warnings')}
            if folder and not needs_name:
                emit('download_progress', phase='Moving into a song folder', fraction=None, step='folder')
                placed = file_song([(saved, False)] + ([(movie, False)] if movie else []) + ([(acapella, True)] if acapella else []), record['artist'], record['title'], record.get('key'), record.get('bpm'), folder, provenance)
                saved, movie, acapella = placed[0], placed[1] if movie else None, placed[-1] if acapella else None
            emit('downloaded', path=str(saved), video=str(movie) if movie else None, vocals=str(acapella) if acapella else None, filed=bool(folder) and not needs_name, needs_name=needs_name, artist=record.get('artist') or '', song=record.get('title') or title, title=title, key=record.get('key'), bpm=record.get('bpm'), key_unsure=unsure['key'], bpm_unsure=unsure['bpm'], key_source=record['key_source'], bpm_source=record['bpm_source'], warnings=record['warnings'], catalog=record.get('catalog'), index=index, count=len(files))
    finally:
        shutil.rmtree(work, ignore_errors=True)


def model_status(arguments):
    found = vocals.find_model(SUPPORT)
    emit('model', path=str(found) if found else None)


def get_model(arguments):
    found = vocals.find_model(SUPPORT)
    if found is None:
        found = vocals.download_model(SUPPORT, lambda done, total: emit('model_progress', completed=done, total=total), lambda: cancelled(arguments.cancel))
    emit('model', path=str(found))


def file_song_operation(arguments):
    """Moves a downloaded song and its acapella into a song folder once its name is known, or renames
    the folder and files after the artist, title, key or BPM is corrected."""
    request = json.loads(Path(arguments.request).read_text())
    key = key_name(request.get('key')) if request.get('key') else None
    bpm = numeric_bpm(request.get('bpm')) if request.get('bpm') not in (None, '') else None
    if request.get('key') and key is None:
        raise RuntimeError(f"“{request['key']}” isn’t a key Crate knows. Try something like Am, F#m or Eb.")
    if request.get('bpm') not in (None, '') and bpm is None:
        raise RuntimeError(f"“{request['bpm']}” isn’t a tempo. Enter a number like 140.")
    artist, title = safe_component(request.get('artist', '')), safe_component(request.get('title', ''))
    if not artist or not title:
        raise RuntimeError('Enter both the artist and the song name.')
    files = [(Path(item['path']), bool(item.get('vocals'))) for item in request['files'] if item.get('path') and Path(item['path']).is_file()]
    if not files:
        raise RuntimeError('The files moved or were deleted. Download the song again.')
    provenance = {'bpm_source': 'entered in Crate', 'key_source': 'entered in Crate', 'warnings': []}
    placed = file_song(files, artist, title, key, bpm, request['root'], provenance)
    song_file = next((path for (source, vocal), path in zip(files, placed) if not vocal and path.suffix.lower() != '.mp4'), placed[0])
    movie = next((path for (source, vocal), path in zip(files, placed) if not vocal and path.suffix.lower() == '.mp4' and path != song_file), None)
    acapella = next((path for (source, vocal), path in zip(files, placed) if vocal), None)
    emit('filed', path=str(song_file), video=str(movie) if movie else None, vocals=str(acapella) if acapella else None, artist=artist, song=title, key=key, bpm=bpm)


def main():
    parser = argparse.ArgumentParser(description='Analyze audio, preview key/BPM filenames, then apply with verified backups.')
    parser.add_argument('operation', choices=['scan', 'apply', 'undo', 'download', 'update-downloader', 'check', 'beat', 'spotify-lookup', 'spotify-features', 'spotify-discover', 'model-status', 'get-model', 'file-song', 'study-beat', 'recommend', 'ai-status', 'ai-usage', 'ai-sign-in', 'artist-search', 'find-links'])
    parser.add_argument('--request')
    parser.add_argument('--plan')
    parser.add_argument('--manifest')
    parser.add_argument('--cancel', default=str(SUPPORT / 'cancel'))
    arguments = parser.parse_args()
    try:
        if arguments.operation == 'check':
            command([tool('ffmpeg'), '-version'])
            command([tool('ffprobe'), '-version'])
            emit('ready', engine=essentia.__version__, python=sys.version.split()[0], downloader=load_downloader().version.__version__, deno=command([tool('deno'), '--version']).decode().split()[1])
        else:
            {'scan': scan, 'apply': apply, 'undo': undo, 'download': download, 'update-downloader': update_downloader, 'beat': analyze_beat, 'spotify-lookup': spotify_lookup, 'spotify-features': spotify_features, 'spotify-discover': spotify_discover, 'model-status': model_status, 'get-model': get_model, 'file-song': file_song_operation, 'study-beat': study_beat, 'recommend': recommend_operation, 'find-links': find_links, 'ai-status': ai_status, 'ai-usage': ai_usage, 'ai-sign-in': ai_sign_in, 'artist-search': artist_search}[arguments.operation](arguments)
    except Cancelled as error:
        emit('cancelled', message=str(error))
        return 2
    except Exception as error:
        emit('error', message=str(error))
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
