#!/usr/bin/env python3
"""Sign releases with the team's Apple Developer ID, without opening the login Keychain.

Only a disposable keychain containing the dedicated release identity is used. On
the owner's Mac it is appended to the keychain search list, so other apps keep
working, and only that entry is removed afterwards. Disposable GitHub-hosted
runners search nothing else. System certificate trust is never modified.

The identity comes from files on the owner's Mac (credentials_directory) or, in
the fallback GitHub workflow, from the WORKLOG_DEVELOPER_ID_P12 secret.

The committed team ID pins the signer. Renewing the certificate within the team
keeps the designated requirement, so Keychain approvals survive renewals.
Notarization requires the hardened runtime, a secure timestamp and that every
nested Sparkle executable is re-signed by the same team, from the inside out.
"""
import base64
import hashlib
import os
import plistlib
import re
import secrets
import shlex
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

BUNDLE_ID = 'dev.worklog.WorkLog'
TEAM_ID = '976KFG2B34'  # Public: embedded in every signature, not a credential.
SECRET_NAME = 'WORKLOG_DEVELOPER_ID_P12'
ENTITLEMENTS = Path(__file__).resolve().with_name('WorkLog.entitlements')
# Public transport value, not a credential. macOS and OpenSSL disagree on an
# empty PKCS#12 password. Confidentiality comes from GitHub Secrets, not this.
PKCS12_PASSWORD = 'worklog-ci-container'
CREDENTIALS_VARIABLE = 'WORKLOG_RELEASE_CREDENTIALS'
DEFAULT_CREDENTIALS = '~/.appstoreconnect/worktrail-developer-id'
# Signing order matters: nested code first, the enclosing framework last.
SPARKLE = 'Contents/Frameworks/Sparkle.framework'
SPARKLE_CODE = tuple(SPARKLE + '/Versions/B/' + path for path in (
    'XPCServices/Installer.xpc', 'XPCServices/Downloader.xpc', 'Autoupdate', 'Updater.app')) + (SPARKLE,)


@dataclass(frozen=True)
class Policy:
    team_id: str
    name_prefix: str
    # Requirement on the signer only; the bundle identifier is added for the app.
    signer: str
    entitlements: Path = ENTITLEMENTS
    # Fresh fake identities in tests have no Apple chain or Team ID: they need an
    # explicit designated requirement and must not call Apple's timestamp server.
    apple: bool = True


DEVELOPER_ID = Policy(
    TEAM_ID, 'Developer ID Application: ',
    'anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and '
    'certificate leaf[field.1.2.840.113635.100.6.1.13] exists and '
    f'certificate leaf[subject.OU] = "{TEAM_ID}"')


