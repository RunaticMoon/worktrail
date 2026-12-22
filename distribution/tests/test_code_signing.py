"""Persistent release identity checks; all key material is newly generated or fake.

Linux runs the isolated orchestration tests. macOS checks also sign distinct
executables, without reading the login Keychain.
"""
import base64
import hashlib
import importlib.util
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock


DISTRIBUTION = Path(__file__).resolve().parents[1]


def load_script(name, filename):
    spec = importlib.util.spec_from_file_location(name, DISTRIBUTION / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


signing = load_script('worklog_code_signing', 'code_signing.py')
provision = load_script('worklog_code_signing_provision_fixture', 'provision-code-signing-key.py')


def fake_policy(team_id, entitlements=signing.ENTITLEMENTS):
    return signing.Policy(team_id, 'Fake Signing: ', f'certificate leaf[subject.OU] = "{team_id}"',
                          entitlements, apple=False)


def fake_identity(team_id):
    """Fresh self-signed certificate; no existing identity or credential is read."""
    private_key = provision.command('openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048')
    certificate = provision.command(
        'openssl', 'req', '-new', '-x509', '-key', '/dev/stdin', '-sha256', '-days', '2',
        '-subj', f'/CN=Fake Signing: WorkLog ({team_id})/OU={team_id}/O=WorkLog Test',
        '-addext', 'basicConstraints=critical,CA:FALSE', '-addext', 'keyUsage=critical,digitalSignature',
        '-addext', 'extendedKeyUsage=critical,codeSigning', input=private_key)
    return certificate, provision.package_identity(private_key, certificate)


POLICY = fake_policy('FAKETEAM01')
SUBJECT = ('subject=\n    commonName                = Fake Signing: WorkLog (FAKETEAM01)\n'
           '    organizationalUnitName    = FAKETEAM01\n').encode()


# File-based Keychain routing follows Apple's TN3137: additions explicitly name
# kSecUseKeychain, and queries are limited to kSecMatchSearchList. Neither API
# below can fall back to the login/default keychain.
# https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains
KEYCHAIN_FIXTURE_SOURCE = r'''
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

static volatile const int fixture_version = FIXTURE_VERSION;
static const unsigned char fake_value[] = "WorkLog fake integration fixture";

static int access_fixture(const char *operation, const char *keychain_path) {
    SecKeychainRef keychain = NULL;
    OSStatus status = SecKeychainOpen(keychain_path, &keychain);
    if (status != errSecSuccess) {
        fprintf(stderr, "Keychain fixture open status=%d\n", (int)status);
        return 10;
    }
    CFMutableDictionaryRef query = CFDictionaryCreateMutable(
        NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(query, kSecAttrService, CFSTR("dev.worklog.test.signing-continuity"));
    CFDictionarySetValue(query, kSecAttrAccount, CFSTR("fake-test-account"));
    CFDataRef expected = CFDataCreate(NULL, fake_value, sizeof(fake_value) - 1);
    int result = 0;
    if (strcmp(operation, "create") == 0) {
        CFDictionarySetValue(query, kSecUseKeychain, keychain);
        CFDictionarySetValue(query, kSecValueData, expected);
        status = SecItemAdd(query, NULL);
        if (status != errSecSuccess) result = 11;
    } else {
        const void *keychains[] = { keychain };
        CFArrayRef search_list = CFArrayCreate(NULL, keychains, 1, &kCFTypeArrayCallBacks);
        CFDictionarySetValue(query, kSecMatchSearchList, search_list);
        CFDictionarySetValue(query, kSecMatchLimit, kSecMatchLimitOne);
        CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
        CFTypeRef stored = NULL;
        status = SecItemCopyMatching(query, &stored);
        if (status != errSecSuccess) {
            result = 12;
        } else if (!stored || CFGetTypeID(stored) != CFDataGetTypeID() || !CFEqual(stored, expected)) {
            result = 13;
        }
        if (stored) CFRelease(stored);
        CFRelease(search_list);
    }
    // Only status codes are printed, never Keychain data.
    if (result) fprintf(stderr, "Keychain fixture %s status=%d\n", operation, (int)status);
    CFRelease(expected);
    CFRelease(query);
    CFRelease(keychain);
    return result;
}

int main(int argc, const char *argv[]) {
    if (argc != 3 || fixture_version < 1 ||
        (strcmp(argv[1], "create") != 0 && strcmp(argv[1], "read") != 0)) return 2;
    Boolean previously_allowed = true;
    if (SecKeychainGetUserInteractionAllowed(&previously_allowed) != errSecSuccess) return 3;
    // An ACL prompt is a test failure, not a modal dialog that can hang CI.
    if (SecKeychainSetUserInteractionAllowed(false) != errSecSuccess) return 4;
    int result = access_fixture(argv[1], argv[2]);
    if (SecKeychainSetUserInteractionAllowed(previously_allowed) != errSecSuccess && result == 0) return 5;
    return result;
}
'''


def make_app(root, name='WorkLog', bundle_id=signing.BUNDLE_ID, version=1):
    app = Path(root) / (name + '.app')
    contents = app / 'Contents'
    (contents / 'MacOS').mkdir(parents=True)
    with (contents / 'Info.plist').open('wb') as stream:
        plistlib.dump({
            'CFBundleIdentifier': bundle_id,
            'CFBundleExecutable': 'WorkLog',
            'CFBundlePackageType': 'APPL',
            'CFBundleVersion': str(version),
            'CFBundleShortVersionString': '1.0.' + str(version),
        }, stream)
    return app


def add_fake_sparkle(app, binary):
    """The layout of Sparkle.framework, with one harmless executable everywhere."""
    framework = app / signing.SPARKLE
    current = framework / 'Versions/B'

    def bundle(path, name, package_type, executable):
        executable.parent.mkdir(parents=True)
        shutil.copy2(binary, executable)
        path.mkdir(parents=True, exist_ok=True)
        with (path / 'Info.plist').open('wb') as stream:
            plistlib.dump({'CFBundleIdentifier': 'dev.worklog.test.' + name, 'CFBundleExecutable': executable.name,
                           'CFBundlePackageType': package_type, 'CFBundleVersion': '1'}, stream)

    current.mkdir(parents=True)
    shutil.copy2(binary, current / 'Sparkle')
    shutil.copy2(binary, current / 'Autoupdate')
    for name, folder, package_type in (('Installer', 'XPCServices/Installer.xpc', 'XPC!'),
                                       ('Downloader', 'XPCServices/Downloader.xpc', 'XPC!'),
                                       ('Updater', 'Updater.app', 'APPL')):
        contents = current / folder / 'Contents'
        bundle(contents, name, package_type, contents / 'MacOS' / name)
    (current / 'Resources').mkdir()
    with (current / 'Resources/Info.plist').open('wb') as stream:
        plistlib.dump({'CFBundleIdentifier': 'dev.worklog.test.Sparkle', 'CFBundleExecutable': 'Sparkle',
                       'CFBundlePackageType': 'FMWK', 'CFBundleVersion': '1'}, stream)
    (framework / 'Versions/Current').symlink_to('B')
    for name in ('Sparkle', 'Autoupdate', 'Updater.app', 'XPCServices', 'Resources'):
        (framework / name).symlink_to('Versions/Current/' + name)


class SigningTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='worklog-signing-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.app = make_app(self.root)
        self.der = b'fake public signing certificate'
        self.p12 = b'fake disposable signing identity'
        self.encoded = base64.b64encode(self.p12).decode('ascii')
        self.platform = mock.patch.object(signing.sys, 'platform', 'darwin')
        self.platform.start()
        self.addCleanup(self.platform.stop)
        runner = mock.patch.dict(os.environ, {'RUNNER_ENVIRONMENT': 'github-hosted', 'GITHUB_ACTIONS': 'true'})
        runner.start()
        self.addCleanup(runner.stop)

    def test_release_requirement_pins_apple_developer_id_team_and_bundle_id(self):
        expected = signing.requirement()
        self.assertEqual(signing.TEAM_ID, '976KFG2B34')
        for clause in ('identifier "dev.worklog.WorkLog" and anchor apple generic and ',
                       'certificate 1[field.1.2.840.113635.100.6.2.6] exists',
                       'certificate leaf[field.1.2.840.113635.100.6.1.13] exists',
                       'certificate leaf[subject.OU] = "976KFG2B34"'):
            self.assertIn(clause, expected)
        self.assertNotIn(' or ', expected)
        self.assertNotIn('cdhash', expected)

    def test_release_entitlements_allow_only_the_microphone(self):
        # Library validation, JIT and debugging exceptions would weaken the hardened runtime.
        self.assertEqual(plistlib.loads(signing.ENTITLEMENTS.read_bytes()),
                         {'com.apple.security.device.audio-input': True})

    def test_missing_or_invalid_identity_stops_before_any_keychain_operation(self):
        for encoded in ('', 'not base64!', 'YW Jj', '\uD55C\uAE00'):
            with self.subTest(encoded=encoded):
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: encoded}):
                    with mock.patch.object(signing, 'command') as command:
                        with self.assertRaisesRegex(RuntimeError, 'identity is missing or invalid'):
                            signing.sign(self.app, POLICY)
                    command.assert_not_called()

    def test_wrong_bundle_identifier_stops_before_any_keychain_operation(self):
        app = make_app(self.root, name='Other', bundle_id='dev.other.App')
        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command') as command:
                with self.assertRaisesRegex(RuntimeError, 'unexpected app bundle identifier'):
                    signing.sign(app, POLICY)
            command.assert_not_called()

    def test_github_jobs_refuse_to_sign_outside_disposable_runners(self):
        for runner in ('self-hosted', ''):
            with self.subTest(runner=runner):
                with mock.patch.dict(os.environ, {'RUNNER_ENVIRONMENT': runner}):
                    with mock.patch.object(signing, 'command') as command:
                        with self.assertRaisesRegex(RuntimeError, 'disposable GitHub-hosted runner'):
                            signing.sign(self.app, POLICY)
                    command.assert_not_called()

    def test_malformed_pkcs12_stops_before_any_keychain_operation(self):
        # Real OpenSSL parses fake bytes; no macOS command may be reached.
        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command', wraps=signing.command) as command:
                with self.assertRaisesRegex(RuntimeError, 'Code signing command failed: openssl'):
                    signing.sign(self.app, POLICY)
        self.assertTrue(command.call_args_list)
        self.assertTrue(all(call.args[0] == 'openssl' for call in command.call_args_list))

    def test_identity_of_another_team_or_kind_stops_before_any_keychain_operation(self):
        for subject in (SUBJECT.replace(b'= FAKETEAM01', b'= OTHERTEAM1'),
                        SUBJECT.replace(b'Fake Signing: ', b'Apple Development: '), b'subject=\n'):
            with self.subTest(subject=subject):
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
                    with mock.patch.object(signing, 'command', return_value=subject) as command:
                        with self.assertRaisesRegex(RuntimeError, 'does not belong to the pinned team'):
                            signing.sign(self.app, POLICY)
                self.assertTrue(command.call_args_list)
                self.assertTrue(all(call.args[0] == 'openssl' for call in command.call_args_list))

    def test_owner_mac_keeps_its_keychains_visible_and_concurrent_changes(self):
        added = '/tmp/added by another app.keychain-db'

        def other_app(state, args):
            if args[0] == '/usr/bin/codesign' and added not in state['search_list']:
                state['search_list'].insert(0, added)

        state, run = self.mock_signing_commands(other_app, visible=True)
        with mock.patch.dict(os.environ, {'GITHUB_ACTIONS': '', 'RUNNER_ENVIRONMENT': ''}):
            with mock.patch.object(signing, 'local_identity', return_value=self.p12) as identity:
                with mock.patch.object(signing, 'command', side_effect=run):
                    with mock.patch.object(signing, 'verify'):
                        signing.sign(self.app, POLICY)
        identity.assert_called_once_with(POLICY)
        self.assertEqual(state['search_list'], [added] + state['previous'])
        self.assertTrue(state['deleted'])

    def test_github_never_falls_back_to_local_credentials(self):
        with mock.patch.object(signing, 'local_identity') as identity:
            with self.assertRaisesRegex(RuntimeError, 'identity is missing or invalid'):
                signing.sign(self.app, POLICY)
        identity.assert_not_called()

    def test_credentials_must_exist_and_be_private(self):
        with mock.patch.dict(os.environ, {signing.CREDENTIALS_VARIABLE: str(self.root)}):
            with self.assertRaisesRegex(RuntimeError, 'credential is missing: developer-id.key'):
                signing.credential('developer-id.key')
            path = self.root / 'developer-id.key'
            path.write_bytes(b'fake key')
            for mode, allowed in ((0o644, False), (0o640, False), (0o600, True), (0o400, True)):
                with self.subTest(mode=oct(mode)):
                    path.chmod(mode)
                    if allowed:
                        self.assertEqual(signing.credential('developer-id.key'), path)
                    else:
                        with self.assertRaisesRegex(RuntimeError, 'only be readable by its owner'):
                            signing.credential('developer-id.key')

    def mock_signing_commands(self, intercept=None, visible=False):
        previous = ['/Users/fake/Library/Keychains/login.keychain-db',
                    '/tmp/another fake.keychain-db']
        state = {'previous': previous, 'search_list': previous.copy(),
                 'keychain': None, 'private': None, 'deleted': False, 'snapshots': 0}

        def run(*args, **kwargs):
            self.assertNotIn(signing.SECRET_NAME, os.environ)
            self.assertNotIn('/usr/bin/sudo', args)
            self.assertNotIn('add-trusted-cert', args)
            self.assertNotIn('remove-trusted-cert', args)
            if intercept is not None:
                intercept(state, args)
            if args[:2] == ('openssl', 'pkcs12'):
                self.assertEqual(kwargs['input'], self.p12)
                self.assertIn('-nokeys', args)
                return b'fake public PEM'
            if args[:2] == ('openssl', 'x509'):
                return SUBJECT if '-subject' in args else self.der
            if args[:2] == ('/usr/bin/security', 'list-keychains'):
                self.assertEqual(args[2:4], ('-d', 'user'))
                if '-s' in args:
                    state['search_list'] = list(args[5:])
                else:
                    state['snapshots'] += 1
                    return ''.join('    "' + path + '"\n' for path in state['search_list']).encode()
            if args[:2] == ('/usr/bin/security', 'create-keychain'):
                self.assertGreater(state['snapshots'], 0, 'snapshot must precede keychain creation')
                state['keychain'] = Path(args[-1])
                # Keychain creation can change the default search list itself.
                state['search_list'].append(str(state['keychain']))
                state['private'] = state['keychain'].with_name('identity.p12')
                self.assertEqual(state['private'].read_bytes(), self.p12)
                self.assertEqual(stat.S_IMODE(state['private'].stat().st_mode), 0o600)
            if args[0] == '/usr/bin/codesign':
                others = [path for path in state['search_list'] if path != str(state['keychain'])]
                self.assertIn(str(state['keychain']), state['search_list'])
                self.assertEqual(set(state['previous']) <= set(others), visible)
                self.assertTrue(visible or not others)
                self.assertEqual(args[args.index('--keychain') + 1], str(state['keychain']))
                self.assertFalse(state['private'].exists())
            if args[:2] == ('/usr/bin/security', 'delete-keychain'):
                self.assertEqual(args[-1], str(state['keychain']))
                state['deleted'] = True
            return b''

        return state, run

    def test_signing_failure_restores_search_list_and_removes_temporary_material(self):
        for failure in ('import', 'restrict', 'codesign', 'codesign timeout'):
            with self.subTest(failure=failure):
                def fail(state, args):
                    at_import = args[:2] == ('/usr/bin/security', 'import')
                    at_restrict = (args[:5] == ('/usr/bin/security', 'list-keychains', '-d', 'user', '-s')
                                   and list(args[5:]) != state['previous'])
                    at_codesign = args[0] == '/usr/bin/codesign'
                    if ((failure == 'import' and at_import) or
                        (failure == 'restrict' and at_restrict) or
                        (failure.startswith('codesign') and at_codesign)):
                        raise RuntimeError('simulated ' + failure)

                state, run = self.mock_signing_commands(fail)
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
                    with mock.patch.object(signing, 'command', side_effect=run) as command:
                        with mock.patch.object(signing, 'verify') as verify:
                            with self.assertRaisesRegex(RuntimeError, 'simulated ' + failure):
                                signing.sign(self.app, POLICY)
                verify.assert_not_called()
                self.assertEqual(state['search_list'], state['previous'])
                self.assertEqual(state['snapshots'], 2)
                self.assertTrue(state['deleted'])
                self.assertEqual(command.call_args.args,
                                 ('/usr/bin/security', 'delete-keychain', str(state['keychain'])))
                self.assertFalse(state['keychain'].parent.exists())
                self.assertFalse(state['private'].exists())

    def test_restore_failure_still_deletes_temporary_keychain_and_skips_verification(self):
        for failure in ('failed', 'timed out'):
            with self.subTest(failure=failure):
                def fail(state, args):
                    if (args[:5] == ('/usr/bin/security', 'list-keychains', '-d', 'user', '-s')
                            and list(args[5:]) == state['previous']):
                        raise RuntimeError('simulated search list restore ' + failure)

                state, run = self.mock_signing_commands(fail)
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
                    with mock.patch.object(signing, 'command', side_effect=run):
                        with mock.patch.object(signing, 'verify') as verify:
                            with self.assertRaisesRegex(RuntimeError, 'simulated search list restore ' + failure):
                                signing.sign(self.app, POLICY)
                verify.assert_not_called()
                self.assertTrue(state['deleted'])
                self.assertFalse(state['keychain'].parent.exists())

    def test_restore_readback_mismatch_fails_even_when_security_reports_success(self):
        state, run = self.mock_signing_commands()
        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command', side_effect=run):
                with mock.patch.object(signing, 'keychain_search_list',
                                       side_effect=[state['previous'], ['/tmp/unexpected.keychain-db']]):
                    # The helper is mocked, so mark the initial snapshot for the
                    # separate command fixture's creation-order assertion.
                    state['snapshots'] = 1
                    with mock.patch.object(signing, 'verify') as verify:
                        with self.assertRaisesRegex(RuntimeError, 'search list was not restored'):
                            signing.sign(self.app, POLICY)
        verify.assert_not_called()
        self.assertTrue(state['deleted'])
        self.assertFalse(state['keychain'].parent.exists())

    def test_verification_runs_only_after_search_list_and_temporary_keychain_are_restored(self):
        state, run = self.mock_signing_commands()

        def verify(app, certificate):
            self.assertEqual(state['search_list'], state['previous'])
            self.assertEqual(state['snapshots'], 2)
            self.assertTrue(state['deleted'])
            self.assertFalse(state['keychain'].parent.exists())

        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command', side_effect=run):
                with mock.patch.object(signing, 'verify', side_effect=verify) as verification:
                    signing.sign(self.app, POLICY)
        verification.assert_called_once_with(self.app.resolve(), POLICY)

    def test_unsafe_search_list_snapshot_stops_before_keychain_creation(self):
        def run(*args, **kwargs):
            if args[:2] == ('openssl', 'x509'):
                return SUBJECT if '-subject' in args else self.der
            if args[:2] == ('/usr/bin/security', 'list-keychains'):
                self.assertNotIn('-s', args)
                return b'"/tmp/unterminated.keychain-db'
            self.assertEqual(args[:2], ('openssl', 'pkcs12'))
            return b'fake public PEM'

        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command', side_effect=run):
                with mock.patch.object(signing, 'verify') as verify:
                    with self.assertRaisesRegex(RuntimeError, 'parse the keychain search list'):
                        signing.sign(self.app, POLICY)
        verify.assert_not_called()

    def test_nested_code_is_signed_inside_out_with_hardened_runtime(self):
        for policy, timestamp in ((signing.DEVELOPER_ID, '--timestamp'), (POLICY, '--timestamp=none')):
            with self.subTest(timestamp=timestamp):
                state, run = self.mock_signing_commands()
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
                    with mock.patch.object(signing, 'command', side_effect=run) as command:
                        with mock.patch.object(signing, 'verify'), mock.patch.object(signing, 'check_signer'):
                            signing.sign(self.app, policy)
                calls = [call.args for call in command.call_args_list if call.args[0] == '/usr/bin/codesign']
                app = self.app.resolve()
                self.assertEqual([args[-1] for args in calls],
                                 [str(app / nested) for nested in signing.SPARKLE_CODE] + [str(app)])
                self.assertTrue(signing.SPARKLE_CODE[-1].endswith('Sparkle.framework'))
                for args in calls:
                    self.assertIn(timestamp, args)
                    self.assertEqual(args[args.index('--options') + 1], 'runtime')
                    self.assertEqual(args[args.index('--sign') + 1], hashlib.sha1(self.der).hexdigest())
                    self.assertNotIn('--deep', args)
                self.assertEqual([args[-1].rsplit('/', 1)[1] for args in calls
                                  if '--preserve-metadata=entitlements' in args], ['Downloader.xpc'])
                self.assertEqual([args[-1] for args in calls if '--entitlements' in args], [str(app)])

    def test_dmg_is_signed_with_the_same_identity_then_checked_against_the_team(self):
        dmg = self.root / 'WorkLog.dmg'
        dmg.write_bytes(b'fake image')
        state, run = self.mock_signing_commands()

        def outside_keychain(*args, **kwargs):
            if '--verify' in args:
                self.assertTrue(state['deleted'])
                return b''
            return run(*args, **kwargs)

        with mock.patch.dict(os.environ, {signing.SECRET_NAME: self.encoded}):
            with mock.patch.object(signing, 'command', side_effect=outside_keychain) as command:
                signing.sign_dmg(dmg, POLICY)
        self.assertEqual(command.call_args.args, ('/usr/bin/codesign', '--verify', '--strict', '-R',
                                                  '=' + POLICY.signer, str(dmg.resolve())))
        self.assertEqual(state['search_list'], state['previous'])

    def test_dmg_verification_requires_team_ticket_and_notarization(self):
        for failure in (None, POLICY.signer, 'stapler', '=notarized'):
            with self.subTest(failure=failure):
                def run(*args, **kwargs):
                    if failure and any(failure in arg for arg in args):
                        raise RuntimeError('simulated rejection')
                    return b''

                with mock.patch.object(signing, 'command', side_effect=run) as command:
                    if failure:
                        with self.assertRaisesRegex(RuntimeError, 'simulated rejection'):
                            signing.verify_dmg('fake.dmg', POLICY)
                    else:
                        signing.verify_dmg('fake.dmg', POLICY)
                        self.assertEqual(command.call_count, 3)

    def verify_with(self, designated=None, policy=signing.DEVELOPER_ID, flags='0x10000(runtime)',
                    team=signing.TEAM_ID, timestamp='Timestamp=1 Jan 2027 at 0:00:00', entitlements=None):
        designated = 'designated => ' + signing.requirement(policy) + '\n' if designated is None else designated
        entitlements = policy.entitlements.read_bytes() if entitlements is None else entitlements

        def run(*args, **kwargs):
            if '--requirements' in args:
                return designated.encode('utf-8')
            if '--entitlements' in args:
                return entitlements
            if '--verbose=4' in args:
                return (f'Executable=/fake\nCodeDirectory v=20500 size=1 flags={flags} hashes=1+1\n'
                        f'{timestamp}\nTeamIdentifier={team}\n').encode()
            return b''

        return mock.patch.object(signing, 'command', side_effect=run)

    def test_verify_checks_every_nested_signer_and_the_team_requirement(self):
        with self.verify_with() as command:
            signing.verify(self.app)
        checked = [call.args for call in command.call_args_list if '-R' in call.args]
        self.assertEqual([(args[-2], args[-1]) for args in checked],
                         [('=' + signing.DEVELOPER_ID.signer, str(self.app / nested))
                          for nested in signing.SPARKLE_CODE] + [('=' + signing.requirement(), str(self.app))])

    def test_verify_rejects_replaced_or_version_bound_designated_requirement(self):
        expected = signing.requirement()
        for designated in ('', 'designated => identifier "dev.worklog.WorkLog"\n',
                           'designated => ' + signing.DEVELOPER_ID.signer + '\n',
                           'designated => ' + expected + ' and cdhash H"' + 'a' * 40 + '"\n',
                           ('designated => ' + expected + '\n') * 2):
            with self.subTest(designated=designated):
                with self.verify_with(designated):
                    with self.assertRaisesRegex(RuntimeError, 'version-independent designated requirement'):
                        signing.verify(self.app)

    def test_verify_rejects_code_that_apple_would_not_notarize(self):
        for change, message in (({'flags': '0x0(none)'}, 'Hardened runtime is missing'),
                                ({'timestamp': 'Signed Time=1 Jan 2027'}, 'Secure timestamp is missing'),
                                ({'team': 'OTHERTEAM1'}, 'Unexpected signing team'),
                                ({'entitlements': plistlib.dumps({})}, 'entitlements differ')):
            with self.subTest(change=change):
                with self.verify_with(**change):
                    with self.assertRaisesRegex(RuntimeError, message):
                        signing.verify(self.app)


