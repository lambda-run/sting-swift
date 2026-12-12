#!/usr/bin/env python3
"""Bounded, opt-in microphone lifecycle stress test. Never saves PCM or resets audio.

python3 scripts/checks/stress-microphone.py --device-id 96 --seconds 180
Touch the reported STOP file, or press Ctrl-C, to stop and release owned helpers.
"""
import argparse
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import queue
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time


class Stopped(Exception):
    pass


class Failure(Exception):
    pass


class Run:
    def __init__(self, app, output, seconds, cycles, timeout=5, command=None, start_timeout=None, idle_seconds=0):
        self.app, self.output = Path(app), Path(output)
        self.output.mkdir(parents=True, exist_ok=True)
        self.output.chmod(0o700)
        self.stop_file = self.output / 'STOP'
        self.began = time.monotonic()
        self.deadline = self.began + seconds
        self.cycles, self.timeout, self.command = cycles, timeout, command
        self.start_timeout = timeout if start_timeout is None else start_timeout
        self.idle_seconds = idle_seconds
        self.fingerprint = self.identity()
        self.clients, self.events = [], []
        self.interrupted = False
        self.diagnosed = False
        self.report = {'started': dt.datetime.now(dt.timezone.utc).isoformat(),
                       'app': str(self.app), 'limit_seconds': seconds, 'limit_cycles': cycles,
                       'start_timeout_seconds': self.start_timeout,
                       'status': 'running', 'events': self.events}
        self.save()

    def identity(self):
        stat = self.app.stat()
        return stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns

    def guard(self):
        if self.interrupted or self.stop_file.exists():
            raise Stopped('User stop requested')
        if time.monotonic() >= self.deadline:
            raise Stopped('Time limit reached')
        try:
            changed = self.identity() != self.fingerprint
        except OSError:
            changed = True
        if changed:
            raise Stopped('Installed build changed; stopped to avoid mixing builds')

    def event(self, action, **values):
        self.events.append({'time': dt.datetime.now(dt.timezone.utc).isoformat(),
                            'action': action, **values})
        self.save()

    def save(self):
        target = self.output / 'report.json'
        temporary = target.with_suffix('.tmp')
        temporary.write_text(json.dumps(self.report, indent=2) + '\n')
        temporary.chmod(0o600)
        temporary.replace(target)

    def pause(self, seconds):
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            self.guard()
            time.sleep(min(.05, max(0, until - time.monotonic())))

    def client(self, name):
        self.guard()
        child = Client(self, name)
        self.clients.append(child)
        child.expect(1, 'prepare')
        return child

    def diagnostics(self, error):
        if self.diagnosed:
            return
        self.diagnosed = True
        self.event('failure', error=str(error))
        # Preserve the failed owners BEFORE releasing them. Each command is
        # independently bounded; no administrator prompt or service restart.
        for child in self.clients:
            if child.process.poll() is None:
                path = self.output / f'{child.name}-{child.process.pid}.sample.txt'
                try:
                    subprocess.run(['/usr/bin/sample', str(child.process.pid), '1', '1',
                                    '-file', str(path)], capture_output=True, timeout=4)
                except (OSError, subprocess.TimeoutExpired):
                    pass
        predicate = ('process == "coreaudiod" OR '
                     '(subsystem == "run.lambda.sting.prototype" AND category == "dictation")')
        try:
            with (self.output / 'audio-events.log').open('w') as output:
                subprocess.run(['/usr/bin/log', 'show', '--last', '2m', '--style', 'compact',
                                '--predicate', predicate], stdout=output,
                               stderr=subprocess.STDOUT, timeout=8)
        except (OSError, subprocess.TimeoutExpired):
            pass

    def close(self, client):
        client.close()
        self.clients.remove(client)

    def execute(self):
        try:
            for cycle in range(1, self.cycles + 1):
                self.guard()
                self.event('cycle', number=cycle)
                a = self.client(f'cycle-{cycle}-A')
                self.pause(self.idle_seconds)
                a.start()
                a.record(3 if cycle % 5 == 0 else .3)
                a.stop()
                self.pause(self.idle_seconds or (2 if cycle % 4 == 0 else .1))
                a.start()
                b = self.client(f'cycle-{cycle}-B')
                b.start()
                b.record(.3)
                a.stop()
                b.stop()
                a.start()
                a.record(.2)
                a.stop()
                self.close(a)
                self.close(b)
                # Release during native start; the helper must settle and exit
                # before a fresh client is allowed to open this device.
                c = self.client(f'cycle-{cycle}-cancel')
                c.send(1)
                self.pause((.01, .05, .12)[cycle % 3])
                self.close(c)
                d = self.client(f'cycle-{cycle}-after-cancel')
                d.start()
                d.record(.2)
                d.stop()
                self.close(d)
                self.event('cycle_passed', number=cycle)
                print(f'Cycle {cycle} passed', flush=True)
            self.report['status'] = 'passed'
        except Stopped as error:
            self.report.update(status='stopped', reason=str(error))
        except Exception as error:
            self.report.update(status='failed', reason=str(error))
            self.diagnostics(error)
        finally:
            for client in list(self.clients):
                try:
                    client.close()
                except Exception as error:
                    self.report.update(status='failed', reason=str(error))
                    self.event('cleanup_failure', error=str(error))
            self.clients.clear()
            self.report['finished'] = dt.datetime.now(dt.timezone.utc).isoformat()
            self.report['elapsed_seconds'] = round(time.monotonic() - self.began, 3)
            starts = [event['seconds'] for event in self.events if event['action'] == 'start']
            self.report['summary'] = {
                'cycles_passed': sum(event['action'] == 'cycle_passed' for event in self.events),
                'successful_starts': len(starts),
                'slowest_start_seconds': max(starts, default=0),
                'clean_releases': sum(event['action'] == 'release' and event['exit_code'] == 0
                                      for event in self.events),
            }
            self.save()
        return self.report['status']


