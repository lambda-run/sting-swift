#!/usr/bin/env python3
"""Measure real Sting launches against private, disposable workspace copies."""
import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import statistics
import subprocess
import tempfile
import time


def collect_output(process, timeout=30, grace=5):
    """Stop and reap only this profile run's process group on timeout."""
    try:
        return process.communicate(timeout=timeout)[1]
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            return process.communicate(timeout=grace)[1]
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            return process.communicate()[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path('dist/Sting.app'))
    parser.add_argument('--workspace', type=Path)
    parser.add_argument('--runs', type=int, default=5)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    binary = args.app.resolve() / 'Contents/MacOS/Sting'
    if args.runs < 1:
        parser.error('--runs must be positive')
    samples = []
    for run in range(args.runs):
        with tempfile.TemporaryDirectory(prefix='sting-launch-profile-') as temporary:
            directory = Path(temporary)
            if args.workspace:
                shutil.copyfile(args.workspace, directory / 'workspace.json')
                for name in ['settings.json', 'filesystem.json', 'keymap.json']:
                    source = args.workspace.parent / name
                    if source.is_file():
                        shutil.copyfile(source, directory / name)
                source = args.workspace.parent / 'conversations'
                if source.is_dir():
                    shutil.copytree(source, directory / 'conversations', symlinks=True)
            environment = dict(os.environ, STING_PROFILE_STARTUP='1',
                               STING_PROFILE_EXIT_AFTER_FRAME='1', STING_PROFILE_OFFLINE='1')
            started = time.time()
            process = subprocess.Popen([str(binary), '--data-dir', str(directory)],
                                       env=environment, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.PIPE, start_new_session=True)
            stderr = collect_output(process)
            stages = {}
            for line in stderr.decode(errors='replace').splitlines():
                if line.startswith('STING_STARTUP '):
                    event = json.loads(line.removeprefix('STING_STARTUP '))
                    stages[event['stage']] = round((event['wall_time'] - started) * 1000, 2)
            if process.returncode != 0 or 'workspace-frame-presented' not in stages:
                print(json.dumps({'incomplete_stages_ms': stages}), flush=True)
                raise SystemExit('Launch did not report a presented workspace frame. '
                                 'Run from an unlocked macOS desktop with a tracing build.')
            samples.append(stages)
            print(json.dumps({'run': run + 1, 'stages_ms': stages}), flush=True)
    common = set.intersection(*(set(sample) for sample in samples))
    medians = {stage: round(statistics.median(sample[stage] for sample in samples), 2)
               for stage in sorted(common)}
    report = {'scope': 'Fresh processes, warm OS caches; offline provider/discovery restore; '
                       'real Metal presentation; disposable workspace copies.',
              'runs': samples, 'median_ms': medians}
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'median_ms': medians}), flush=True)


if __name__ == '__main__':
    main()