class KeychainSearchListTests(unittest.TestCase):
    def test_paths_with_spaces_are_preserved_in_order_without_reading_keychain_contents(self):
        with mock.patch.object(signing, 'command', return_value=(
                b'    "/Users/fake/Library/Keychains/login.keychain-db"\n'
                b'    "/tmp/a fake keychain.keychain-db"\n')) as command:
            self.assertEqual(signing.keychain_search_list(), [
                '/Users/fake/Library/Keychains/login.keychain-db', '/tmp/a fake keychain.keychain-db'])
        command.assert_called_once_with('/usr/bin/security', 'list-keychains', '-d', 'user')

    def test_empty_search_list_can_be_restored(self):
        with mock.patch.object(signing, 'command', return_value=b'\n'):
            self.assertEqual(signing.keychain_search_list(), [])

    def test_invalid_path_listing_is_rejected_without_mutation(self):
        for listing in (b'"/tmp/unclosed', b'"relative.keychain-db"', b'""',
                        b'"/tmp/null\x00.keychain-db"', b'"/tmp/new\nline.keychain-db"', b'\xff'):
            with self.subTest(listing=listing):
                with mock.patch.object(signing, 'command', return_value=listing) as command:
                    with self.assertRaisesRegex(RuntimeError, 'parse the keychain search list'):
                        signing.keychain_search_list()
                command.assert_called_once_with('/usr/bin/security', 'list-keychains', '-d', 'user')