class Client:
    def __init__(self, run, name):
        self.run, self.name = run, name
        self.events = queue.Queue()
        self.frames = 0
        self.last_packet = 0
        self.closed = False
        command = run.command or [str(run.app), '--microphone-helper', str(ARGS.device_id)]
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, bufsize=0)
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()
        run.event('launch', client=name, pid=self.process.pid)

    def readn(self, count):
        data = bytearray()
        while len(data) < count:
            chunk = os.read(self.process.stdout.fileno(), count - len(data))
            if not chunk:
                raise EOFError('Helper output closed')
            data.extend(chunk)
        return data

    def read(self):
        try:
            while True:
                kind, size = struct.unpack('<BI', self.readn(5))
                if size > 1_048_576:
                    raise Failure('Oversized helper frame')
                payload = self.readn(size)
                if kind == 2:
                    if size < 8 or (size - 8) % 4:
                        raise Failure('Malformed audio frame')
                    self.frames += (size - 8) // 4
                    self.last_packet = time.monotonic()
                else:
                    self.events.put((kind, payload))
        except Exception as error:
            self.events.put((0, str(error)))

    def expect(self, kind, phase):
        began = time.monotonic()
        timeout = self.run.start_timeout if phase == 'start' else self.run.timeout
        while time.monotonic() - began < timeout:
            self.run.guard()
            try:
                received, payload = self.events.get(timeout=.05)
            except queue.Empty:
                continue
            if received != kind:
                raise Failure(f'{self.name} {phase}: expected {kind}, got {received}: {payload!s}')
            self.run.event(phase, client=self.name, seconds=round(time.monotonic() - began, 4))
            return
        raise Failure(f'{self.name}: {phase} exceeded {timeout}s')

    def send(self, command):
        self.run.guard()
        self.process.stdin.write(bytes([command]))
        self.process.stdin.flush()

    def start(self):
        self.send(1)
        self.expect(3, 'start')

    def stop(self):
        self.send(2)
        self.expect(4, 'stop')

    def record(self, seconds):
        before = self.frames
        self.run.pause(seconds)
        if self.frames == before or time.monotonic() - self.last_packet > 1.5:
            raise Failure(f'{self.name}: no current audio frames')
        self.run.event('audio', client=self.name, frames=self.frames - before)

    def close(self):
        if self.closed:
            return
        self.closed = True
        self.process.stdin.close()
        try:
            self.process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            self.run.diagnostics(Failure(f'{self.name}: orderly release exceeded 2s'))
            self.process.kill()
            self.process.wait(timeout=2)
            raise Failure(f'{self.name}: orderly release exceeded 2s; owned helper terminated')
        finally:
            self.reader.join(timeout=.5)
            self.process.stdout.close()
        self.run.event('release', client=self.name, exit_code=self.process.returncode)
        if self.process.returncode != 0:
            raise Failure(f'{self.name}: helper exited {self.process.returncode}')


