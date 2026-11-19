"""Offline code-quality, process and staged-install checks; never build, sign, or launch an app."""
import importlib.util
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('startup_profile', ROOT / 'scripts/profiling/profile-startup.py')
profile = importlib.util.module_from_spec(spec)
spec.loader.exec_module(profile)


class CodeQualityRegressions(unittest.TestCase):
    def test_nested_ternaries_are_found_across_lines_without_merging_statements(self):
        spec = importlib.util.spec_from_file_location('code_quality', ROOT / 'scripts/checks/audit-code-quality.py')
        audit = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(audit)
        source = '''let message =
    verified
    ? "Verified"
    : (complete
        ? "Try again" : "Enter code")
let first = enabled ? 1 : 0
let second = visible ? 2 : 0
let label = "Is this ? a question ?"
let value = model?.value ?? 0
// ignored ? comment ?
let compact = ready ? 1 : (waiting ? 2 : 3)
'''
        matches, _, _ = audit.analyze([("fixture.swift", source.splitlines())])
        self.assertEqual([row[1] for row in matches["Possible nested ternaries"]], [3, 11])


class ToolingRegressions(unittest.TestCase):
    def test_unresponsive_profile_child_is_killed_and_reaped(self):
        child = subprocess.Popen(
            [sys.executable, '-u', '-c',
             'import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print("ready"); time.sleep(60)'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        try:
            self.assertEqual(child.stdout.readline(), b'ready\n')
            profile.collect_output(child, timeout=0.02, grace=0.02)
            self.assertEqual(child.returncode, -signal.SIGKILL)
        finally:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGKILL)
                child.communicate()

    def build_fixture(self, fail_install, process_status=1):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = pathlib.Path(directory.name)
        tools = root / 'tools'
        tools.mkdir()
        (root / 'scripts').mkdir()
        (root / 'scripts/build.sh').write_text((ROOT / 'scripts/build.sh').read_text())
        old = root / 'dist/Sting.app'
        old.mkdir(parents=True)
        (old / 'old-marker').write_text('previous working app')
        wrappers = {
            'swift': 'if "--show-bin-path" in sys.argv: print(os.environ["FAKE_BIN"])',
            'cp': 'pass',
            'codesign': 'pass',
            'pgrep': f'sys.exit({process_status})',
            'mv': '''source, target = sys.argv[1:]
if os.environ["FAIL_INSTALL"] == "1" and "/dist/.build-" in source and source.endswith("/Sting.app"):
    sys.exit(42)
os.rename(source, target)''',
        }
        for name, body in wrappers.items():
            path = tools / name
            path.write_text(f'#!{sys.executable}\nimport os,sys\n{body}\n')
            path.chmod(0o755)
        env = dict(os.environ, PATH=str(tools) + os.pathsep + os.environ['PATH'],
                   STING_SIGN_IDENTITY='fixture', FAKE_BIN=str(root / 'bin'),
                   FAIL_INSTALL='1' if fail_install else '0')
        result = subprocess.run(['/bin/zsh', str(root / 'scripts/build.sh'), 'debug'],
                                env=env, capture_output=True, text=True, timeout=10)
        return root, result

    def test_process_inspection_failure_preserves_installed_bundle(self):
        root, result = self.build_fixture(False, process_status=2)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn('Cannot inspect running Sting processes', result.stderr)
        self.assertEqual((root / 'dist/Sting.app/old-marker').read_text(), 'previous working app')
        self.assertEqual(list((root / 'dist').glob('.build-*')), [])

    def test_failed_install_restores_previous_bundle(self):
        root, result = self.build_fixture(True)
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual((root / 'dist/Sting.app/old-marker').read_text(), 'previous working app')
        self.assertEqual(list((root / 'dist').glob('.build-*')), [])

    def test_successful_install_replaces_bundle_and_removes_backup(self):
        root, result = self.build_fixture(False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((root / 'dist/Sting.app/Contents/Info.plist').exists())
        self.assertFalse((root / 'dist/Sting.app/old-marker').exists())
        self.assertEqual(list((root / 'dist').glob('.build-*')), [])


if __name__ == '__main__':
    unittest.main()
