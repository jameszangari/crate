import argparse
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import sys
import sysconfig
import time
from pathlib import Path


HERE = Path(__file__).resolve().parent
BUNDLE_ID = 'local.jameszangari.Crate'
VERSION = (HERE / 'VERSION').read_text().strip()
# Updater.swift checks this repository's releases and installs only builds signed by this team.
UPDATES = {'UpdateRepository': 'jameszangari/crate', 'UpdateTeamID': 'WNZ8H4UHQE'}


def run(*arguments):
    return subprocess.check_output([str(argument) for argument in arguments], stderr=subprocess.STDOUT).decode()


def dependencies(path):
    output = run('/usr/bin/otool', '-L', path)
    return [line.strip().split(' (')[0] for line in output.splitlines()[1:] if line.strip()]


def resolve_dependency(dependency, original):
    if dependency.startswith('/System/') or dependency.startswith('/usr/lib/'):
        return None
    if dependency.startswith('@loader_path/'):
        return (original.parent / dependency.removeprefix('@loader_path/')).resolve()
    if dependency.startswith('@rpath/'):
        suffix = dependency.removeprefix('@rpath/')
        search = [original.parent, original.parent.parent / 'lib']
        load_commands = run('/usr/bin/otool', '-l', original)
        for match in re.finditer(r'cmd LC_RPATH\s+cmdsize \d+\s+path (.+?) \(offset', load_commands):
            prefix = match[1].replace('@loader_path', str(original.parent)).replace('@executable_path', str(Path(shutil.which('ffmpeg')).resolve().parent))
            search.append(Path(prefix))
        for parent in search:
            candidate = parent / suffix
            if candidate.exists():
                return candidate.resolve()
        raise RuntimeError(f'Cannot resolve {dependency} required by {original}')
    if dependency.startswith('/'):
        return Path(dependency).resolve()
    raise RuntimeError(f'Unsupported dynamic dependency: {dependency}')


def bundle_audio_tools(resources):
    tools = resources / 'tools'
    libraries = tools / 'lib'
    libraries.mkdir(parents=True)
    originals = [Path(shutil.which(name)).resolve() for name in ['ffmpeg', 'ffprobe', 'deno']]
    queue = list(originals)
    graph = {}
    outputs = {}
    by_name = {}
    while queue:
        original = queue.pop(0)
        if original in graph:
            continue
        graph[original] = []
        output = tools / original.name if original in originals else libraries / original.name
        if output.name in by_name and by_name[output.name] != original:
            if hashlib.sha256(original.read_bytes()).digest() != hashlib.sha256(by_name[output.name].read_bytes()).digest():
                raise RuntimeError(f'Conflicting library filenames: {output.name}')
        by_name[output.name] = original
        outputs[original] = output
        shutil.copy2(original, output)
        output.chmod(output.stat().st_mode | 0o200)
        for dependency in dependencies(original):
            resolved = resolve_dependency(dependency, original)
            if resolved is not None and resolved != original:
                graph[original].append((dependency, resolved))
                queue.append(resolved)
    for original, output in outputs.items():
        subprocess.run(['/usr/bin/codesign', '--remove-signature', str(output)], capture_output=True)
        changes = []
        for old, dependency in graph[original]:
            replacement = '@loader_path/' + ('lib/' if output.parent == tools else '') + outputs[dependency].name
            changes += ['-change', old, replacement]
        if output.suffix == '.dylib':
            changes += ['-id', '@loader_path/' + output.name]
        if changes:
            run('/usr/bin/install_name_tool', *changes, output)
        run('/usr/bin/codesign', '--force', '--sign', '-', output)
    (resources / 'FFmpeg-build.txt').write_text(run(tools / 'ffmpeg', '-version') + '\n' + run(tools / 'ffmpeg', '-L'))
    print(f'Bundled audio tools, Deno, and {len(outputs) - 3} dynamic libraries', flush=True)


def running(app, executable='Crate'):
    return subprocess.run(['/usr/bin/pgrep', '-f', str(app / 'Contents/MacOS' / executable)], capture_output=True).returncode == 0


def quit_app(app):
    """Quits the installed app if it is running, so it can be replaced; returns whether it was."""
    if not running(app):
        return False
    subprocess.run(['/usr/bin/osascript', '-e', f'tell application id "{BUNDLE_ID}" to quit'], capture_output=True)
    for _ in range(50):
        if not running(app):
            return True
        time.sleep(0.2)
    raise RuntimeError('Quit Crate and run the install again')


