"""Exercise client installation with isolated release archives and no host changes."""
import hashlib
import io
import os
from pathlib import Path
import platform
import subprocess
import tarfile
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = '0.4.0-dev.1'


class ClientInstallerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.install_root = self.root / 'client installs'
        machine = platform.machine().lower()
        if os.name == 'nt':
            self.target = 'x86_64-pc-windows-msvc'
            self.ext = '.zip'
            self.binary_ext = '.exe'
        else:
            machine = {'amd64': 'x86_64', 'arm64': 'aarch64'}.get(machine, machine)
            targets = {('Linux', 'x86_64'): 'x86_64-unknown-linux-gnu',
                       ('Linux', 'aarch64'): 'aarch64-unknown-linux-gnu',
                       ('Darwin', 'x86_64'): 'x86_64-apple-darwin',
                       ('Darwin', 'aarch64'): 'aarch64-apple-darwin'}
            self.target = targets.get((platform.system(), machine))
            if not self.target:
                self.skipTest('No matching installer target')
            self.ext = '.tar.gz'
            self.binary_ext = ''
        self.name = f'holepunch-selfhost-{VERSION}-{self.target}'
        self.archive = self.root / (self.name + self.ext)
        self.destination = self.install_root / f'{VERSION}-{self.target}'

    def make_archive(self, *, duplicate=False, missing=False, other_target=False, client_content=b'client fixture'):
        prefix = self.name if not other_target else 'holepunch-selfhost-wrong-platform'
        files = [(f'{prefix}/bin/holepunch-client{self.binary_ext}', client_content),
                 (f'{prefix}/bin/rathole{self.binary_ext}', b'rathole fixture')]
        if missing:
            files.pop()
        if duplicate:
            files.append(files[0])
        if os.name == 'nt':
            with zipfile.ZipFile(self.archive, 'w') as bundle:
                for name, content in files:
                    bundle.writestr(name, content)
        else:
            with tarfile.open(self.archive, 'w:gz') as bundle:
                for name, content in files:
                    info = tarfile.TarInfo(name)
                    info.size = len(content)
                    bundle.addfile(info, io.BytesIO(content))
                # Unrelated paths are never extracted by the client installer.
                info = tarfile.TarInfo('../escape')
                info.size = 6
                bundle.addfile(info, io.BytesIO(b'escape'))
        self.checksum()

    def checksum(self):
        digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        self.archive.with_name(self.archive.name + '.sha256').write_text(f'{digest}  {self.archive.name}\n')

    def run_installer(self, *extra, env=None, install_root=None):
        install_root = self.install_root if install_root is None else install_root
        if os.name == 'nt':
            command = ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                       str(ROOT / 'web/install-client.ps1'), '-Version', VERSION,
                       '-Archive', str(self.archive), '-InstallRoot', str(install_root), *extra]
            return subprocess.run(command, capture_output=True, text=True, env=env, cwd=self.root)
        # Supply the script over stdin exactly like the console's curl | sh command.
        command = ['sh', '-s', '--', '--version', VERSION, '--archive', str(self.archive),
                   '--install-root', str(install_root), *extra]
        return subprocess.run(command, input=(ROOT / 'web/install-client.sh').read_text(),
                              capture_output=True, text=True, env=env, cwd=self.root, start_new_session=True)

    def test_verified_archive_installs_only_the_client_and_can_be_reused(self):
        self.make_archive()
        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.destination / 'bin' / ('holepunch-client' + self.binary_ext)).read_bytes(), b'client fixture')
        self.assertEqual((self.destination / 'bin' / ('rathole' + self.binary_ext)).read_bytes(), b'rathole fixture')
        self.assertFalse((self.root / 'escape').exists())
        self.archive.unlink()
        repeated = self.run_installer()
        self.assertEqual(repeated.returncode, 0, repeated.stderr)
        self.assertIn('Using existing client', repeated.stdout)

    def test_checksum_mismatch_leaves_no_installation(self):
        self.make_archive()
        with self.archive.open('ab') as output:
            output.write(b'tampered')
        result = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('SHA256 verification failed', result.stderr)
        self.assertFalse(self.destination.exists())

    def test_relative_install_root_prints_an_absolute_executable_path(self):
        self.make_archive()
        result = self.run_installer(install_root='relative-install')
        self.assertEqual(result.returncode, 0, result.stderr)
        executable = self.root / 'relative-install' / f'{VERSION}-{self.target}' / 'bin' / ('holepunch-client' + self.binary_ext)
        self.assertTrue(executable.is_file())
        self.assertIn(str(executable.resolve()), result.stdout)

    def test_missing_duplicate_or_wrong_target_is_rejected(self):
        for options in ({'missing': True}, {'duplicate': True}, {'other_target': True}):
            with self.subTest(options=options):
                self.make_archive(**options)
                result = self.run_installer()
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.destination.exists())

    @unittest.skipUnless(os.name == 'nt', 'Windows data directory behavior')
    def test_windows_prints_stable_profile_data_path_when_home_is_unset(self):
        self.make_archive()
        env = os.environ.copy()
        for key in ['HOME', 'HP_CLIENT_DATA', 'HP_CLIENT_TOKEN']:
            env.pop(key, None)
        result = self.run_installer(env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('--data-dir', result.stdout)
        self.assertIn(str(Path(env['USERPROFILE']) / '.holepunch'), result.stdout)
        self.assertIn('Client command: & ', result.stdout)
        env['HP_CLIENT_DATA'] = str(self.root / 'custom-data')
        result = self.run_installer(env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('--data-dir', result.stdout)

    @unittest.skipIf(os.name == 'nt', 'POSIX terminal behavior')
    def test_server_without_terminal_fails_before_installing(self):
        self.make_archive()
        result = self.run_installer('--server', 'https://panel.example.com')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('requires a terminal', result.stderr)
        self.assertFalse(self.destination.exists())

    @unittest.skipIf(os.name == 'nt', 'POSIX terminal behavior')
    def test_piped_script_reads_enrollment_from_controlling_terminal(self):
        import fcntl
        import pty
        import select
        import termios
        import time

        client = (b'#!/bin/sh\n'
                  b'[ "$1" = connect ] && [ "$2" = --server ] && '
                  b'[ "$3" = https://panel.example.com ] || exit 2\n'
                  b'IFS= read -r token\n'
                  b'[ "$token" = fixture-code ] || exit 3\n'
                  b'echo terminal-enrollment-ok\n')
        self.make_archive(client_content=client)
        master, slave = pty.openpty()

        def controlling_terminal():
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        command = ['sh', '-s', '--', '--version', VERSION, '--archive', str(self.archive),
                   '--install-root', str(self.install_root), '--server', 'https://panel.example.com']
        try:
            process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=slave, stderr=slave,
                                       preexec_fn=controlling_terminal)
            os.close(slave)
            slave = None
            process.stdin.write((ROOT / 'web/install-client.sh').read_bytes())
            process.stdin.close()
            os.write(master, b'fixture-code\n')
            output = b''
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.2)[0]:
                    try:
                        chunk = os.read(master, 8192)
                    except OSError:
                        break
                    if not chunk:
                        break
                    output += chunk
                if process.poll() is not None:
                    break
            process.wait(timeout=3)
            self.assertEqual(process.returncode, 0, output.decode(errors='replace'))
            self.assertIn(b'terminal-enrollment-ok', output)
        finally:
            if 'process' in locals() and process.poll() is None:
                process.kill()
                process.wait()
            if slave is not None:
                os.close(slave)
            os.close(master)


if __name__ == '__main__':
    unittest.main()