class ProcessIsolationTests(unittest.TestCase):
    def test_commands_never_inherit_signing_secret_or_expose_failed_diagnostics(self):
        secret = 'FAKE-SECRET-MUST-NOT-APPEAR'
        for returncode in (0, 1):
            with self.subTest(returncode=returncode):
                result = subprocess.CompletedProcess(['fake-tool'], returncode,
                                                     stdout=b'public result', stderr=secret.encode())
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: secret, 'WORKLOG_TEST': 'visible'}):
                    with mock.patch.object(signing.subprocess, 'run', return_value=result) as run:
                        if returncode:
                            with self.assertRaises(RuntimeError) as raised:
                                signing.command('/fake/fake-tool')
                            self.assertNotIn(secret, str(raised.exception))
                        else:
                            self.assertEqual(signing.command('/fake/fake-tool'), b'public result')
                self.assertNotIn(signing.SECRET_NAME, run.call_args.kwargs['env'])
                self.assertEqual(run.call_args.kwargs['env']['WORKLOG_TEST'], 'visible')

    def test_command_timeout_is_bounded_and_does_not_expose_arguments_or_output(self):
        secret = 'FAKE-CREDENTIAL-IN-ARGS-AND-OUTPUT'
        with mock.patch.object(signing.subprocess, 'run', side_effect=subprocess.TimeoutExpired(
                ['/fake/fake-tool', secret], 30, output=secret.encode(), stderr=secret.encode())) as run:
            with self.assertRaisesRegex(RuntimeError, '^Code signing command timed out: fake-tool$'):
                signing.command('/fake/fake-tool', secret)
        self.assertEqual(run.call_args.kwargs['timeout'], 30)


