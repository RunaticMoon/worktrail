"""Developer ID registration; gh is always mocked and every identity is freshly generated."""
import base64
import importlib.util
import io
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    'code_signing_provision',
    Path(__file__).resolve().parents[1] / 'provision-code-signing-key.py',
)
provision = importlib.util.module_from_spec(spec)
spec.loader.exec_module(provision)
signing = sys.modules['code_signing']


class SecretListTests(unittest.TestCase):
    def test_only_the_dedicated_secret_name_matches(self):
        for names, expected in (([], False), (['WORKLOG_CODESIGN_P12'], False), ([provision.SECRET_NAME], True)):
            with self.subTest(names=names):
                response = json.dumps([{'name': name} for name in names]).encode()
                with patch.object(provision, 'command', return_value=response) as command:
                    self.assertEqual(provision.secret_exists(), expected)
                command.assert_called_once_with('gh', 'secret', 'list', '--repo', provision.REPOSITORY,
                                                '--json', 'name')

    def test_malformed_secret_list_fails_closed_without_echoing_output(self):
        for invalid in (b'fake private data', b'{"private": "fake private data"}',
                        b'[{"name": 4}]', b'["fake private data"]'):
            with self.subTest(response=invalid):
                with patch.object(provision, 'command', return_value=invalid):
                    with self.assertRaisesRegex(RuntimeError, '^Unable to validate existing GitHub secret names.$'):
                        provision.secret_exists()


class CommandTests(unittest.TestCase):
    def test_nonzero_exit_never_echoes_stdin_stdout_or_stderr(self):
        secret = b'fake private material'
        result = subprocess.CompletedProcess(['openssl'], 1, secret, secret)
        with patch.object(provision.subprocess, 'run', return_value=result):
            with self.assertRaisesRegex(RuntimeError, '^Command failed: openssl$'):
                provision.command('openssl', 'pkcs12', input=secret)

    def test_os_error_is_sanitized(self):
        with patch.object(provision.subprocess, 'run', side_effect=OSError('fake private material')):
            with self.assertRaisesRegex(RuntimeError, '^Unable to run command: openssl$'):
                provision.command('openssl', 'version')

    def test_openssl_version_gate(self):
        for version in (b'LibreSSL 3.3.6', b'OpenSSL 1.1.1w'):
            with self.subTest(version=version), patch.object(signing, 'command', return_value=version):
                with self.assertRaisesRegex(RuntimeError, 'OpenSSL 3 or later is required'):
                    provision.require_modern_openssl()
        for version in (b'OpenSSL 3.0.2 15 Mar 2022', b'OpenSSL 4.1.0 23 Oct 2026'):
            with self.subTest(version=version), patch.object(signing, 'command', return_value=version):
                provision.require_modern_openssl()


def modern_openssl_available():
    if not shutil.which('openssl'):
        return False
    try:
        provision.require_modern_openssl()
    except RuntimeError:
        return False
    return True


def openssl(*args, input=None):
    return provision.command('openssl', *args, input=input)


def new_key():
    return openssl('genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048')


