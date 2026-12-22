#!/usr/bin/env python3
"""Register the team's Developer ID Application identity for the fallback GitHub workflow.

Local releases (scripts/release.sh) read the same files directly and do not need this.

Requires an authenticated gh CLI and OpenSSL 3 or later. Apple only lets the
Account Holder issue the certificate, so its files are inputs here:

    provision-code-signing-key.py --key developer-id.key \\
        --certificate developer-id.cer --intermediate DeveloperIDG2CA.cer

Nothing is registered unless the certificate belongs to the pinned team, matches
the private key and was issued by the intermediate. No Keychain item is read. The
PKCS#12 only exists in memory and subprocess stdin; GitHub Actions Secrets
protects it, since its transport password is public. Its 3DES/SHA-1 container
encoding is what macOS `security import` supports.
"""
import argparse
import base64
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from code_signing import (DEVELOPER_ID, SECRET_NAME, certificate_pem, check_identity,  # noqa: E402
                          package_identity, require_modern_openssl)

REPOSITORY = 'RunaticMoon/worktrail'


def command(*args, input=None):
    try:
        result = subprocess.run(args, input=input, capture_output=True)
    except OSError:
        raise RuntimeError('Unable to run command: ' + args[0]) from None
    if result.returncode:
        # Neither tool diagnostics nor stdin may be included in an error.
        raise RuntimeError('Command failed: ' + args[0])
    return result.stdout


def secret_exists():
    try:
        names = json.loads(command('gh', 'secret', 'list', '--repo', REPOSITORY, '--json', 'name'))
        if not isinstance(names, list) or any(not isinstance(item, dict) or
                                              not isinstance(item.get('name'), str) for item in names):
            raise ValueError()
    except ValueError:
        raise RuntimeError('Unable to validate existing GitHub secret names.') from None
    return any(item['name'] == SECRET_NAME for item in names)


def provision(key, certificate, intermediate, renew=False, policy=DEVELOPER_ID):
    require_modern_openssl()
    private_key = Path(key).read_bytes()
    certificate, intermediate = certificate_pem(certificate), certificate_pem(intermediate)
    check_identity(private_key, certificate, intermediate, policy)
    if secret_exists() and not renew:
        raise RuntimeError('Code-signing secret already exists. Pass --renew to replace it.')
    command('gh', 'secret', 'set', SECRET_NAME, '--repo', REPOSITORY,
            input=base64.b64encode(package_identity(private_key, certificate, intermediate)))
    print('Developer ID signing secret registered: ' + SECRET_NAME)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Register the Developer ID signing identity.')
    for name in ('key', 'certificate', 'intermediate'):
        parser.add_argument('--' + name, required=True, type=Path)
    parser.add_argument('--renew', action='store_true', help='replace the registered identity')
    arguments = parser.parse_args()
    try:
        provision(**vars(arguments))
    except (RuntimeError, OSError) as error:
        sys.exit(str(error) if type(error) is RuntimeError else type(error).__name__)
