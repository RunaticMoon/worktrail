"""Notarization orchestration; notarytool and stapler are always mocked."""
import contextlib
import importlib.util
import io
import json
import os
import stat
import subprocess
import unittest
from pathlib import Path
from unittest import mock

spec = importlib.util.spec_from_file_location(
    'worklog_notarize', Path(__file__).resolve().parents[1] / 'notarize.py')
notarize = importlib.util.module_from_spec(spec)
spec.loader.exec_module(notarize)

PRIVATE = 'RkFLRS1QUklWQVRFLUtFWQ=='
ENVIRONMENT = {
    notarize.KEY: '-----BEGIN PRIVATE KEY-----\n' + PRIVATE + '\n-----END PRIVATE KEY-----\n',
    notarize.KEY_ID: 'FAKEKEY001',
    notarize.ISSUER_ID: '00000000-0000-4000-8000-000000000000',
}


class NotarizeTests(unittest.TestCase):
    def submit(self, stdout, returncode=0, log=b'{"issues": null}'):
        """Return everything printed; self.calls keeps the notarytool invocations."""
        self.calls, self.key_file = [], None
        printed = io.StringIO()

        def run(args, **kwargs):
            self.calls.append(args)
            self.assertFalse(set(ENVIRONMENT) & set(os.environ), 'subprocesses must not inherit credentials')
            self.assertNotIn(PRIVATE, ' '.join(args))
            self.key_file = Path(args[args.index('--key') + 1])
            self.assertEqual(self.key_file.read_text(), ENVIRONMENT[notarize.KEY])
            self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
            if args[2] == 'log':
                return subprocess.CompletedProcess(args, 0, log, b'')
            return subprocess.CompletedProcess(args, returncode, stdout, b'')

        with mock.patch.dict(os.environ, ENVIRONMENT), mock.patch.object(notarize.subprocess, 'run', side_effect=run):
            with contextlib.redirect_stdout(printed), contextlib.redirect_stderr(printed):
                try:
                    notarize.submit('fake.dmg')
                finally:
                    self.output = printed.getvalue()
                    self.assertNotIn(PRIVATE, self.output)
                    self.assertFalse(self.key_file.parent.exists())

    def test_accepted_submission_waits_and_removes_the_key(self):
        self.submit(json.dumps({'id': 'fake-id', 'status': 'Accepted'}).encode())
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][1:4], ('notarytool', 'submit', 'fake.dmg'))
        self.assertIn('--wait', self.calls[0])

    def test_rejected_or_unfinished_submission_fails_and_lists_apple_reasons(self):
        log = json.dumps({'issues': [{'severity': 'error', 'path': 'WorkLog.app/Contents/MacOS/WorkLog',
                                      'message': 'not signed'}]}).encode()
        for status, returncode in (('Invalid', 0), ('Rejected', 0), ('In Progress', 0), ('Accepted', 1)):
            with self.subTest(status=status, returncode=returncode):
                with self.assertRaisesRegex(RuntimeError, 'not accepted'):
                    self.submit(json.dumps({'id': 'fake-id', 'status': status}).encode(), returncode, log)
                self.assertIn('error: WorkLog.app/Contents/MacOS/WorkLog: not signed', self.output)

    def test_unreadable_response_fails_without_echoing_it(self):
        for response in (b'', b'fake diagnostics', b'[]', b'{"status": "Accepted"}'):
            with self.subTest(response=response):
                with self.assertRaisesRegex(RuntimeError, 'did not accept the submission'):
                    self.submit(response)
                self.assertEqual(self.output, '')

    def test_missing_or_malformed_credentials_stop_before_any_command(self):
        for name in ENVIRONMENT:
            for value in ('', 'invalid value'):
                with self.subTest(name=name, value=value):
                    with mock.patch.dict(os.environ, {**ENVIRONMENT, name: value}):
                        with mock.patch.object(notarize.subprocess, 'run') as run:
                            with self.assertRaisesRegex(RuntimeError, 'missing or invalid'):
                                notarize.submit('fake.dmg')
                        run.assert_not_called()

    def test_stapling_is_retried_a_bounded_number_of_times(self):
        for failures, succeeds in ((0, True), (2, True), (notarize.STAPLE_ATTEMPTS, False)):
            with self.subTest(failures=failures):
                results = [subprocess.CompletedProcess([], 65)] * failures + [subprocess.CompletedProcess([], 0)]
                with mock.patch.object(notarize.subprocess, 'run', side_effect=results) as run:
                    with mock.patch.object(notarize.time, 'sleep'):
                        if succeeds:
                            notarize.staple('fake.dmg')
                        else:
                            with self.assertRaisesRegex(RuntimeError, 'could not be stapled'):
                                notarize.staple('fake.dmg')
                self.assertEqual(run.call_count, min(failures + 1, notarize.STAPLE_ATTEMPTS))


if __name__ == '__main__':
    unittest.main()
