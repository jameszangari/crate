"""Studies a beat for Recommend: a plain-text listening report and two pictures of the sound.

Claude Code and Codex can't take audio, so Crate measures what an ear would notice (pulse, where the drums land,
swing, how the energy moves, the tonal center over time) and draws a spectrogram and a pitch-class chart they can
look at. Everything here is a measurement or a labeled estimate; none of it leaves the Mac except as text and images."""
import struct
import zlib

import numpy as np

RATE = 44100
N_FFT, HOP = 2048, 512
PITCHES = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']


def clock(seconds):
    return f'{int(seconds // 60)}:{int(seconds % 60):02d}'


def spectrum(audio):
    window = np.hanning(N_FFT + 1)[:-1].astype(np.float32)
    padded = np.pad(audio, N_FFT // 2)
    frames = np.lib.stride_tricks.sliding_window_view(padded, N_FFT)[::HOP]
    magnitude = np.empty((len(frames), N_FFT // 2 + 1), dtype=np.float32)
    for start in range(0, len(frames), 2048):
        magnitude[start:start + 2048] = np.abs(np.fft.rfft(frames[start:start + 2048] * window, axis=1))
    return magnitude


def band(magnitude, low, high):
    frequencies = np.fft.rfftfreq(N_FFT, 1 / RATE)
    return magnitude[:, (frequencies >= low) & (frequencies < high)]


def flux(values):
    """Onset strength: how much a band got louder since the previous frame."""
    logged = np.log1p(values * 10)
    rise = np.maximum(0, np.diff(logged, axis=0, prepend=logged[:1])).sum(axis=1)
    return rise / (rise.max() or 1)


def at(times, curve):
    """The strongest onset within ±35 ms of each time."""
    frames = np.round(np.asarray(times) * RATE / HOP).astype(int)
    reach = 3
    return np.array([curve[max(0, frame - reach):frame + reach + 1].max() if 0 <= frame < len(curve) else 0 for frame in frames])


def grid(beats, duration, bpm, onsets=None):
    """Beat times at the measured tempo, lined up with the tracked beats.

    The tracker can switch between the tempo and its half or double partway through a beat, which would throw off every
    bar count, so it only sets where an even grid sits (and trims the tempo by up to 1%). Its own beats are used only
    when the music really drifts and their spacing matches the tempo. onsets, the drums' onset curve, picks between
    the two possible positions when the tracker ran at double time."""
    step = 60 / bpm if bpm else 0.5
    beats = np.asarray(beats if beats is not None else [], dtype=float)
    if len(beats) < 16:
        return np.arange(0, duration, step)
    if not bpm:
        return beats

    def fit(period):
        periods = period * np.linspace(0.99, 1.01, 401)
        turns = np.exp(2j * np.pi * beats[None, :] / periods[:, None]).mean(axis=1)
        best = int(np.argmax(np.abs(turns)))
        return periods[best], abs(turns[best]), (np.angle(turns[best]) / (2 * np.pi)) % 1

    def even(period, phase):
        start = phase * period
        # A beat a hair before the file starts is the first beat.
        start -= period if start > period - 0.08 else 0
        return np.maximum(np.arange(start, duration, period), 0)

    period, agreement, phase = fit(step)
    if agreement > 0.6:
        return even(period, phase)
    half, agreement, phase = fit(step / 2)
    if agreement > 0.6:
        options = [even(half * 2, phase / 2), even(half * 2, (phase + 1) / 2)]
        return max(options, key=lambda times: at(times, onsets).mean()) if onsets is not None else options[0]
    spacing = np.diff(beats)
    if np.mean(np.abs(spacing / step - 1) < 0.12) > 0.8:
        return beats
    return np.arange(0, duration, step)


def backbeat(snare_at_beats):
    """Whether the snare lands every 2 beats (a normal backbeat) or every 4 (a half-time feel), from which beat phases it hits."""
    strengths = snare_at_beats[:len(snare_at_beats) // 4 * 4].reshape(-1, 4).mean(axis=0)
    if strengths.max() <= 0:
        return None, strengths
    order = np.argsort(strengths)[::-1]
    strongest, second = strengths[order[0]], strengths[order[1]]
    if (order[1] - order[0]) % 4 == 2 and second > strongest * 0.75:
        return 2, strengths
    if strongest > second * 1.35:
        return 4, strengths
    return None, strengths


def swing(curve, beats, subdivisions):
    """Where the off-beat lands inside each beat division: 0.50 is straight, about 0.60–0.67 swung."""
    positions = []
    for start, end in zip(beats[:-1], beats[1:]):
        span = (end - start) / subdivisions
        for part in range(subdivisions // 2):
            left = start + span * part * 2
            first = int((left + span * 0.6) * RATE / HOP)
            last = int((left + span * 1.5) * RATE / HOP)
            if last <= first or last >= len(curve):
                continue
            window = curve[first:last]
            if window.max() > 0.15:
                positions.append((first + int(np.argmax(window))) * HOP / RATE - left)
                positions[-1] /= span * 2
    return float(np.median(positions)) if len(positions) >= 16 else None


def chroma(audio):
    """Pitch-class profile over time with Essentia's HPCP, the same profile its key detection uses, every ~46 ms."""
    import essentia.standard as algorithms
    window, spectrum, peaks = algorithms.Windowing(type='blackmanharris62'), algorithms.Spectrum(), algorithms.SpectralPeaks(orderBy='magnitude', magnitudeThreshold=1e-5, minFrequency=40, maxFrequency=5000, maxPeaks=60)
    profile = algorithms.HPCP(size=12, referenceFrequency=440, harmonics=8, bandPreset=True, minFrequency=40, maxFrequency=5000, weightType='cosine', nonLinear=False, windowSize=1.0)
    frames = []
    for frame in algorithms.FrameGenerator(audio, frameSize=4096, hopSize=HOP * 4, startFromZero=True):
        frequencies, magnitudes = peaks(spectrum(window(frame)))
        frames.append(profile(frequencies, magnitudes))
    # HPCP starts at A; Crate's rows start at C.
    result = np.roll(np.array(frames, dtype=np.float32), -3, axis=1)
    return result / (result.max(axis=1, keepdims=True) + 1e-9)


def png(path, pixels):
    """Writes an RGB uint8 array as a PNG with zlib alone."""
    height, width, _ = pixels.shape
    raw = b''.join(b'\x00' + pixels[row].tobytes() for row in range(height))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    with open(path, 'wb') as handle:
        handle.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))


def colors(values):
    """Dark purple through orange to pale yellow, like magma, for 0–1 values."""
    stops = np.array([[0, 0, 4], [59, 15, 112], [140, 41, 129], [222, 73, 104], [254, 159, 109], [252, 253, 191]], dtype=float)
    position = np.clip(values, 0, 1) * (len(stops) - 1)
    lower = np.floor(position).astype(int).clip(0, len(stops) - 2)
    fraction = (position - lower)[..., None]
    return (stops[lower] * (1 - fraction) + stops[lower + 1] * fraction).astype(np.uint8)


def resample_columns(image, width):
    """Averages time frames into a fixed number of columns."""
    edges = np.linspace(0, image.shape[1], width + 1).astype(int)
    return np.stack([image[:, edges[index]:max(edges[index + 1], edges[index] + 1)].mean(axis=1) for index in range(width)], axis=1)


def draw_spectrogram(path, magnitude, width=1400, height=360):
    frequencies = np.fft.rfftfreq(N_FFT, 1 / RATE)
    edges = np.geomspace(30, 16000, height + 1)
    rows = np.stack([magnitude[:, (frequencies >= low) & (frequencies < high)].mean(axis=1) if ((frequencies >= low) & (frequencies < high)).any()
                     else magnitude[:, np.argmin(np.abs(frequencies - low))] for low, high in zip(edges[:-1], edges[1:])])
    decibels = 20 * np.log10(resample_columns(rows, width) + 1e-6)
    top = np.percentile(decibels, 99.5)
    picture = colors((decibels - (top - 70)) / 70)[::-1]
    png(path, np.ascontiguousarray(picture))


def draw_chroma(path, pitch_classes, width=1400, row=20):
    # About half a second per column, so held notes and chord changes read as blocks rather than flicker.
    columns = max(16, min(width, len(pitch_classes) // 10))
    picture = resample_columns(pitch_classes.T, columns)
    picture = picture / (picture.max(axis=0, keepdims=True) + 1e-9)
    picture = np.repeat(picture, max(1, width // columns), axis=1)
    picture = colors(picture ** 1.5)[::-1]
    png(path, np.ascontiguousarray(np.repeat(picture, row, axis=0)))


def describe_energy(level, typical):
    difference = level - typical
    if difference > 3:
        return 'louder and fuller'
    if difference < -6:
        return 'mostly drops out'
    if difference < -3:
        return 'quieter and sparser'
    return 'about the same'


def study(audio, duration, bpm, key, key_strength, beats, detect_key, folder):
    """The listening report, the chips Recommend shows, and the paths of the two pictures."""
    magnitude = spectrum(audio)
    seconds_per_frame = HOP / RATE
    kick, snare, hats = flux(band(magnitude, 30, 150)), flux(band(magnitude, 1500, 5000)), flux(band(magnitude, 7000, 16000))
    beats = grid(beats, duration, bpm, kick + snare)
    lines, chips = [], []

    # Pulse and the snare's place in it.
    every, strengths = backbeat(at(beats, snare))
    if every == 2:
        lines.append(f'Pulse: snare on every second beat, a normal backbeat at {bpm:g} BPM.')
    elif every == 4:
        lines.append(f'Pulse: snare once every four beats, so it feels half-time, like {bpm / 2:g} BPM, on a {bpm:g} BPM grid.')
    else:
        lines.append(f'Pulse: {bpm:g} BPM; no steady backbeat found (the snare pattern varies or is buried).')
    density = float((at(np.concatenate([beats, (beats[:-1] + beats[1:]) / 2]), kick) > 0.35).mean()) if len(beats) > 1 else 0
    lines.append(f'Kick: lands on about {round(density * 100)}% of 8th-note positions ({"busy, bouncing" if density > 0.45 else "sparse, leaves room" if density < 0.22 else "moderate"}).')
    eighths, sixteenths = swing(hats, beats, 2), swing(hats, beats, 4)
    feel = [f'{name} off-beats at {value:.2f} of the way ({"straight" if value < 0.56 else "lightly swung" if value < 0.6 else "swung"})' for name, value in (('8th', eighths), ('16th', sixteenths)) if value]
    lines.append('Hi-hats: ' + ('; '.join(feel) if feel else 'not enough steady hats to judge swing') + '.')

    # How the energy moves, in 8-bar blocks.
    frame_rms = np.sqrt((magnitude ** 2).mean(axis=1))
    frequencies = np.fft.rfftfreq(N_FFT, 1 / RATE)
    centroid = (magnitude * frequencies).sum(axis=1) / (magnitude.sum(axis=1) + 1e-9)
    low_share = band(magnitude, 20, 150).sum(axis=1) / (magnitude.sum(axis=1) + 1e-9)
    bar_starts = beats[::4]
    blocks = []
    for index in range(0, len(bar_starts), 8):
        start = bar_starts[index]
        end = bar_starts[index + 8] if index + 8 < len(bar_starts) else duration
        first, last = int(start / seconds_per_frame), max(int(end / seconds_per_frame), int(start / seconds_per_frame) + 1)
        if last - first < 20:
            continue
        blocks.append({'bar': index + 1, 'start': start, 'level': float(20 * np.log10(frame_rms[first:last].mean() + 1e-9)),
                       'centroid': float(np.median(centroid[first:last])), 'low': float(low_share[first:last].mean()),
                       'kick': float(kick[first:last].mean()), 'hats': float(hats[first:last].mean())})
    typical = np.median([block['level'] for block in blocks]) if blocks else 0
    if blocks:
        lines.append('Energy by 8-bar block (bar counts assume 4 beats per bar from the first beat):')
        previous = None
        for block in blocks:
            parts = [describe_energy(block['level'], typical)]
            if block['kick'] < 0.02 and block['level'] < typical - 3:
                parts.append('no drums')
            parts.append(f'brightness {round(block["centroid"])} Hz')
            parts.append(f'low end {round(block["low"] * 100)}% of the sound')
            change = previous is not None and (abs(block['level'] - previous['level']) > 3 or abs(np.log2(block['centroid'] / previous['centroid'])) > 0.35)
            lines.append(f'  bar {block["bar"]} ({clock(block["start"])}): ' + ', '.join(parts) + (' ← section change' if change else ''))
            previous = block

    # Tonal center over time.
    lines.append(f'Key: {key or "unknown"}' + (f' (detection strength {key_strength:.2f}; above 0.6 is dependable)' if key_strength else '') + '.')
    if duration > 60 and detect_key:
        pieces, step = [], 30
        for start in np.arange(0, duration - 15, step):
            piece = audio[int(start * RATE):int((start + step) * RATE)]
            if len(piece) > RATE * 10 and np.abs(piece).max() > 1e-4:
                pieces.append((start, detect_key(piece)[0]))
        names = [name for _, name in pieces]
        if names and len(set(names)) > 1:
            lines.append('Key by 30-second stretch: ' + ', '.join(f'{clock(start)} {name}' for start, name in pieces) + '.')
        elif names:
            lines.append('The key holds steady from start to end.')
    pitch_classes = chroma(audio)
    loud = frame_rms[::4][:len(pitch_classes)]
    steady = pitch_classes[:len(loud)][loud > np.percentile(loud, 30)]
    if len(steady):
        profile = steady.mean(axis=0)
        strongest = [PITCHES[index] for index in np.argsort(profile)[::-1][:5]]
        lines.append(f'Most-used notes, strongest first: {", ".join(strongest)}.')

    # Overall color, for the chips.
    loudness = float(20 * np.log10(frame_rms.mean() + 1e-9))
    brightness = float(np.median(centroid[frame_rms > np.percentile(frame_rms, 30)])) if len(frame_rms) else 0
    minor = bool(key and key.endswith('m'))
    lines.append(f'Overall: median brightness {round(brightness)} Hz, {"heavy" if low_share.mean() > 0.35 else "moderate" if low_share.mean() > 0.18 else "light"} low end.')
    mood = 'Dark' if minor and brightness < 2600 else 'Moody' if minor else 'Bright' if brightness > 2200 else 'Warm'
    busy = (density > 0.4) + (np.mean(hats) > 0.08) + (every == 2)
    energy = 'High energy' if busy >= 2 else 'Laid back' if busy == 0 or every == 4 and density < 0.3 else 'Mid energy'
    chips = [mood, energy] + (['Half-time feel'] if every == 4 else [])

    spectrogram, pitch_chart = folder / 'beat-spectrogram.png', folder / 'beat-pitch-classes.png'
    draw_spectrogram(spectrogram, magnitude)
    draw_chroma(pitch_chart, pitch_classes)
    report = '\n'.join(lines)
    return {'report': report, 'chips': chips, 'loudness': loudness, 'images': [str(spectrogram), str(pitch_chart)]}