@unittest.skipUnless(modern_openssl_available(), 'OpenSSL 3 or later is required for a real identity round trip')
class IdentityTests(unittest.TestCase):
    """A fake CA stands in for Apple's Developer ID intermediate."""

    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.root = Path(temporary.name)
        cls.ca = cls.issue_ca('intermediate')
        cls.other_ca = cls.issue_ca('other')
        cls.key = cls.root / 'leaf.key'
        cls.key.write_bytes(new_key())
        cls.certificate = cls.issue('leaf', '/CN=Developer ID Application: Fake (976KFG2B34)/OU=976KFG2B34')

    @classmethod
    def issue_ca(cls, name):
        key, certificate = cls.root / (name + '.key'), cls.root / (name + '.cer')
        key.write_bytes(new_key())
        certificate.write_bytes(openssl('req', '-new', '-x509', '-key', str(key), '-days', '2', '-outform', 'DER',
                                        '-subj', '/CN=Fake ' + name, '-addext', 'basicConstraints=critical,CA:TRUE'))
        return certificate

    @classmethod
    def issue(cls, name, subject):
        extensions = cls.root / 'extensions'
        # Apple marks its Developer ID extension critical, which OpenSSL does not know.
        extensions.write_text('basicConstraints=critical,CA:FALSE\nextendedKeyUsage=critical,codeSigning\n'
                              '1.2.840.113635.100.6.1.13=critical,DER:0500\n')
        request = openssl('req', '-new', '-key', str(cls.key), '-subj', subject)
        path = cls.root / (name + '.cer')
        path.write_bytes(openssl('x509', '-req', '-CA', str(cls.ca), '-CAkey', str(cls.root / 'intermediate.key'),
                                 '-days', '2', '-extfile', str(extensions), '-outform', 'DER', input=request))
        return path

    def provision(self, existing=(), **overrides):
        """Run the real checks and packaging; only gh is replaced."""
        real, uploads = provision.command, []

        def command(*args, input=None):
            if args[0] != 'gh':
                return real(*args, input=input)
            if args[2] == 'list':
                return json.dumps([{'name': name} for name in existing]).encode()
            uploads.append((args, input))
            return b''

        inputs = {'key': self.key, 'certificate': self.certificate, 'intermediate': self.ca, **overrides}
        output = io.StringIO()
        try:
            with patch.object(provision, 'command', side_effect=command), redirect_stdout(output):
                provision.provision(**inputs)
        finally:
            self.uploads = uploads
        return output.getvalue()

    def test_registers_identity_with_chain_and_prints_no_private_material(self):
        output = self.provision()
        (args, uploaded), = self.uploads
        self.assertEqual(args, ('gh', 'secret', 'set', 'WORKLOG_DEVELOPER_ID_P12', '--repo', provision.REPOSITORY))
        self.assertEqual(output, 'Developer ID signing secret registered: WORKLOG_DEVELOPER_ID_P12\n')
        pkcs12 = base64.b64decode(uploaded, validate=True)
        unlock = ('pkcs12', '-passin', 'pass:' + signing.PKCS12_PASSWORD)
        leaf = openssl(*unlock, '-clcerts', '-nokeys', input=pkcs12)
        self.assertEqual(openssl('x509', '-outform', 'DER', input=leaf), self.certificate.read_bytes())
        issuer = openssl(*unlock, '-cacerts', '-nokeys', input=pkcs12)
        self.assertEqual(openssl('x509', '-outform', 'DER', input=issuer), self.ca.read_bytes())
        private = openssl(*unlock, '-nocerts', '-nodes', input=pkcs12)
        self.assertEqual(openssl('pkey', '-pubout', input=private),
                         openssl('pkey', '-pubout', input=self.key.read_bytes()))
        info = subprocess.run(['openssl', *unlock, '-info', '-noout'], input=pkcs12, capture_output=True)
        # The container that macOS `security import` supports.
        self.assertIn(b'MAC: sha1,', info.stderr)
        self.assertIn(b'Shrouded Keybag: pbeWithSHA1And3-KeyTripleDES-CBC', info.stderr)

    def test_existing_secret_is_only_replaced_when_renewing(self):
        with self.assertRaisesRegex(RuntimeError, 'already exists'):
            self.provision(existing=[provision.SECRET_NAME])
        self.assertEqual(self.uploads, [])
        self.provision(existing=[provision.SECRET_NAME], renew=True)
        self.assertEqual(len(self.uploads), 1)

    def test_unusable_inputs_never_reach_github(self):
        other_key = self.root / 'other-leaf.key'
        other_key.write_bytes(new_key())
        for message, overrides in (
                ('not issued for this private key', {'key': other_key}),
                ('not issued by the intermediate', {'intermediate': self.other_ca}),
                ('pinned team', {'certificate': self.issue(
                    'team', '/CN=Developer ID Application: Fake (OTHERTEAM1)/OU=OTHERTEAM1')}),
                ('pinned team', {'certificate': self.issue(
                    'kind', '/CN=Apple Distribution: Fake (976KFG2B34)/OU=976KFG2B34')})):
            with self.subTest(message=message):
                with self.assertRaisesRegex(RuntimeError, message):
                    self.provision(**overrides)
                self.assertEqual(self.uploads, [])


if __name__ == '__main__':
    unittest.main()
