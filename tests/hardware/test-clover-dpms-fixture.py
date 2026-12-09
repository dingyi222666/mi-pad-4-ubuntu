#!/usr/bin/env python3
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class DpmsFixture(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.commands = self.root / 'bin'
        self.commands.mkdir()
        script = Path(__file__).with_name('test-clover-dpms.sh').read_text()
        for path in ('/sys/', '/proc/', '/run/', '/etc/', '/tmp/clover-dpms.'):
            script = script.replace(path, f'{self.root}{path}')
        self.script = self.write('dpms.sh', script)
        self.environment = {**os.environ, 'PATH': f'{self.commands}:{os.environ["PATH"]}',
                            'TEST_ROOT': str(self.root), 'LC_ALL': 'C'}
        self.write('etc/clover-local-trial', '')
        self.write('tmp/.keep', '')
        self.write('proc/22/environ', 'HYPRLAND_INSTANCE_SIGNATURE=fixture\0')
        self.write('sys/module/msm/notes/.note.gnu.build-id', b'\0' * 16 + b'\x11' * 20)
        self.manifest = self.write('BUILD-IDS', f'candidate {"11" * 20}\n')
        self.write('sys/class/drm/card0-DSI-1/status', 'connected\n')
        self.mode = self.write('sys/class/drm/card0-DSI-1/dpms', 'Off\n')
        self.power = self.write('sys/class/backlight/backlight/bl_power', '4\n')
        self.command('id', 'echo 0')
        self.command('pgrep', 'case "$*" in *Hyprland*) echo 21;; *) echo 22;; esac')
        self.command('readlink', 'echo /fixture/Hyprland')
        self.command('sleep', '''
if [[ ${SCENARIO:-} == rebound && $(tail -n 1 "$TEST_ROOT/actions") == off ]]; then
    printf 'On\\n' > "$TEST_ROOT/sys/class/drm/card0-DSI-1/dpms"
    printf '0\\n' > "$TEST_ROOT/sys/class/backlight/backlight/bl_power"
fi
''')
        self.command('journalctl', '''
case "$*" in
    *--show-cursor*) echo '-- cursor: fixture-cursor' ;;
    *'--after-cursor fixture-cursor'*)
        case ${SCENARIO:-} in
            diagnostic) echo '[dpu error]vblank timeout: 1000' ;;
            journal_failure) exit 1 ;;
        esac ;;
    *) exit 2 ;;
esac
''')
        self.command('timeout', '''
case "${*: -1}" in
    clients) echo '[]' ;;
    monitors) echo '[{"name":"DSI-1","dpmsStatus":true,"width":1200,"height":1920,"scale":2,"transform":1}]' ;;
    *'action = "on", monitor = "DSI-1"'*) set_state on On 0 ;;
    *'action = "off", monitor = "DSI-1"'*) set_state off Off 4 ;;
    *) exit 2 ;;
esac
''', '''
set_state() {
    printf '%s\\n' "$1" >> "$TEST_ROOT/actions"
    printf '%s\\n' "$2" > "$TEST_ROOT/sys/class/drm/card0-DSI-1/dpms"
    printf '%s\\n' "$3" > "$TEST_ROOT/sys/class/backlight/backlight/bl_power"
    echo ok
}
''')

    def write(self, name, content):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, bytes):
            path.write_bytes(content)
        else:
            path.write_text(content)
        return path

    def command(self, name, body, prefix=''):
        self.write(f'bin/{name}', '#!/usr/bin/env bash\n' + prefix + body + '\n').chmod(0o755)

    def invoke(self, scenario=''):
        return subprocess.run(['bash', self.script, self.manifest, '3'], capture_output=True, text=True,
                              env={**self.environment, 'SCENARIO': scenario}, timeout=10)

    def test_restores_off_and_keeps_evidence(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.mode.read_text(), self.power.read_text()), ('Off\n', '4\n'))
        self.assertIn('cycle 3/3', result.stdout)
        self.assertEqual(len(list((self.root / 'tmp').glob('*/kernel.log'))), 1)

    def test_fails_on_error_even_when_panel_state_recovers(self):
        result = self.invoke('diagnostic')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('vblank timeout', result.stdout)
        self.assertEqual(self.mode.read_text(), 'Off\n')

    def test_fails_closed_when_journal_unavailable(self):
        result = self.invoke('journal_failure')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Could not capture', result.stderr)

    def test_rejects_spontaneous_wake_during_hold(self):
        self.mode.write_text('On\n')
        self.power.write_text('0\n')
        result = self.invoke('rebound')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('left Off/4 during the hold', result.stderr)
        self.assertEqual(self.mode.read_text(), 'On\n')

    def test_rejects_old_module_before_any_display_action(self):
        self.manifest.write_text(f'candidate {"22" * 20}\n')
        result = self.invoke()
        self.assertEqual(result.returncode, 2)
        self.assertFalse((self.root / 'actions').exists())


if __name__ == '__main__':
    unittest.main()