def command(*args, input=None, include_stderr=False, timeout=30):
    # Do not pass the signing secret to subprocesses or print their diagnostics.
    env = {key: value for key, value in os.environ.items() if key != SECRET_NAME}
    try:
        result = subprocess.run(args, input=input, capture_output=True, env=env, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise RuntimeError('Code signing command timed out: ' + Path(args[0]).name) from None
    if result.returncode:
        raise RuntimeError('Code signing command failed: ' + Path(args[0]).name)
    return result.stdout + (result.stderr if include_stderr else b'')


def requirement(policy=DEVELOPER_ID):
    return f'identifier "{BUNDLE_ID}" and {policy.signer}'


def signature_details(path):
    return command('/usr/bin/codesign', '--display', '--verbose=4', str(path), include_stderr=True).decode()


def verify_code(path, expected, policy):
    command('/usr/bin/codesign', '--verify', '--strict', '-R', '=' + expected, str(path))
    lines = signature_details(path).splitlines()
    if not any(line.startswith('CodeDirectory ') and 'runtime' in line.partition('(')[2].partition(')')[0].split(',')
               for line in lines):
        raise RuntimeError('Hardened runtime is missing: ' + Path(path).name)
    if policy.apple:
        if 'TeamIdentifier=' + policy.team_id not in lines:
            raise RuntimeError('Unexpected signing team: ' + Path(path).name)
        if not any(line.startswith('Timestamp=') for line in lines):
            raise RuntimeError('Secure timestamp is missing: ' + Path(path).name)


def verify(app, policy=DEVELOPER_ID):
    app = Path(app)
    command('/usr/bin/codesign', '--verify', '--deep', '--strict', str(app))
    for nested in SPARKLE_CODE:
        verify_code(app / nested, policy.signer, policy)
    verify_code(app, requirement(policy), policy)
    details = command('/usr/bin/codesign', '--display', '--requirements', '-', str(app),
                      include_stderr=True).decode()
    designated = [line.removeprefix('designated => ') for line in details.splitlines()
                  if line.startswith('designated => ')]
    if (len(designated) != 1 or 'cdhash' in designated[0]
            or f'identifier "{BUNDLE_ID}"' not in designated[0] or policy.team_id not in designated[0]):
        raise RuntimeError('The app must retain a team-based, version-independent designated requirement')
    embedded = command('/usr/bin/codesign', '--display', '--entitlements', '-', '--xml', str(app))
    if plistlib.loads(embedded) != plistlib.loads(policy.entitlements.read_bytes()):
        raise RuntimeError('The app entitlements differ from the committed entitlements')


def verify_notarized(path):
    """Gatekeeper's requirement: Apple's notary service issued a ticket for this code."""
    command('/usr/bin/codesign', '--verify', '--strict', '--check-notarization', '-R', '=notarized', str(path),
            timeout=120)


def verify_dmg(dmg, policy=DEVELOPER_ID):
    command('/usr/bin/codesign', '--verify', '--strict', '-R', '=' + policy.signer, str(dmg))
    command('/usr/bin/xcrun', 'stapler', 'validate', str(dmg), timeout=120)
    verify_notarized(dmg)


def keychain_search_list():
    # Read paths only, never the contents of any pre-existing keychain.
    try:
        paths = shlex.split(command('/usr/bin/security', 'list-keychains', '-d', 'user').decode())
    except (UnicodeDecodeError, ValueError):
        raise RuntimeError('Unable to parse the keychain search list') from None
    if any(not Path(path).is_absolute() or '\x00' in path or '\n' in path for path in paths):
        raise RuntimeError('Unable to parse the keychain search list')
    return paths


def check_signer(public_pem, policy):
    subject = command('openssl', 'x509', '-noout', '-subject', '-nameopt', 'multiline,utf8,-esc_msb',
                      input=public_pem).decode()
    fields = {key.strip(): value.strip() for key, _, value in
              (line.partition('=') for line in subject.splitlines()[1:])}
    if (fields.get('organizationalUnitName') != policy.team_id
            or not fields.get('commonName', '').startswith(policy.name_prefix)):
        raise RuntimeError('The signing identity does not belong to the pinned team')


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


def on_github():
    return os.environ.get('GITHUB_ACTIONS') == 'true'


def credential(name):
    """Return a private file of the owner's credentials directory. Contents are never printed."""
    path = Path(os.environ.get(CREDENTIALS_VARIABLE) or DEFAULT_CREDENTIALS).expanduser() / name
    if not path.is_file():
        raise RuntimeError('Release credential is missing: ' + name)
    if path.stat().st_mode & 0o077:
        raise RuntimeError('Release credential must only be readable by its owner: ' + name)
    return path


def local_identity(policy):
    require_modern_openssl()
    private_key = credential('developer-id.key').read_bytes()
    certificate = certificate_pem(credential('developer-id.cer'))
    intermediate = certificate_pem(credential('DeveloperIDG2CA.cer'))
    check_identity(private_key, certificate, intermediate, policy)
    return package_identity(private_key, certificate, intermediate)


def load_identity(policy):
    """Read the identity and pin its signer before any Keychain use."""
    if SECRET_NAME in os.environ or on_github():
        try:
            identity = base64.b64decode(os.environ.pop(SECRET_NAME, ''), validate=True)
            if not identity:
                raise ValueError()
        except ValueError:
            raise RuntimeError('The dedicated code signing identity is missing or invalid') from None
    else:
        identity = local_identity(policy)
    public_pem = command('openssl', 'pkcs12', '-passin', 'pass:' + PKCS12_PASSWORD, '-clcerts', '-nokeys',
                         input=identity)
    check_signer(public_pem, policy)
    fingerprint = hashlib.sha1(command('openssl', 'x509', '-outform', 'DER', input=public_pem)).hexdigest()
    return identity, fingerprint


@contextmanager
def signing_arguments(policy):
    """Yield codesign arguments bound to a disposable keychain, then restore and delete it."""
    if sys.platform != 'darwin':
        raise RuntimeError('App code signing requires macOS')
    if on_github() and os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        raise RuntimeError('GitHub jobs may only sign on a disposable GitHub-hosted runner')
    identity, fingerprint = load_identity(policy)
    with tempfile.TemporaryDirectory(prefix='worklog-signing-') as temporary:
        directory = Path(temporary)
        p12 = directory / 'identity.p12'
        # No private material under the checkout, artifact directory, or user home.
        with p12.open('xb') as stream:
            os.chmod(p12, 0o600)
            stream.write(identity)
        keychain = str(directory / 'release.keychain-db')
        password = secrets.token_urlsafe(32)
        previous_keychains = keychain_search_list()
        try:
            command('/usr/bin/security', 'create-keychain', '-p', password, keychain)
            command('/usr/bin/security', 'set-keychain-settings', '-lut', '3600', keychain)
            command('/usr/bin/security', 'unlock-keychain', '-p', password, keychain)
            command('/usr/bin/security', 'import', str(p12), '-k', keychain,
                    '-P', PKCS12_PASSWORD, '-T', '/usr/bin/codesign')
            p12.unlink()
            command('/usr/bin/security', 'set-key-partition-list', '-S', 'apple-tool:,apple:',
                    '-s', '-k', password, keychain)
            # --keychain only RESTRICTS a search; it does not add the keychain
            # to the search list (Apple DTS forums/thread/728073). On the owner's
            # Mac other apps must still find their keychains, so only append it.
            visible = [] if on_github() else previous_keychains
            command('/usr/bin/security', 'list-keychains', '-d', 'user', '-s', *visible, keychain)
            yield ('/usr/bin/codesign', '--force', '--sign', fingerprint, '--keychain', keychain,
                   '--timestamp' if policy.apple else '--timestamp=none')
        finally:
            try:
                if not on_github():
                    # Keep keychains that another app added or removed in the meantime.
                    previous_keychains = [path for path in keychain_search_list()
                                          if os.path.realpath(path) != os.path.realpath(keychain)]
                command('/usr/bin/security', 'list-keychains', '-d', 'user', '-s', *previous_keychains)
                if keychain_search_list() != previous_keychains:
                    raise RuntimeError('The original keychain search list was not restored')
            finally:
                command('/usr/bin/security', 'delete-keychain', keychain)


def codesign_app(app, codesign, policy=DEVELOPER_ID):
    for nested in SPARKLE_CODE:
        # Sparkle's documented manual signing: keep only Downloader's own entitlements.
        keep = ('--preserve-metadata=entitlements',) if nested.endswith('Downloader.xpc') else ()
        command(*codesign, '--options', 'runtime', *keep, str(app / nested), timeout=120)
    explicit = () if policy.apple else ('--requirements', '=designated => ' + requirement(policy))
    command(*codesign, '--options', 'runtime', '--entitlements', str(policy.entitlements), *explicit, str(app),
            timeout=120)


def sign(app, policy=DEVELOPER_ID):
    app = Path(app).resolve()
    with (app / 'Contents/Info.plist').open('rb') as stream:
        if plistlib.load(stream).get('CFBundleIdentifier') != BUNDLE_ID:
            raise RuntimeError('Refusing to sign an unexpected app bundle identifier')
    with signing_arguments(policy) as codesign:
        codesign_app(app, codesign, policy)
    verify(app, policy)


def sign_dmg(dmg, policy=DEVELOPER_ID):
    dmg = Path(dmg).resolve()
    with signing_arguments(policy) as codesign:
        command(*codesign, str(dmg), timeout=120)
    command('/usr/bin/codesign', '--verify', '--strict', '-R', '=' + policy.signer, str(dmg))


ACTIONS = {'sign': sign, 'verify': verify, 'sign-dmg': sign_dmg, 'verify-dmg': verify_dmg,
           'verify-notarized': verify_notarized}


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ACTIONS:
        raise RuntimeError('Usage: code_signing.py ' + '|'.join(ACTIONS) + ' <WorkLog.app or dmg>')
    if sys.platform != 'darwin':
        raise RuntimeError('App code signing verification requires macOS')
    ACTIONS[sys.argv[1]](sys.argv[2])
    print('Completed Developer ID ' + sys.argv[1] + ': ' + Path(sys.argv[2]).name)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError, ValueError) as error:
        # RuntimeError messages above never contain arguments, input, or credentials.
        detail = str(error) if type(error) is RuntimeError else type(error).__name__
        sys.exit('Code signing failed: ' + detail)
