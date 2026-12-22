#!/usr/bin/env python3
"""Register the team's Developer ID Application identity for GitHub Actions.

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
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from code_signing import DEVELOPER_ID, PKCS12_PASSWORD, SECRET_NAME, check_signer  # noqa: E402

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


def require_modern_openssl():
    version = re.match(rb'OpenSSL (\d+)\.', command('openssl', 'version'))
    if not version or int(version[1]) < 3:
        raise RuntimeError('OpenSSL 3 or later is required to package the signing identity.')


def certificate_pem(path):
    # Apple serves DER; OpenSSL 3 detects either encoding.
    return command('openssl', 'x509', '-outform', 'PEM', input=Path(path).read_bytes())


def package_identity(private_key, certificate, intermediate=b''):
    """Build the PKCS#12. The temporary file contains only public certificates."""
    with tempfile.TemporaryDirectory(prefix='worklog-public-cert-') as directory:
        public = Path(directory) / 'certificates.pem'
        public.write_bytes(certificate + intermediate)
        return command(
            'openssl', 'pkcs12', '-export', '-inkey', '/dev/stdin', '-in', str(public),
            '-passout', 'pass:' + PKCS12_PASSWORD,
            '-certpbe', 'PBE-SHA1-3DES', '-keypbe', 'PBE-SHA1-3DES', '-macalg', 'sha1', input=private_key)


def check_identity(private_key, certificate, intermediate, policy=DEVELOPER_ID):
    check_signer(certificate, policy)
    if (command('openssl', 'pkey', '-pubout', input=private_key)
            != command('openssl', 'x509', '-pubkey', '-noout', input=certificate)):
        raise RuntimeError('The certificate was not issued for this private key.')
    with tempfile.TemporaryDirectory(prefix='worklog-public-cert-') as directory:
        issuer = Path(directory) / 'intermediate.pem'
        issuer.write_bytes(intermediate)
        try:
            # Also rejects expired certificates. Apple marks its own extensions critical.
            command('openssl', 'verify', '-ignore_critical', '-partial_chain',
                    '-trusted', str(issuer), input=certificate)
        except RuntimeError:
            raise RuntimeError('The certificate is expired or was not issued by the intermediate.') from None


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
