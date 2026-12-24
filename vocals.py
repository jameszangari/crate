"""Acapellas: runs UVR's MDX-Net “Inst HQ 3” model with onnxruntime the way Ultimate Vocal Remover does,
so a song's vocals come out as they would from UVR, without UVR or PyTorch.

The model predicts the instrumental; the vocals are the band-limited mix minus that prediction scaled by
the model's compensation, as UVR computes its secondary stem."""
import hashlib
import os
import platform
import shutil
import tempfile
import time
import urllib.request
from pathlib import Path

import numpy as np

MODEL_NAME = 'UVR-MDX-NET-Inst_HQ_3.onnx'
MODEL_URL = 'https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/' + MODEL_NAME
MODEL_SHA256 = '317554b07fe1ea5279a77f2b1520a41ea4b93432560c4ffd08792c30fddf9adc'
MODEL_SIZE = 66759214
# UVR's model_data.json entry for this model (keyed by an MD5 of its last 10 MB) and UVR's default MDX-Net overlap.
N_FFT, HOP, DIM_F, DIM_T, COMPENSATE, OVERLAP = 6144, 1024, 3072, 256, 1.022, 0.5
RATE = 44100
UVR_APPS = [Path('/Applications/Ultimate Vocal Remover.app'), Path.home() / 'Applications/Ultimate Vocal Remover.app']


def crate_model(support):
    return Path(support) / 'models' / MODEL_NAME


def find_model(support):
    """Crate's own copy, or the one an installed Ultimate Vocal Remover already has; None if neither is there."""
    candidates = [crate_model(support)] + [app / 'Contents/Resources/models/MDX_Net_Models' / MODEL_NAME for app in UVR_APPS]
    for candidate in candidates:
        try:
            if candidate.is_file() and candidate.stat().st_size == MODEL_SIZE:
                return candidate
        except OSError:
            continue
    return None


def download_model(support, progress, cancelled):
    """Fetches the model once into Crate's support folder, verified by its SHA-256 before it is kept."""
    target = crate_model(support)
    target.parent.mkdir(parents=True, exist_ok=True)
    descriptor, name = tempfile.mkstemp(prefix='.download-', dir=target.parent)
    os.close(descriptor)
    partial = Path(name)
    try:
        request = urllib.request.Request(MODEL_URL, headers={'User-Agent': 'Crate/2.0 (personal music organizer)'})
        digest = hashlib.sha256()
        done = 0
        with urllib.request.urlopen(request, timeout=60) as response, partial.open('wb') as output:
            total = int(response.headers.get('Content-Length') or MODEL_SIZE)
            while chunk := response.read(1024 * 1024):
                cancelled()
                output.write(chunk)
                digest.update(chunk)
                done += len(chunk)
                progress(done, total)
        if digest.hexdigest() != MODEL_SHA256:
            raise RuntimeError('The vocal remover download was damaged. Try again.')
        os.replace(partial, target)
        return target
    finally:
        partial.unlink(missing_ok=True)


_WINDOW = np.hanning(N_FFT + 1)[:-1].astype(np.float32)  # periodic Hann, as torch.hann_window
_TRIM = N_FFT // 2
CHUNK = HOP * (DIM_T - 1)


def _stft(waves):
    """(channels, CHUNK) audio → (channels, DIM_F, DIM_T) complex frames, as torch.stft with center=True."""
    padded = np.pad(waves, ((0, 0), (_TRIM, _TRIM)), mode='reflect')
    frames = np.lib.stride_tricks.sliding_window_view(padded, N_FFT, axis=-1)[:, ::HOP][:, :DIM_T]
    return np.fft.rfft(frames * _WINDOW, axis=-1).transpose(0, 2, 1)[:, :DIM_F]


