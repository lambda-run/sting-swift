#!/usr/bin/env python3
"""Exercise the real daemon's disconnect cleanup and private storage in isolation."""
import argparse
import json
import os
import pathlib
import select
import shlex
import signal
import stat
import subprocess
import tempfile
import time


class Daemon:
    def __init__(self, binary, store):
        self.process = subprocess.Popen([str(binary), '--no-monitor', '--store', str(store)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.sequence = 0

    def rpc(self, command=None, operation=None):
        self.sequence += 1
        payload = {'version': 1, 'id': str(self.sequence)}
        if command is not None:
            payload['command'] = command
        if operation is not None:
            payload['operation'] = operation
        self.process.stdin.write(json.dumps(payload) + '\n')
        self.process.stdin.flush()
        assert select.select([self.process.stdout], [], [], 5)[0], 'Daemon reply timed out'
        line = self.process.stdout.readline()
        if not line:
            self.process.wait(timeout=2)
            raise AssertionError('Daemon exited before replying: ' + self.process.stderr.read())
        reply = json.loads(line)
        assert not reply.get('error'), reply.get('error')
        return reply

    def close(self):
        if not self.process.stdin.closed:
            self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait(timeout=5)
            raise AssertionError('Daemon did not shut down within five seconds')


def cleanup_check(binary, broken_output, cancel_first, persistent_shell):
    with tempfile.TemporaryDirectory(prefix='sting-cleanup-') as temporary:
        root = pathlib.Path(temporary)
        pid_file, gate, escaped = root / 'pid', root / 'gate', root / 'escaped'
        daemon = Daemon(binary, root / 'state' / 'workspace.json')
        child = None
        try:
            child_script = (f"trap '' TERM; printf '%s' $$ > {shlex.quote(str(pid_file))}; "
                      f"while [ ! -f {shlex.quote(str(gate))} ]; do sleep 0.02; done; "
                      f"printf escaped > {shlex.quote(str(escaped))}")
            script = "trap '' TERM; bash -c " + shlex.quote(child_script) + " & wait"
            tag = 'shell' if persistent_shell else 'run'
            run = daemon.rpc({tag: {'parentID': None, 'command': script, 'directory': str(root)}})['resourceID']
            deadline = time.monotonic() + 5
            while not pid_file.exists() and time.monotonic() < deadline:
                time.sleep(.01)
            assert pid_file.exists(), 'Command did not start'
            child = int(pid_file.read_text())
            if cancel_first:
                daemon.rpc({'cancel': {'id': run}})
            if broken_output:
                daemon.process.stdout.close()
                daemon.process.stdin.write('{"version":1,"id":"broken-output"}\n')
                daemon.process.stdin.flush()
            daemon.close()
            assert daemon.process.returncode == (1 if broken_output else 0)
            # The command can only write after the daemon has actually exited.
            gate.touch()
            time.sleep(.1)
            assert not escaped.exists(), 'Command survived daemon shutdown'
            print(f'PASS {tag}: broken_output={broken_output} cancel_first={cancel_first}')
        finally:
            if daemon.process.poll() is None:
                daemon.close()
            if child is not None:
                try:
                    group = os.getpgid(child)
                    if group > 1 and group != os.getpgrp():
                        os.killpg(group, signal.SIGKILL)
                except ProcessLookupError:
                    pass


def storage_check(binary):
    with tempfile.TemporaryDirectory(prefix='sting-storage-') as temporary:
        root = pathlib.Path(temporary)
        store = root / 'state' / 'workspace.json'
        daemon = Daemon(binary, store)
        try:
            chat = daemon.rpc({'create': {'parentID': None, 'title': 'Private chat', 'content': {'conversation': {}}}})['resourceID']
            daemon.rpc({'send': {'parentID': chat, 'text': 'Synthetic private message'}})
        finally:
            daemon.close()
        files = [store] + list(store.parent.rglob('conversation.json')) + list(store.parent.rglob('index.json'))
        assert len(files) >= 3
        assert stat.S_IMODE(store.parent.stat().st_mode) == 0o700
        for path in files:
            assert stat.S_IMODE(path.stat().st_mode) == 0o600, str(path)
        document = root / 'editable.txt'
        document.write_text('before')
        document.chmod(0o640)
        editing = Daemon(binary, store)
        try:
            resource = editing.rpc({'create': {'parentID': None, 'title': 'File', 'content': {'artifact': {'path': str(document)}}}})['resourceID']
            opened = editing.rpc(operation={'openDocument': {'id': resource}})['document']
            editing.rpc(operation={'saveDocument': {'document': opened, 'text': 'after'}})
            assert document.read_text() == 'after'
            assert stat.S_IMODE(document.stat().st_mode) == 0o640
        finally:
            editing.close()
            for existing in files:
                existing.chmod(0o644)
        reopened = Daemon(binary, store)
        try:
            reopened.rpc()
        finally:
            reopened.close()
        for path in files:
            assert stat.S_IMODE(path.stat().st_mode) == 0o600, str(path)
        target, linked = root / 'outside', root / 'linked-state'
        target.write_text('must stay unchanged')
        target.chmod(0o644)
        linked.symlink_to(target)
        rejected = Daemon(binary, linked)
        rejected.process.wait(timeout=5)
        assert rejected.process.returncode != 0
        assert target.read_text() == 'must stay unchanged'
        assert stat.S_IMODE(target.stat().st_mode) == 0o644
        print('PASS private new/existing state, exports, and symlink rejection')


def interrupted_move_check(binary):
    """Stop only the temporary child, then check both stacks against the real paths."""
    with tempfile.TemporaryDirectory(prefix='sting-interrupted-move-') as temporary:
        root = pathlib.Path(temporary).resolve()
        store = root / 'state' / 'workspace.json'
        destination = root / 'destination'
        destination.mkdir()
        daemon = Daemon(binary, store)

        def create(path, kind):
            content = {kind: {'path': str(path)}}
            return daemon.rpc({'create': {'title': path.name, 'content': content}})['resourceID']

        try:
            folder = create(destination, 'directory')
            sources = {}
            for index in range(16):
                path = root / f'move-{index}.txt'
                path.write_text(path.name)
                sources[create(path, 'artifact')] = path
            drop = {'folderID': folder, 'copy': False, 'source': {'resources': {'_0': list(sources)}}}
            request = {'version': 1, 'id': 'move', 'command': {'transferFiles': {'_0': drop}}}
            daemon.process.stdin.write(json.dumps(request) + '\n')
            daemon.process.stdin.flush()
            deadline = time.monotonic() + 5
            while not (destination / 'move-0.txt').exists():
                assert time.monotonic() < deadline and daemon.process.poll() is None, 'Move failed to start'
            daemon.process.kill()
            daemon.process.wait(timeout=5)
            moved = set(destination.iterdir())
            pending = json.loads(store.read_text())['changeJournal'].get('pending')
            daemon = Daemon(binary, store)
            snapshot = daemon.rpc()['snapshot']
            assert 'changeJournal' not in snapshot
            if pending:
                assert snapshot.get('recoveryNotice')
            nodes = {node['id']: node for node in snapshot['nodes']}
            for resource, source in sources.items():
                new = destination / source.name
                assert (nodes[resource].get('parentID') == folder) == (new in moved)
                assert source.exists() != new.exists()
            change = snapshot['changeHistory'][0]
            assert change['title'].startswith('Moved ')
            daemon.rpc({'undoChange': {'id': change['id']}})
            assert all(path.read_text() == path.name for path in sources.values())
            assert not list(destination.iterdir())
            daemon.process.kill()
            daemon.process.wait(timeout=5)
            daemon = Daemon(binary, store)
            snapshot = daemon.rpc()['snapshot']
            assert not snapshot.get('recoveryNotice')
            assert snapshot['changeHistory'][0]['canRedo']
            daemon.rpc({'redoChange': {'id': change['id']}})
            assert moved == set(destination.iterdir())
            for source in sources.values():
                new = destination / source.name
                assert source.exists() != new.exists()
                assert (new if new.exists() else source).read_text() == source.name
            print(f'PASS recovered {len(moved)}/16 moved files, pending={bool(pending)}, undo and redo after abrupt exits')
        finally:
            if daemon.process.poll() is None:
                daemon.close()


def bulk_shutdown_check(binary):
    with tempfile.TemporaryDirectory(prefix='sting-bulk-shutdown-') as temporary:
        root = pathlib.Path(temporary)
        gate = root / 'gate'
        daemon = Daemon(binary, root / 'state' / 'workspace.json')
        children, markers = [], []
        try:
            for index in range(8):
                pid_file, marker = root / f'pid-{index}', root / f'escaped-{index}'
                parent = daemon.rpc({'create': {'parentID': None, 'title': f'Session {index}', 'content': {'folder': {}}}})['resourceID']
                child_script = (f"trap '' TERM; printf '%s' $$ > {shlex.quote(str(pid_file))}; "
                                f"while [ ! -f {shlex.quote(str(gate))} ]; do sleep 0.02; done; "
                                f"printf escaped > {shlex.quote(str(marker))}")
                daemon.rpc({'shell': {'parentID': parent, 'command': 'trap \'\' TERM; bash -c ' + shlex.quote(child_script) + ' & wait', 'directory': str(root)}})
                deadline = time.monotonic() + 5
                while not pid_file.exists() and time.monotonic() < deadline:
                    time.sleep(.01)
                children.append(int(pid_file.read_text()))
                markers.append(marker)
            started = time.monotonic()
            daemon.close()
            elapsed = time.monotonic() - started
            gate.touch()
            time.sleep(.1)
            assert not any(marker.exists() for marker in markers), 'A shell survived bulk shutdown'
            assert elapsed < 3, f'Shell shutdown was serialized ({elapsed:.2f}s)'
            print('PASS eight concurrent shell cleanups complete within frontend grace period')
        finally:
            if daemon.process.poll() is None:
                daemon.close()
            for child in children:
                try:
                    group = os.getpgid(child)
                    if group > 1 and group != os.getpgrp():
                        os.killpg(group, signal.SIGKILL)
                except ProcessLookupError:
                    pass


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--daemon', type=pathlib.Path, default=pathlib.Path('.build/debug/stingd'))
    parser.add_argument('--history-only', action='store_true')
    args = parser.parse_args()
    binary = args.daemon.resolve()
    interrupted_move_check(binary)
    if args.history_only:
        raise SystemExit(0)
    storage_check(binary)
    for shell in (False, True):
        for broken in (False, True):
            for cancelled in (False, True):
                cleanup_check(binary, broken, cancelled, shell)
    bulk_shutdown_check(binary)
