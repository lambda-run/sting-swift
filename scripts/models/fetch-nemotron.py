#!/usr/bin/env python3
"""Install the pinned local diarizer. Downloads weights only; never uploads audio."""
import argparse
import json
import pathlib
from model_downloads import fetch, relative_path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', type=pathlib.Path, help='Reuse a previously downloaded model directory')
    parser.add_argument('--offline', action='store_true', help='Fail rather than access the network')
    args = parser.parse_args()
    root = pathlib.Path(__file__).resolve().parents[2]
    manifest = json.loads(pathlib.Path(__file__).with_name('nemotron-manifest.json').read_text())
    destination = root / '.models/nemotron-3'
    for item in manifest['files']:
        remote = item['path']
        relative = relative_path(remote.removeprefix('monolithic/v2/'))
        fetch(
            f"https://huggingface.co/{manifest['repository']}/resolve/{manifest['revision']}/{remote}",
            destination / relative, item,
            cached=args.cache / relative if args.cache else None, offline=args.offline)
    (destination / 'source.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(destination)


if __name__ == '__main__':
    main()
