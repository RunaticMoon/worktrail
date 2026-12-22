#!/usr/bin/env python3
"""Submit a signed DMG to Apple's notary service and staple the issued ticket.

Run after signing the DMG and BEFORE the release manifest and the Sparkle Ed25519
signature: stapling changes the DMG bytes. The API key is only written to a
private temporary directory for the duration of the submission. The owner's Mac
reads it from notary.json {"key": path, "key_id": ..., "issuer_id": ...} in the
credentials directory; the fallback GitHub workflow passes environment secrets.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from code_signing import credential, on_github  # noqa: E402

KEY = 'WORKLOG_NOTARY_KEY_P8'
KEY_ID = 'WORKLOG_NOTARY_KEY_ID'
ISSUER_ID = 'WORKLOG_NOTARY_ISSUER_ID'
STAPLE_ATTEMPTS = 5
WAIT = '60m'


def run(*args, timeout):
    try:
        return subprocess.run(args, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise RuntimeError('Notarization command timed out: ' + args[1]) from None


def local_credentials():
    try:
        settings = json.loads(credential('notary.json').read_text())
        return (Path(settings['key']).expanduser().read_text(), settings['key_id'], settings['issuer_id'])
    except (ValueError, KeyError, TypeError, OSError):
        raise RuntimeError('notary.json is invalid or its key cannot be read') from None


def credentials():
    if on_github() or KEY in os.environ:
        # Remove them from the environment so that no subprocess inherits them.
        values = [os.environ.pop(name, '') for name in (KEY, KEY_ID, ISSUER_ID)]
    else:
        values = local_credentials()
    key, key_id, issuer = (str(value).strip() for value in values)
    if (not key.startswith('-----BEGIN PRIVATE KEY-----') or not key.endswith('-----END PRIVATE KEY-----')
            or not re.fullmatch(r'[A-Z0-9]{10,}', key_id)
            or not re.fullmatch(r'[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', issuer)):
        raise RuntimeError('The notarization credentials are missing or invalid')
    return key, key_id, issuer


def notarytool(action, target, authentication, timeout):
    """Return the JSON response, or nothing; diagnostics are never echoed."""
    result = run('/usr/bin/xcrun', 'notarytool', action, target, *authentication,
                 '--output-format', 'json', timeout=timeout)
    try:
        response = json.loads(result.stdout)
    except ValueError:
        return {}
    return response if result.returncode == 0 and isinstance(response, dict) else {}


def print_issues(submission_id, authentication):
    """The notary log lists rejected paths and reasons; it contains no credentials."""
    result = run('/usr/bin/xcrun', 'notarytool', 'log', submission_id, *authentication, timeout=120)
    try:
        issues = json.loads(result.stdout).get('issues') or []
    except (ValueError, AttributeError):
        print('The notary log could not be read', file=sys.stderr)
        return
    for issue in issues:
        print('{severity}: {path}: {message}'.format(
            **{name: issue.get(name) for name in ('severity', 'path', 'message')}), file=sys.stderr)


def submit(dmg):
    key, key_id, issuer = credentials()
    with tempfile.TemporaryDirectory(prefix='worklog-notary-') as directory:
        key_file = Path(directory) / 'key.p8'
        with key_file.open('x') as stream:
            os.chmod(key_file, 0o600)
            stream.write(key + '\n')
        authentication = ('--key', str(key_file), '--key-id', key_id, '--issuer', issuer)
        # Print the ID before waiting: Apple keeps processing after a timeout, and the
        # ID is the only way to look the submission up later.
        submission_id = notarytool('submit', str(dmg), authentication, 10 * 60).get('id')
        if not submission_id:
            raise RuntimeError('The notary service did not accept the submission')
        print('Notary submission: ' + submission_id, flush=True)
        run('/usr/bin/xcrun', 'notarytool', 'wait', submission_id, *authentication,
            '--timeout', WAIT, timeout=65 * 60)
        status = notarytool('info', submission_id, authentication, 120).get('status')
        print('Notary status: ' + str(status))
        if status == 'In Progress':
            raise RuntimeError('Apple is still processing submission ' + submission_id + ' after ' + WAIT
                               + '; nothing was rejected. Check it with notarytool info before running again')
        if status != 'Accepted':
            print_issues(submission_id, authentication)
            raise RuntimeError('Notarization was not accepted')


def staple(dmg):
    # A new ticket can take a moment to reach the service that stapler reads.
    for attempt in range(STAPLE_ATTEMPTS):
        if run('/usr/bin/xcrun', 'stapler', 'staple', str(dmg), timeout=120).returncode == 0:
            return
        if attempt + 1 < STAPLE_ATTEMPTS:
            time.sleep(15)
    raise RuntimeError('The notarization ticket could not be stapled')


def main():
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_file():
        raise RuntimeError('Usage: notarize.py <signed dmg>')
    submit(sys.argv[1])
    staple(sys.argv[1])
    print('Notarized and stapled: ' + Path(sys.argv[1]).name)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError) as error:
        sys.exit('Notarization failed: ' + (str(error) if type(error) is RuntimeError else type(error).__name__))