def fake_helper(mode):
    """Deterministic runner self-check; never touches microphone APIs."""
    running = threading.Event()
    lock = threading.Lock()
    def emit(kind, payload=b''):
        with lock:
            sys.stdout.buffer.write(struct.pack('<BI', kind, len(payload)) + payload)
            sys.stdout.buffer.flush()
    def audio():
        while True:
            if running.is_set() and mode != 'silent':
                emit(2, struct.pack('<dffff', 48000, .1, .2, .3, .4))
            time.sleep(.01)
    emit(1, struct.pack('<d', 48000))
    threading.Thread(target=audio, daemon=True).start()
    while command := sys.stdin.buffer.read(1):
        if command == b'\x01':
            if mode == 'hung':
                time.sleep(30)
            running.set()
            emit(3)
        elif command == b'\x02':
            running.clear()
            emit(4)


def self_test():
    with tempfile.TemporaryDirectory() as directory:
        for mode in ['normal', 'silent', 'hung']:
            run = Run(sys.executable, Path(directory) / mode, 10, 1, timeout=1,
                      command=[sys.executable, __file__, '--fake-helper', mode])
            # Diagnostic tools are irrelevant for a synthetic process.
            run.diagnostics = lambda error: None
            result = run.execute()
            assert result == ('passed' if mode == 'normal' else 'failed'), (mode, result, run.report.get('reason'))
        run = Run(sys.executable, Path(directory) / 'stop', 10, 1)
        run.stop_file.touch()
        assert run.execute() == 'stopped'
        run = Run(sys.executable, Path(directory) / 'limit', 0, 1)
        assert run.execute() == 'stopped'
        run = Run(sys.executable, Path(directory) / 'changed', 10, 1)
        run.fingerprint = None
        assert run.execute() == 'stopped'
    print('Passed runner checks: success, missing audio, hung startup, manual stop, time limit, build replacement.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', default=str(Path(__file__).resolve().parents[2] / 'dist/Sting.app/Contents/MacOS/Sting'))
    parser.add_argument('--device-id', type=int)
    parser.add_argument('--backend', choices=['capture-session', 'audio-engine'], default='capture-session')
    parser.add_argument('--seconds', type=float, default=180)
    parser.add_argument('--cycles', type=int, default=60)
    parser.add_argument('--start-timeout', type=float, default=5,
                        help='Stop and sample a native start slower than this many seconds.')
    parser.add_argument('--idle-seconds', type=float, default=0,
                        help='Wait with a prepared/stopped helper before its first and second starts.')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--fake-helper', choices=['normal', 'silent', 'hung'], help=argparse.SUPPRESS)
    ARGS = parser.parse_args()
    if ARGS.fake_helper:
        fake_helper(ARGS.fake_helper)
        sys.exit(0)
    if ARGS.self_test:
        self_test()
        sys.exit(0)
    if (ARGS.device_id is None or not 0 < ARGS.seconds <= 3600 or
            not 0 < ARGS.cycles <= 10000 or not 0 < ARGS.start_timeout <= 30 or not 0 <= ARGS.idle_seconds <= 300):
        parser.error('Specify --device-id, --seconds in (0,3600], --cycles in [1,10000], and --start-timeout in (0,30].')
    root = Path(__file__).resolve().parents[2]
    (root / '.build').mkdir(exist_ok=True)
    (root / 'dist/diagnostics').mkdir(parents=True, exist_ok=True)
    lock = (root / '.build/microphone-stress.lock').open('w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit('Another microphone stress test is already running.')
    output = ARGS.output or Path(tempfile.mkdtemp(prefix='run-', dir=root / 'dist/diagnostics'))
    if (output / 'report.json').exists():
        parser.error('Output already has a report; choose a fresh directory to preserve previous evidence.')
    command = [ARGS.app, '--microphone-engine-helper', str(ARGS.device_id)] if ARGS.backend == 'audio-engine' else None
    run = Run(ARGS.app, output, ARGS.seconds, ARGS.cycles, start_timeout=ARGS.start_timeout, command=command, idle_seconds=ARGS.idle_seconds)
    run.report.update(backend=ARGS.backend, idle_seconds=ARGS.idle_seconds)
    run.save()
    signal.signal(signal.SIGINT, lambda *_: setattr(run, 'interrupted', True))
    signal.signal(signal.SIGTERM, lambda *_: setattr(run, 'interrupted', True))
    print(f'Report: {output / "report.json"}\nStop: touch {run.stop_file}', flush=True)
    result = run.execute()
    print(f'{result}: {run.report.get("reason", "cycle limit reached")}', flush=True)
    sys.exit(1 if result == 'failed' else 0)