# Real codesign and Keychain checks. All identities, keychains and items are fresh and
# fake; on the owner's Mac (scripts/check-macos.sh) they are opt-in.
MACOS_CHECKS = sys.platform == 'darwin' and (
    os.environ.get('WORKLOG_MACOS_SIGNING_CHECKS') == '1'
    or (os.environ.get('GITHUB_ACTIONS') == 'true' and os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted'))


@unittest.skipUnless(MACOS_CHECKS, 'requires macOS and WORKLOG_MACOS_SIGNING_CHECKS=1')
class MacOSSigningContinuityTests(unittest.TestCase):
    def test_updated_binary_satisfies_previous_release_requirement_but_another_signer_does_not(self):
        # No existing identity, certificate, private key, or login Keychain is read.
        with tempfile.TemporaryDirectory(prefix='worklog-signing-regression-') as temporary:
            root = Path(temporary)
            _, identity = fake_identity(POLICY.team_id)
            first = make_app(root, name='First', version=1)
            second = make_app(root, name='Second', version=2)
            impostor = make_app(root, name='Impostor', version=3)
            for marker, app in enumerate((first, second, impostor), start=1):
                signing.command('/usr/bin/xcrun', 'clang', '-x', 'c', '-Wno-deprecated-declarations',
                                f'-DFIXTURE_VERSION={marker}', '-framework', 'Security',
                                '-framework', 'CoreFoundation', '-o',
                                str(app / 'Contents/MacOS/WorkLog'), '-',
                                input=KEYCHAIN_FIXTURE_SOURCE.encode())
                add_fake_sparkle(app, app / 'Contents/MacOS/WorkLog')
            self.assertNotEqual((first / 'Contents/MacOS/WorkLog').read_bytes(),
                                (second / 'Contents/MacOS/WorkLog').read_bytes())

            # A renewed certificate of the same team must keep satisfying the requirement.
            _, renewed_identity = fake_identity(POLICY.team_id)
            for app, identity in ((first, identity), (second, renewed_identity)):
                with mock.patch.dict(os.environ, {signing.SECRET_NAME: base64.b64encode(identity).decode()}):
                    signing.sign(app, POLICY)
                signing.verify(app, POLICY)

            first_details = signing.command('/usr/bin/codesign', '--display', '--requirements', '-',
                                            str(first), include_stderr=True)
            first_requirement = next(line.removeprefix('designated => ')
                                     for line in first_details.decode().splitlines()
                                     if line.startswith('designated => '))
            signing.command('/usr/bin/codesign', '--verify', '--strict', '-R', '=' + first_requirement, str(second))

            other_policy = fake_policy('OTHERTEAM1')
            _, other_identity = fake_identity(other_policy.team_id)
            with mock.patch.dict(os.environ, {signing.SECRET_NAME: base64.b64encode(other_identity).decode()}):
                signing.sign(impostor, other_policy)
            with self.assertRaises(RuntimeError):
                signing.command('/usr/bin/codesign', '--verify', '--strict', '-R', '=' + first_requirement, str(impostor))
            with self.assertRaises(RuntimeError):
                signing.verify(impostor, POLICY)

            # The item's ACL belongs to the first signed fixture. A subsequent
            # binary signed by the same team must read it with UI disabled, while
            # a different signer must be refused. All item data is fixed and fake.
            keychain = root / 'fake-items.keychain-db'
            fixture_password = 'fake-test-keychain-password'
            signing.command('/usr/bin/security', 'create-keychain', '-p', fixture_password, str(keychain))
            try:
                signing.command('/usr/bin/security', 'set-keychain-settings', '-lut', '3600', str(keychain))
                signing.command('/usr/bin/security', 'unlock-keychain', '-p', fixture_password, str(keychain))

                def run_fixture(app, operation):
                    return subprocess.run(
                        [str(app / 'Contents/MacOS/WorkLog'), operation, str(keychain)],
                        capture_output=True, timeout=30,
                        env={key: value for key, value in os.environ.items() if key != signing.SECRET_NAME},
                    )

                for app, operation in ((first, 'create'), (first, 'read'), (second, 'read')):
                    result = run_fixture(app, operation)
                    self.assertEqual(result.returncode, 0, result.stderr.decode())
                refused = run_fixture(impostor, 'read')
                self.assertEqual(refused.returncode, 12, refused.stderr.decode())
                self.assertIn(b'Keychain fixture read status=', refused.stderr)
                # A refused signer must not change the item or its authorized ACL.
                result = run_fixture(second, 'read')
                self.assertEqual(result.returncode, 0, result.stderr.decode())
            finally:
                signing.command('/usr/bin/security', 'delete-keychain', str(keychain))


@unittest.skipUnless(MACOS_CHECKS and os.environ.get('WORKLOG_SIGNING_SMOKE_APP'),
                     'requires macOS signing checks and WORKLOG_SIGNING_SMOKE_APP')
class MacOSPackagedAppSigningTests(unittest.TestCase):
    def test_packaged_app_loads_sparkle_after_hardened_runtime_signing(self):
        source = Path(os.environ['WORKLOG_SIGNING_SMOKE_APP']).resolve()
        self.assertTrue((source / 'Contents/Frameworks/Sparkle.framework').is_dir())
        with tempfile.TemporaryDirectory(prefix='worklog-signed-package-test-') as temporary:
            root = Path(temporary)
            app = root / 'WorkLog.app'
            # ditto preserves the versioned framework's nested symlinks/signatures.
            signing.command('/usr/bin/ditto', str(source), str(app))
            # A self-signed identity has no Team ID, so library validation cannot match
            # Sparkle to the app. Only this fake build may disable it; releases must not.
            entitlements = root / 'fake.entitlements'
            entitlements.write_bytes(plistlib.dumps({
                **plistlib.loads(signing.ENTITLEMENTS.read_bytes()),
                'com.apple.security.cs.disable-library-validation': True}))
            policy = fake_policy(POLICY.team_id, entitlements)
            _, identity = fake_identity(policy.team_id)
            with mock.patch.dict(os.environ, {signing.SECRET_NAME: base64.b64encode(identity).decode()}):
                signing.sign(app, policy)
            signing.verify(app, policy)
            with (app / 'Contents/Info.plist').open('rb') as stream:
                executable = plistlib.load(stream)['CFBundleExecutable']
            self.assertEqual(Path(executable).name, executable)
            result = subprocess.run(
                [str(app / 'Contents/MacOS' / executable), '--updater-smoke-test'],
                capture_output=True, timeout=30,
                env={key: value for key, value in os.environ.items() if key != signing.SECRET_NAME},
            )
            self.assertEqual(result.returncode, 0, result.stderr.decode())
            self.assertIn(b'WorkLog Sparkle loader smoke test passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
