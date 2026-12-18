import argparse
import datetime
import hashlib
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import sysconfig
import time
from pathlib import Path


HERE = Path(__file__).resolve().parent
# Built for the Mac running this Python: arm64 from .venv, Intel from .venv-x86_64 (`npm run build:intel`). FFmpeg,
# ffprobe and Deno, and for Intel SDL2, come from .tools/<arch>/ (tools.py), as Homebrew's need the building Mac's macOS.
ARCH = platform.machine()
TOOLS = HERE / '.tools' / ARCH
# The oldest macOS each build runs on: Intel Macs stop at 12 more often; on Apple silicon, essentia needs 15.
MACOS = '12.0' if ARCH == 'x86_64' else '15.0'


def tool(name):
    return TOOLS / name if (TOOLS / name).exists() else Path(shutil.which(name)).resolve()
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
            prefix = match[1].replace('@loader_path', str(original.parent)).replace('@executable_path', str(tool('ffmpeg').parent))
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
    originals = [tool(name) for name in ['ffmpeg', 'ffprobe', 'deno']]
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


def newer_than(app, macos):
    """Every binary in the app that asks for a newer macOS than the build promises."""
    floor = tuple(int(part) for part in macos.split('.'))
    found = []
    for path in app.rglob('*'):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open('rb') as stream:
            if stream.read(4) not in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe'):
                continue
        commands = run('/usr/bin/otool', '-l', path)
        versions = re.findall(r'(?:minos|cmd LC_VERSION_MIN_MACOSX\n\s+cmdsize \d+\n\s+version) (\d+(?:\.\d+)*)', commands)
        if any(tuple(int(part) for part in version.split('.')) > floor for version in versions):
            found.append(str(path.relative_to(app)))
    return found


def dev_stamp():
    """Which local build this is, for the DEV tag in the app, so a test is never run on a stale build. release.py sets
    RELEASE_BUILD, and releases carry no stamp."""
    if os.environ.get('RELEASE_BUILD'):
        return {}
    stamp = {'CrateDevBuild': True, 'CrateBuildDate': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')}

    def git(*arguments):
        return subprocess.run(['git', '-C', HERE, *arguments], capture_output=True, text=True, check=True).stdout.strip()

    try:
        stamp['CrateBuildCommit'] = git('rev-parse', '--short', 'HEAD')
        stamp['CrateBuildBranch'] = git('branch', '--show-current')
        # The committed Crate.app is build output, refreshed by every build, so it doesn't count as a change.
        stamp['CrateBuildDirty'] = bool(git('status', '--porcelain', '--', '.', ':(exclude)Crate.app'))
    except (OSError, subprocess.CalledProcessError):
        pass
    return stamp


def describe(info):
    if not info.get('CrateDevBuild'):
        return f"{info['CFBundleShortVersionString']} release"
    commit = info.get('CrateBuildCommit', 'unknown commit') + ('-dirty' if info.get('CrateBuildDirty') else '')
    return f"{info['CFBundleShortVersionString']} dev, {info.get('CrateBuildBranch') or '?'} {commit}, built {info['CrateBuildDate']}"


def main():
    os.environ['PYTHONDONTWRITEBYTECODE'] = '1'
    parser = argparse.ArgumentParser()
    parser.add_argument('--install', action='store_true')
    arguments = parser.parse_args()
    if ARCH == 'x86_64' and arguments.install:
        raise SystemExit('The Intel build is for other Macs; install the Apple silicon one here')
    build = HERE / 'build' / ('intel' if ARCH == 'x86_64' else '')
    app = build / 'Crate.app'
    if app.exists():
        shutil.rmtree(app)
    resources = app / 'Contents/Resources'
    executable = app / 'Contents/MacOS'
    resources.mkdir(parents=True)
    executable.mkdir(parents=True)
    run('/usr/bin/xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', '-O', '-target', f'{ARCH}-apple-macos{MACOS}', '-framework', 'AppKit', '-framework', 'SwiftUI', '-framework', 'UserNotifications', HERE / 'App.swift', HERE / 'Compat.swift', HERE / 'Recommend.swift', HERE / 'Updater.swift', '-o', executable / 'Crate')
    print('Built native application', flush=True)
    runtime = resources / 'runtime'
    shutil.copytree(sys.base_prefix, runtime, symlinks=True, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
    site = runtime / 'lib/python3.11/site-packages'
    shutil.copytree(sysconfig.get_paths()['purelib'], site, dirs_exist_ok=True, symlinks=True, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
    shutil.rmtree(site / 'onnx/backend/test', ignore_errors=True)  # 40 MB of test data, on Intel only
    # The Intel essentia wheel leaves out the SDL2 its SDL 1.2 layer needs; without it, importing essentia hangs on a
    # hidden error dialog.
    essentia_libraries = site / 'essentia/.dylibs'
    if (essentia_libraries / 'libSDL-1.2.0.dylib').exists() and not (essentia_libraries / 'libSDL2-2.0.0.dylib').exists():
        shutil.copy2(TOOLS / 'libSDL2-2.0.0.dylib', essentia_libraries / 'libSDL2-2.0.0.dylib')
    for filename in ['backend.py', 'vocals.py', 'listen.py', 'recommend.py', 'cli.py', 'README.md', 'requirements.txt']:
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
    info = {'CFBundleName': 'Crate', 'CFBundleDisplayName': 'Crate', 'CFBundleIdentifier': BUNDLE_ID, 'CFBundleVersion': VERSION, 'CFBundleShortVersionString': VERSION, 'CFBundleExecutable': 'Crate', 'CFBundlePackageType': 'APPL', 'CFBundleIconFile': 'Crate', 'LSMinimumSystemVersion': MACOS, 'NSHighResolutionCapable': True, 'NSPrincipalClass': 'NSApplication', 'CFBundleDocumentTypes': [{'CFBundleTypeName': 'Audio files and folders', 'CFBundleTypeRole': 'Viewer', 'LSHandlerRank': 'Alternate', 'LSItemContentTypes': ['public.audio', 'public.mpeg-4', 'public.folder']}], 'NSHumanReadableCopyright': 'Local audio utility. Includes open-source yt-dlp, Deno, Essentia, Beat This!, ONNX Runtime, Mutagen, Python, NumPy, and FFmpeg; see bundled notices.', **UPDATES}
    info.update(dev_stamp())
    with (app / 'Contents/Info.plist').open('wb') as stream:
        plistlib.dump(info, stream)
    print(run(runtime / 'bin/python3', resources / 'backend.py', 'check'), flush=True)
    too_new = newer_than(app, MACOS)
    if too_new:
        raise RuntimeError(f'These need a newer macOS than {MACOS}: ' + ', '.join(too_new[:10]))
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
        print('Build:', describe(info), flush=True)
        if was_running:
            # `open` hands our environment to the app. Run from a coding tool, that marks Crate as one of
            # the tool's own processes, and the tool kills it when it tidies up. Start it clean instead.
            clean = {name: os.environ[name] for name in ('HOME', 'USER', 'LOGNAME', 'TMPDIR') if name in os.environ}
            subprocess.run(['/usr/bin/open', destination], check=True, env={**clean, 'PATH': '/usr/bin:/bin:/usr/sbin:/sbin'})
            print('Reopened Crate', flush=True)
    else:
        print('Built:', app, flush=True)


if __name__ == '__main__':
    main()