def main():
    os.environ['PYTHONDONTWRITEBYTECODE'] = '1'
    parser = argparse.ArgumentParser()
    parser.add_argument('--install', action='store_true')
    arguments = parser.parse_args()
    build = HERE / 'build'
    app = build / 'Crate.app'
    if app.exists():
        shutil.rmtree(app)
    resources = app / 'Contents/Resources'
    executable = app / 'Contents/MacOS'
    resources.mkdir(parents=True)
    executable.mkdir(parents=True)
    run('/usr/bin/xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', '-O', '-target', 'arm64-apple-macos14.0', '-framework', 'AppKit', '-framework', 'SwiftUI', HERE / 'App.swift', HERE / 'Updater.swift', '-o', executable / 'Crate')
    print('Built native application', flush=True)
    runtime = resources / 'runtime'
    shutil.copytree(sys.base_prefix, runtime, symlinks=True, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
    site = runtime / 'lib/python3.11/site-packages'
    shutil.copytree(sysconfig.get_paths()['purelib'], site, dirs_exist_ok=True, symlinks=True, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
    for filename in ['backend.py', 'cli.py', 'README.md', 'requirements.txt']:
        shutil.copy2(HERE / filename, resources / filename)
    shutil.copytree(HERE / 'models', resources / 'models')
    launcher = executable / 'crate-cli'
    launcher.write_text('#!/bin/sh\nAPP_CONTENTS="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"\nexport PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1\nexec "$APP_CONTENTS/Resources/runtime/bin/python3" "$APP_CONTENTS/Resources/cli.py" "$@"\n')
    launcher.chmod(0o755)
    bundle_audio_tools(resources)
    iconset = build / 'Crate.iconset'
    iconset.mkdir(exist_ok=True)
    run('/usr/bin/xcrun', 'swiftc', '-framework', 'AppKit', HERE / 'Icon.swift', '-o', build / 'make-icon')
    run(build / 'make-icon', build / 'icon.png')
    for size in [16, 32, 128, 256, 512]:
        for retina in [False, True]:
            pixels = size * (2 if retina else 1)
            name = f'icon_{size}x{size}' + ('@2x' if retina else '') + '.png'
            run('/usr/bin/sips', '-z', pixels, pixels, build / 'icon.png', '--out', iconset / name)
    run('/usr/bin/iconutil', '-c', 'icns', iconset, '-o', resources / 'Crate.icns')
    info = {'CFBundleName': 'Crate', 'CFBundleDisplayName': 'Crate', 'CFBundleIdentifier': BUNDLE_ID, 'CFBundleVersion': VERSION, 'CFBundleShortVersionString': VERSION, 'CFBundleExecutable': 'Crate', 'CFBundlePackageType': 'APPL', 'CFBundleIconFile': 'Crate', 'LSMinimumSystemVersion': '14.0', 'NSHighResolutionCapable': True, 'NSPrincipalClass': 'NSApplication', 'CFBundleDocumentTypes': [{'CFBundleTypeName': 'Audio files and folders', 'CFBundleTypeRole': 'Viewer', 'LSHandlerRank': 'Alternate', 'LSItemContentTypes': ['public.audio', 'public.mpeg-4', 'public.folder']}], 'NSHumanReadableCopyright': 'Local audio utility. Includes open-source yt-dlp, Deno, Essentia, Beat This!, ONNX Runtime, Mutagen, Python, NumPy, and FFmpeg; see bundled notices.', **UPDATES}
    with (app / 'Contents/Info.plist').open('wb') as stream:
        plistlib.dump(info, stream)
    print(run(runtime / 'bin/python3', resources / 'backend.py', 'check'), flush=True)
    run('/usr/bin/codesign', '--force', '--deep', '--sign', '-', app)
    run('/usr/bin/codesign', '--verify', '--deep', '--strict', app)
    if arguments.install:
        destination = Path.home() / 'Applications/Crate.app'
        destination.parent.mkdir(exist_ok=True)
        was_running = quit_app(destination)
        if destination.exists():
            existing_info = plistlib.loads((destination / 'Contents/Info.plist').read_bytes())
            if existing_info.get('CFBundleIdentifier') != info['CFBundleIdentifier']:
                raise RuntimeError('An unrelated app occupies the installation path')
            shutil.rmtree(destination)
        run('/usr/bin/ditto', app, destination)
        run('/usr/bin/codesign', '--verify', '--deep', '--strict', destination)
        print('Installed:', destination, flush=True)
        if was_running:
            run('/usr/bin/open', destination)
            print('Reopened Crate', flush=True)
    else:
        print('Built:', app, flush=True)


if __name__ == '__main__':
    main()
