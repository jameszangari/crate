import argparse
import json
import tempfile
from pathlib import Path
from types import SimpleNamespace

import backend


def main():
    parser = argparse.ArgumentParser(description='Download from YouTube with key/BPM filenames, or group mixes and vocals inside “80 Fm - Artist - Song” folders. Backups are mandatory when applying.')
    parser.add_argument('paths', nargs='*', help='Audio files or folders to scan recursively')
    parser.add_argument('--apply', action='store_true', help='Back up, tag, and rename after scanning. Without this, only preview.')
    parser.add_argument('--force', action='store_true', help='Analyze audio even when labels already exist')
    parser.add_argument('--sort', action='store_true', help='Also sort into category folders')
    parser.add_argument('--output', help='Parent directory for grouped song folders; defaults to source locations')
    parser.add_argument('--backup', help='Directory for verified run backups; defaults to Music/Crate Backups')
    parser.add_argument('--skip-uncertain', action='store_true', help='Leave files with warnings unchanged')
    parser.add_argument('--undo', metavar='MANIFEST', help='Undo one previous run by its backup manifest path')
    parser.add_argument('--tempo-min', type=float, default=85, help='Fold detected tempos into [N, 2N) BPM (default 85)')
    parser.add_argument('--no-verify', action='store_true', help='Skip checking released songs against the online catalog')
    parser.add_argument('--download', metavar='URL', nargs='+', help='Download links and name them “128 Am - Artist - Song”')
    parser.add_argument('--format', choices=['mp3', 'mp4', 'both'], default='mp3', help='Download format: mp3 audio, mp4 video, or both (default mp3)')
    parser.add_argument('--to', metavar='FOLDER', help='Download folder; defaults to ~/Downloads')
    arguments = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='crate-') as temporary:
        folder = Path(temporary)
        settings = SimpleNamespace(cancel=str(folder / 'cancel'), plan=str(folder / 'plan.json'), request=str(folder / 'request.json'), manifest=arguments.undo)
        if arguments.undo:
            backend.undo(settings)
            return
        if arguments.download:
            for url in arguments.download:
                backend.save_json(settings.request, {'url': url, 'format': arguments.format, 'output_directory': arguments.to, 'tempo_minimum': arguments.tempo_min, 'verify': not arguments.no_verify})
                backend.download(settings)
            return
        if not arguments.paths:
            parser.error('Provide one or more audio files or folders')
        backend.save_json(settings.request, {'paths': arguments.paths, 'force': arguments.force, 'organize': arguments.sort, 'skip_uncertain': arguments.skip_uncertain, 'output_directory': arguments.output, 'backup_directory': arguments.backup, 'tempo_minimum': arguments.tempo_min, 'verify': not arguments.no_verify})
        backend.scan(settings)
        plan = json.loads(Path(settings.plan).read_text())
        for record in plan['records']:
            status = ' [REVIEW]' if record['warnings'] else ''
            print(f"{Path(record['source']).name}  →  {record['destination']}{status}", flush=True)
        if arguments.apply:
            backend.apply(settings)
        else:
            print('\nPreview only. Add --apply to create a verified backup and apply these changes.')


if __name__ == '__main__':
    main()
