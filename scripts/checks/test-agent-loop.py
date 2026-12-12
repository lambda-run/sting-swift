#!/usr/bin/env python3
"""Exercise the real stdio daemon and HTTP tool loop without accounts or external APIs."""
import argparse
import json
import pathlib
import select
import shlex
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def check(binary, style, decision, action='resource_rename'):
    target = None
    arguments = {}
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            requests.append(body)
            assert body['tools'], 'Daemon omitted action schemas'
            history = json.dumps(body)
            result = any(marker in history for marker in ('function_call_output', 'tool_call_id', 'tool_result'))
            args = json.dumps(arguments)
            if style == 'responses':
                events = ([{'type': 'response.output_text.delta', 'delta': 'Result received'},
                           {'type': 'response.completed', 'response': {'output': []}}] if result else
                          [{'type': 'response.completed', 'response': {'output': [
                              {'type': 'function_call', 'call_id': 'call-1', 'name': action, 'arguments': args}]}}])
            elif style == 'openAI':
                events = ([{'choices': [{'delta': {'content': 'Result received'}, 'finish_reason': 'stop'}]}] if result else
                          [{'choices': [{'delta': {'tool_calls': [{'index': 0, 'id': 'call-1', 'type': 'function',
                              'function': {'name': action, 'arguments': args}}]}, 'finish_reason': 'tool_calls'}]}])
            else:
                events = ([{'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'Result received'}},
                           {'type': 'message_stop'}] if result else
                          [{'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'tool_use', 'id': 'call-1', 'name': action, 'input': {}}},
                           {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'input_json_delta', 'partial_json': args}},
                           {'type': 'content_block_stop', 'index': 0}, {'type': 'message_stop'}])
            data = ''.join('data: ' + json.dumps(event) + '\n\n' for event in events)
            if style == 'openAI':
                data += 'data: [DONE]\n\n'
            encoded = data.encode()
            self.send_response(200)
            self.send_header('Content-Type', 'text/event-stream')
            self.send_header('Content-Length', str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

    server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        with tempfile.TemporaryDirectory(prefix='sting-agent-') as directory:
            process = subprocess.Popen([str(binary), '--store', str(pathlib.Path(directory) / 'workspace.json'), '--no-monitor'],
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            counter = 0

            def rpc(command=None, operation=None):
                nonlocal counter
                counter += 1
                payload = {'version': 1, 'id': str(counter)}
                if command is not None:
                    payload['command'] = command
                if operation is not None:
                    payload['operation'] = operation
                process.stdin.write(json.dumps(payload) + '\n')
                process.stdin.flush()
                ready, _, _ = select.select([process.stdout], [], [], 10)
                assert ready, "Daemon did not reply within 10 seconds"
                response = json.loads(process.stdout.readline())
                assert not response.get('error'), response.get('error')
                return response

            def until(predicate):
                deadline = time.monotonic() + 10
                while time.monotonic() < deadline:
                    snapshot = rpc()['snapshot']
                    if predicate(snapshot):
                        return snapshot
                    time.sleep(.02)
                raise AssertionError('Timed out waiting for daemon')

            try:
                snapshot = rpc()['snapshot']
                workspace = next(n['id'] for n in snapshot['nodes'] if 'workspace' in n['content'])
                marker = pathlib.Path(directory) / 'action-result.txt'
                if action == 'shell_run':
                    target = next(n['id'] for n in snapshot['nodes'] if 'machine' in n['content'])
                    arguments = {'resourceID': target, 'command': 'printf approved > ' + shlex.quote(str(marker)), 'directory': directory}
                elif action == 'file_edit':
                    marker.write_text('before')
                    target = rpc(command={'create': {'parentID': workspace, 'title': 'Original', 'content': {'artifact': {'path': str(marker)}}}})['resourceID']
                    arguments = {'resourceID': target, 'originalText': 'before', 'replacement': 'after'}
                else:
                    target = rpc(command={'create': {'parentID': workspace, 'title': 'Original', 'content': {'note': {'body': 'text'}}}})['resourceID']
                    arguments = {'resourceID': target, 'title': 'Changed by tool'}
                rpc(operation={'configureProxy': {'id': 'fixture', 'baseURL': f'http://127.0.0.1:{server.server_port}/v1', 'model': 'fixture', 'style': style, 'key': ''}})
                run = rpc(command={'send': {'parentID': workspace, 'text': 'Perform the fixture action', 'providerID': 'fixture', 'approvalMode': 'ask'}})['resourceID']
                snapshot = until(lambda s: bool(s.get('hostRequests')))
                pending = snapshot['hostRequests'][0]['id']
                if action == 'shell_run':
                    assert not marker.exists(), 'Command ran before approval'
                elif action == 'file_edit':
                    assert marker.read_text() == 'before', 'File changed before approval'
                if decision == 'cancel':
                    rpc(command={'cancel': {'id': run}})
                    # A stale UI approval must not resurrect the cancelled action.
                    rpc(operation={'answerHostRequest': {'id': pending, 'approved': True}})
                else:
                    rpc(operation={'answerHostRequest': {'id': pending, 'approved': decision == 'allow'}})
                snapshot = until(lambda s: next(n for n in s['nodes'] if n['id'] == run)['status'] != 'running')
                node = next(n for n in snapshot['nodes'] if n['id'] == target)
                if action == 'shell_run':
                    if decision == 'allow':
                        snapshot = until(lambda s: marker.exists() and any('process' in n['content'] and n['status'] == 'complete' for n in s['nodes']))
                        assert marker.read_text() == 'approved'
                    else:
                        assert not marker.exists(), 'Unapproved command ran'
                elif action == 'file_edit':
                    assert marker.read_text() == ('after' if decision == 'allow' else 'before')
                else:
                    assert node['title'] == ('Changed by tool' if decision == 'allow' else 'Original')
                reply = next(n for n in snapshot['nodes'] if n['id'] == run)
                assert reply['status'] == ('cancelled' if decision == 'cancel' else 'complete')
                assert not snapshot.get('hostRequests')
                assert len(requests) == (1 if decision == 'cancel' else 2)
                saved = json.loads((pathlib.Path(directory) / 'workspace.json').read_text())
                saved_reply = next(n for n in saved['nodes'] if n['id'] == run)
                assert saved_reply['modelTurns'], 'Structured history was not saved'
                assert not saved.get('hostRequests'), 'Pending authorization persisted'
                print(f'PASS {style} {action}: {decision} through HTTP → stdio daemon → approval → persisted result')
            finally:
                process.stdin.close()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.terminate()
                    process.wait(timeout=5)
    finally:
        server.shutdown()
        server.server_close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--daemon', type=pathlib.Path, default=pathlib.Path('.build/debug/stingd'))
    parser.add_argument('--action', type=lambda name: 'shell_run' if name == 'command_run' else name, choices=('all', 'resource_rename', 'shell_run', 'file_edit'), default='all')
    args = parser.parse_args()
    actions = ('resource_rename', 'shell_run', 'file_edit') if args.action == 'all' else (args.action,)
    for action in actions:
        for api in ('responses', 'openAI', 'anthropic'):
            for decision in ('allow', 'deny', 'cancel'):
                check(args.daemon.resolve(), api, decision, action)
