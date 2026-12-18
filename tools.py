"""Gets the tools a build bundles, made for older macOS rather than for the Mac building them (Homebrew's are).
`python tools.py arm64`: FFmpeg, ffprobe and Deno for Apple silicon in .tools/arm64/.
`python tools.py x86_64`: for Intel, on macOS 12 or later: an Intel Python with Crate's packages in .venv-x86_64,
and Intel FFmpeg, ffprobe, Deno and SDL2 in .tools/x86_64/.
Run by `npm run build` and `npm run build:intel` before build.py, which checks every bundled binary's macOS."""
import json
import sys
import os
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile
from pathlib import Path


HERE = Path(__file__).resolve().parent
TOOLS = HERE / '.tools' / (sys.argv[1] if len(sys.argv) > 1 else 'x86_64')
VENV = HERE / '.venv-x86_64'
DENO = '2.9.8'
SDL2 = '2.32.10'
# The oldest macOS the Intel build runs on; build.py checks every bundled binary against it.
MACOS = '12.0'


def download(url, destination):
    request = urllib.request.Request(url, headers={'User-Agent': 'crate-build'})
    with urllib.request.urlopen(request, timeout=120) as response, open(destination, 'wb') as stream:
        shutil.copyfileobj(response, stream)


def unzip_one(url, name):
    with tempfile.TemporaryDirectory() as folder:
        archive = Path(folder) / 'download.zip'
        download(url, archive)
        with zipfile.ZipFile(archive) as opened:
            opened.extract(name, folder)
        shutil.move(Path(folder) / name, TOOLS / name)
    (TOOLS / name).chmod(0o755)


def ffmpeg(name):
    # Static builds of the current release, which need no libraries of their own: Intel from evermeet.cx, Apple
    # silicon from Martin Riedl's build server (both run on macOS 12).
    if TOOLS.name == 'arm64':
        return unzip_one(f'https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/{name}.zip', name)
    with urllib.request.urlopen(urllib.request.Request(f'https://evermeet.cx/ffmpeg/info/{name}/release', headers={'User-Agent': 'crate-build'}), timeout=30) as response:
        unzip_one(json.load(response)['download']['zip']['url'], name)


def sdl2():
    """The Intel essentia wheel ships SDL 1.2's compatibility layer without the SDL2 it loads, and that layer shows an
    error dialog and waits forever when SDL2 is missing, so importing essentia hangs. SDL's own release has it."""
    with tempfile.TemporaryDirectory() as folder:
        image = Path(folder) / 'SDL2.dmg'
        download(f'https://github.com/libsdl-org/SDL/releases/download/release-{SDL2}/SDL2-{SDL2}.dmg', image)
        mount = Path(folder) / 'mount'
        subprocess.run(['/usr/bin/hdiutil', 'attach', '-nobrowse', '-readonly', '-mountpoint', mount, image], check=True, capture_output=True)
        try:
            binary = TOOLS / 'libSDL2-2.0.0.dylib'
            subprocess.run(['/usr/bin/lipo', mount / 'SDL2.framework/Versions/A/SDL2', '-thin', 'x86_64', '-output', binary], check=True)
        finally:
            subprocess.run(['/usr/bin/hdiutil', 'detach', mount], check=True, capture_output=True)
    subprocess.run(['/usr/bin/install_name_tool', '-id', '@loader_path/libSDL2-2.0.0.dylib', binary], check=True, capture_output=True)
    subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-', binary], check=True, capture_output=True)


def main():
    TOOLS.mkdir(parents=True, exist_ok=True)
    for name in ['ffmpeg', 'ffprobe']:
        if not (TOOLS / name).exists():
            ffmpeg(name)
    if not (TOOLS / 'deno').exists():
        unzip_one(f'https://github.com/denoland/deno/releases/download/v{DENO}/deno-{"aarch64" if TOOLS.name == "arm64" else "x86_64"}-apple-darwin.zip', 'deno')
    if TOOLS.name == 'arm64':
        print('Apple silicon tools ready', flush=True)
        return
    if not (TOOLS / 'libSDL2-2.0.0.dylib').exists():
        sdl2()
    if not (VENV / 'bin/python').exists():
        subprocess.run(['uv', 'venv', '--python', 'cpython-3.11-macos-x86_64-none', VENV], check=True)
    subprocess.run(['uv', 'pip', 'install', '--quiet', '--python', VENV / 'bin/python', '--python-platform', 'x86_64-apple-darwin', '--reinstall', '-r', HERE / 'requirements.txt'],
                   check=True, env={**os.environ, 'MACOSX_DEPLOYMENT_TARGET': MACOS})
    for path in TOOLS.iterdir():
        subprocess.run(['/usr/bin/lipo', path, '-verify_arch', 'x86_64'], check=True)
    print('Intel tools ready', flush=True)


if __name__ == '__main__':
    main()
