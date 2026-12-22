#!/usr/bin/env python3
"""Submit a signed DMG to Apple's notary service and staple the issued ticket.

Run after signing the DMG and BEFORE the release manifest and the Sparkle Ed25519
signature: stapling changes the DMG bytes. The API key is only written to a
private temporary directory for the duration of the submission.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

KEY = 'WORKLOG_NOTARY_KEY_P8'
KEY_ID = 'WORKLOG_NOTARY_KEY_ID'
ISSUER_ID = 'WORKLOG_NOTARY_ISSUER_ID'
STAPLE_ATTEMPTS = 5


def run(*args, timeout):
    try:
        return subprocess.run(args, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise RuntimeError('Notarization command timed out: ' + args[1]) from None


def credentials():
    # Remove them from the environment so that no subprocess inherits them.
    key, key_id, issuer = (os.environ.pop(name, '').strip() for name in (KEY, KEY_ID, ISSUER_ID))
    if (not key.startswith('-----BEGIN PRIVATE KEY-----') or not key.endswith('-----END PRIVATE KEY-----')
            or not re.fullmatch(r'[A-Z0-9]{10,}', key_id)
            or not re.fullmatch(r'[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', issuer)):
        raise RuntimeError('The notarization credentials are missing or invalid')
    return key, key_id, issuer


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
        result = run('/usr/bin/xcrun', 'notarytool', 'submit', str(dmg), *authentication,
                     '--wait', '--timeout', '30m', '--output-format', 'json', timeout=35 * 60)
        try:
            response = json.loads(result.stdout)
            submission_id, status = response['id'], response.get('status')
        except (ValueError, KeyError, TypeError):
            raise RuntimeError('The notary service did not accept the submission') from None
        print('Notary submission ' + submission_id + ': ' + str(status))
        if result.returncode or status != 'Accepted':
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
