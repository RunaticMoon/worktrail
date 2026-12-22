"""Notarization orchestration; notarytool and stapler are always mocked."""
import contextlib
import importlib.util
import io
import json
import os
import stat
import subprocess
import tempfile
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
    def submit(self, status='Accepted', submitted=b'{"id": "fake-id"}', returncode=0, log=b'{"issues": null}'):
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
            if args[2] == 'submit':
                return subprocess.CompletedProcess(args, returncode, submitted, b'')
            if args[2] == 'wait':
                # A timed out wait fails without a usable response.
                return subprocess.CompletedProcess(args, 0 if status == 'Accepted' else 1, b'', b'')
            return subprocess.CompletedProcess(args, 0, json.dumps({'status': status}).encode(), b'')

        with mock.patch.dict(os.environ, ENVIRONMENT), mock.patch.object(notarize.subprocess, 'run', side_effect=run):
            with contextlib.redirect_stdout(printed), contextlib.redirect_stderr(printed):
                try:
                    notarize.submit('fake.dmg')
                finally:
                    self.output = printed.getvalue()
                    self.assertNotIn(PRIVATE, self.output)
                    self.assertFalse(self.key_file.parent.exists())

    def test_accepted_submission_waits_and_removes_the_key(self):
        self.submit()
        self.assertEqual([args[2:4] for args in self.calls],
                         [('submit', 'fake.dmg'), ('wait', 'fake-id'), ('info', 'fake-id')])
        self.assertIn('--timeout', self.calls[1])

    def test_rejected_submission_fails_and_lists_apple_reasons(self):
        log = json.dumps({'issues': [{'severity': 'error', 'path': 'WorkLog.app/Contents/MacOS/WorkLog',
                                      'message': 'not signed'}]}).encode()
        for status in ('Invalid', 'Rejected', None):
            with self.subTest(status=status):
                with self.assertRaisesRegex(RuntimeError, 'not accepted'):
                    self.submit(status, log=log)
                self.assertIn('error: WorkLog.app/Contents/MacOS/WorkLog: not signed', self.output)

    def test_unfinished_submission_is_reported_with_its_id_and_not_as_a_rejection(self):
        with self.assertRaisesRegex(RuntimeError, 'still processing submission fake-id after 60m'):
            self.submit('In Progress')
        self.assertNotIn('log', [args[2] for args in self.calls])

    def test_unreadable_or_failed_upload_stops_without_echoing_it(self):
        for submitted, returncode in ((b'', 0), (b'fake diagnostics', 0), (b'[]', 0), (b'{}', 0),
                                      (b'{"id": "fake-id"}', 1)):
            with self.subTest(submitted=submitted, returncode=returncode):
                with self.assertRaisesRegex(RuntimeError, 'did not accept the submission'):
                    self.submit(submitted=submitted, returncode=returncode)
                self.assertEqual(self.output, '')
                self.assertEqual(len(self.calls), 1)

    def test_missing_or_malformed_credentials_stop_before_any_command(self):
        for name in ENVIRONMENT:
            for value in ('', 'invalid value'):
                with self.subTest(name=name, value=value):
                    with mock.patch.dict(os.environ, {**ENVIRONMENT, name: value}):
                        with mock.patch.object(notarize.subprocess, 'run') as run:
                            with self.assertRaisesRegex(RuntimeError, 'missing or invalid'):
                                notarize.submit('fake.dmg')
                        run.assert_not_called()

    def test_owner_mac_reads_private_files_and_github_never_does(self):
        with tempfile.TemporaryDirectory() as directory:
            key, settings = Path(directory) / 'notary.p8', Path(directory) / 'notary.json'
            key.write_text(ENVIRONMENT[notarize.KEY])
            settings.write_text(json.dumps({'key': str(key), 'key_id': ENVIRONMENT[notarize.KEY_ID],
                                            'issuer_id': ENVIRONMENT[notarize.ISSUER_ID]}))
            settings.chmod(0o600)
            local = {'WORKLOG_RELEASE_CREDENTIALS': directory, 'GITHUB_ACTIONS': ''}
            with mock.patch.dict(os.environ, local):
                self.assertEqual(notarize.credentials(), (
                    ENVIRONMENT[notarize.KEY].strip(), ENVIRONMENT[notarize.KEY_ID], ENVIRONMENT[notarize.ISSUER_ID]))
                settings.write_text('{}')
                with self.assertRaisesRegex(RuntimeError, 'notary.json is invalid'):
                    notarize.credentials()
            with mock.patch.dict(os.environ, {**local, 'GITHUB_ACTIONS': 'true'}):
                with self.assertRaisesRegex(RuntimeError, 'missing or invalid'):
                    notarize.credentials()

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