def _istft(spectrum):
    """Inverse of _stft, with the cut-off bins zeroed, as torch.istft with center=True."""
    channels = spectrum.shape[0]
    full = np.zeros((channels, N_FFT // 2 + 1, DIM_T), dtype=np.complex64)
    full[:, :DIM_F] = spectrum
    frames = np.fft.irfft(full.transpose(0, 2, 1), n=N_FFT, axis=-1) * _WINDOW
    length = N_FFT + HOP * (DIM_T - 1)
    output = np.zeros((channels, length), dtype=np.float32)
    norm = np.zeros(length, dtype=np.float32)
    square = _WINDOW ** 2
    for index in range(DIM_T):
        start = index * HOP
        output[:, start:start + N_FFT] += frames[:, index]
        norm[start:start + N_FFT] += square
    return (output / np.maximum(norm, 1e-8))[:, _TRIM:_TRIM + CHUNK]


def _to_model(spectrum):
    """(2, F, T) complex → (1, 4, F, T) as UVR orders it: left real, left imaginary, right real, right imaginary."""
    return np.stack([spectrum.real, spectrum.imag], axis=1).reshape(1, 4, DIM_F, DIM_T).astype(np.float32)


def _from_model(tensor):
    pairs = tensor.reshape(2, 2, DIM_F, DIM_T)
    return pairs[:, 0] + 1j * pairs[:, 1]


def _for_intel_gpu(model_path):
    """The model with the operations Core ML turns down rewritten as ones it takes, with the same result. As it comes,
    onnxruntime splits it into 28 pieces, and passing audio between them costs more than the graphics card saves.
    MatMul becomes a 1×1 convolution over frequency; the 2×2 ConvTranspose a 1×1 convolution and a DepthToSpace."""
    import onnx
    from onnx import helper, numpy_helper
    model = onnx.load(str(model_path))
    graph = model.graph
    for value in [*graph.input, *graph.output]:
        value.type.tensor_type.shape.dim[0].dim_value = 1
    weights = {item.name: item for item in graph.initializer}
    plain = {'kernel_shape': [1, 1], 'strides': [1, 1], 'pads': [0, 0, 0, 0], 'dilations': [1, 1], 'group': 1}
    nodes, added, replaced = [], [], set()

    def constant(name, array):
        added.append(numpy_helper.from_array(np.ascontiguousarray(array), name))
        return name

    for node in graph.node:
        result = node.output[0]
        if node.op_type == 'MatMul':
            source, weight = node.input
            kernel = numpy_helper.to_array(weights[weight]).T[:, :, None, None]
            nodes += [helper.make_node('Transpose', [source], [result + '_in'], perm=[0, 3, 2, 1]),
                      helper.make_node('Conv', [result + '_in', constant(result + '_weight', kernel)], [result + '_out'], **plain),
                      helper.make_node('Transpose', [result + '_out'], [result], perm=[0, 3, 2, 1])]
            replaced.add(weight)
        elif node.op_type == 'ConvTranspose':
            source, weight, bias = node.input
            kernel = numpy_helper.to_array(weights[weight])
            attributes = {item.name: helper.get_attribute_value(item) for item in node.attribute}
            if kernel.shape[2:] != (2, 2) or list(attributes['strides']) != [2, 2] or any(attributes.get('pads', [])):
                raise ValueError('Not the model this rewrite is for')
            kernel = kernel.transpose(2, 3, 1, 0).reshape(-1, kernel.shape[0])[:, :, None, None]
            nodes += [helper.make_node('Conv', [source, constant(result + '_weight', kernel), constant(result + '_bias', np.tile(numpy_helper.to_array(weights[bias]), 4))], [result + '_in'], **plain),
                      helper.make_node('DepthToSpace', [result + '_in'], [result], blocksize=2, mode='DCR')]
            replaced |= {weight, bias}
        else:
            nodes.append(node)
    kept = [item for item in graph.initializer if item.name not in replaced] + added
    del graph.initializer[:], graph.node[:], graph.value_info[:]
    graph.initializer.extend(kept)
    graph.node.extend(nodes)
    return model.SerializeToString()


class _IntelSession:
    """Runs the model on an Intel Mac's graphics card when that is faster there and agrees with the processor, which
    the first part of the song that isn't silent decides. Any trouble with the graphics card means the processor."""

    def __init__(self, model_path, options):
        import onnxruntime
        self.processor = onnxruntime.InferenceSession(str(model_path), options, providers=['CPUExecutionProvider'])
        self.graphics = None
        self.decided = False
        try:
            if 'CoreMLExecutionProvider' in onnxruntime.get_available_providers():
                self.graphics = onnxruntime.InferenceSession(_for_intel_gpu(model_path), options, providers=['CoreMLExecutionProvider', 'CPUExecutionProvider'])
        except Exception:
            self.graphics = None

    def get_inputs(self):
        return self.processor.get_inputs()

    def run(self, names, inputs):
        if self.graphics is None:
            return self.processor.run(names, inputs)
        try:
            if self.decided:
                result = self.graphics.run(names, inputs)
                if np.isfinite(result[0]).all():
                    return result
                raise RuntimeError('The graphics card gave an unusable result')
            if not any(np.any(value) for value in inputs.values()):
                return self.processor.run(names, inputs)
            self.graphics.run(names, inputs)  # the first run also sets the card up, so it isn't timed
            started = time.perf_counter()
            result = self.graphics.run(names, inputs)
            graphics = time.perf_counter() - started
        except Exception:
            self.graphics = None
            return self.processor.run(names, inputs)
        started = time.perf_counter()
        expected = self.processor.run(names, inputs)
        processor = time.perf_counter() - started
        error = float(np.mean((result[0] - expected[0]) ** 2))
        # Within 30 dB, where the half-precision graphics card lands near 48; a NaN fails this too.
        agrees = error <= float(np.mean(expected[0] ** 2)) / 1000
        if not agrees or graphics >= processor:
            self.graphics = None
        self.decided = True
        return expected


def session(model_path):
    import onnxruntime
    options = onnxruntime.SessionOptions()
    options.log_severity_level = 3
    if platform.machine() == 'x86_64':
        return _IntelSession(model_path, options)
    if 'CoreMLExecutionProvider' not in onnxruntime.get_available_providers():
        return onnxruntime.InferenceSession(str(model_path), options, providers=['CPUExecutionProvider'])
    # As an ML program on the graphics card the model runs about 3.5 times as fast as Core ML's default
    # (a 3-minute song in 6 s instead of 23 s on an M4 Max) with the same vocals, 57 dB apart.
    # The Neural Engine is several times slower for this model, so it is left out.
    for coreml in ({'ModelFormat': 'MLProgram', 'MLComputeUnits': 'CPUAndGPU'}, {}):
        try:
            return onnxruntime.InferenceSession(str(model_path), options, providers=[('CoreMLExecutionProvider', coreml), 'CPUExecutionProvider'])
        except Exception:
            continue
    return onnxruntime.InferenceSession(str(model_path), options, providers=['CPUExecutionProvider'])


def separate(mix, model, progress=None, cancelled=None):
    """(2, samples) float32 stereo at 44.1 kHz → (2, samples) vocals."""
    samples = mix.shape[-1]
    generated = CHUNK - 2 * _TRIM
    pad = generated + _TRIM - samples % generated
    mixture = np.concatenate([np.zeros((2, _TRIM), np.float32), mix, np.zeros((2, pad), np.float32)], axis=1)
    step = int((1 - OVERLAP) * CHUNK)
    instrumental = np.zeros_like(mixture)
    band_limited = np.zeros_like(mixture)
    divider = np.zeros(mixture.shape[-1], np.float32)
    starts = list(range(0, mixture.shape[-1], step))
    name = model.get_inputs()[0].name
    for count, start in enumerate(starts, 1):
        if cancelled:
            cancelled()
        end = min(start + CHUNK, mixture.shape[-1])
        part = mixture[:, start:end]
        if part.shape[-1] < CHUNK:
            part = np.pad(part, ((0, 0), (0, CHUNK - part.shape[-1])))
        window = np.hanning(end - start).astype(np.float32)
        spectrum = _stft(part)
        spectrum[:, :3] = 0
        predicted = _from_model(model.run(None, {name: _to_model(spectrum)})[0])
        instrumental[:, start:end] += _istft(predicted)[:, :end - start] * window
        band_limited[:, start:end] += _istft(spectrum)[:, :end - start] * window
        divider[start:end] += window
        if progress:
            progress(count, len(starts))
    divider = np.maximum(divider, 1e-8)
    instrumental = (instrumental / divider)[:, _TRIM:_TRIM + samples]
    band_limited = (band_limited / divider)[:, _TRIM:_TRIM + samples]
    return band_limited - instrumental * COMPENSATE


def make_acapella(source, target, model_path, ffmpeg, progress=None, cancelled=None):
    """Writes the vocals of source to target as a 320 kbps MP3 (or WAV/FLAC/AIFF by target's extension)."""
    import subprocess
    raw = subprocess.run([ffmpeg, '-v', 'error', '-i', str(source), '-f', 'f32le', '-ac', '2', '-ar', str(RATE), '-'], capture_output=True, check=True).stdout
    mix = np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).T.copy()
    if mix.shape[-1] == 0:
        raise RuntimeError(f'No audio in {Path(source).name}')
    vocals = separate(mix, session(model_path), progress, cancelled)
    peak = float(np.max(np.abs(vocals))) if vocals.size else 0
    if peak > 1:
        vocals /= peak
    target = Path(target)
    codec = {'.mp3': ['-c:a', 'libmp3lame', '-b:a', '320k'], '.wav': ['-c:a', 'pcm_s16le'], '.aiff': ['-c:a', 'pcm_s16be'], '.aif': ['-c:a', 'pcm_s16be'], '.flac': ['-c:a', 'flac']}.get(target.suffix.lower(), ['-c:a', 'libmp3lame', '-b:a', '320k'])
    descriptor, name = tempfile.mkstemp(prefix='.crate-', suffix=target.suffix or '.mp3', dir=target.parent)
    os.close(descriptor)
    partial = Path(name)
    try:
        subprocess.run([ffmpeg, '-v', 'error', '-y', '-f', 'f32le', '-ac', '2', '-ar', str(RATE), '-i', '-', *codec, str(partial)], input=vocals.T.astype(np.float32).tobytes(), check=True, capture_output=True)
        shutil.move(partial, target)
    finally:
        partial.unlink(missing_ok=True)
    return target
