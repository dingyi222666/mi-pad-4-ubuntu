#!/usr/bin/env python3
import ast
import importlib.util
import logging
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch


class LockTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('lock_credentials', ROOT / 'utils/lock_credentials.py')
        self.credentials = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.credentials)
        state = ast.parse((ROOT / 'src/services/state.py').read_text())
        request, = (node for node in state.body if isinstance(node, ast.FunctionDef) and node.name == 'request_lock')
        self.locked = SimpleNamespace(value=False)
        self.idle = SimpleNamespace(value=False)
        scope = dict(is_locked=self.locked, is_idle_locked=self.idle,
                     has_local_password=self.credentials.has_local_password,
                     LOCK_UNAVAILABLE=self.credentials.LOCK_UNAVAILABLE,
                     logger=logging.getLogger('clover-lock-test'))
        exec(compile(ast.Module(body=[request], type_ignores=[]), '<request_lock>', 'exec'), scope)
        self.request = scope['request_lock']

    def test_password_states(self):
        for status, code, expected in [('P', 0, True), ('L', 0, False), ('NP', 0, False),
                                       ('P', 1, False), ('', 0, False)]:
            with self.subTest(status=status, code=code):
                result = subprocess.CompletedProcess([], code, stdout=f'desktop {status}')
                with patch.object(subprocess, 'run', return_value=result) as invoke:
                    self.assertIs(self.credentials.has_local_password(), expected)
                    self.assertEqual(invoke.call_args.args[0], ['/usr/bin/passwd', '-S'])
                    self.assertEqual(invoke.call_args.kwargs['env']['LC_ALL'], 'C')

    def test_rejected_lock_leaves_state_unlocked(self):
        for error in (OSError('no passwd'), subprocess.TimeoutExpired('passwd', 1)):
            with self.subTest(error=error):
                with patch.object(subprocess, 'run', side_effect=error), self.assertLogs('clover-lock-test'):
                    self.assertFalse(self.request(idle=True))
                self.assertFalse(self.locked.value)
                self.assertFalse(self.idle.value)

    def test_password_enabled_account_can_request_lock(self):
        result = subprocess.CompletedProcess([], 0, stdout='desktop P')
        with patch.object(subprocess, 'run', return_value=result):
            self.assertTrue(self.request(idle=True))
        self.assertTrue(self.locked.value)
        self.assertTrue(self.idle.value)


if __name__ == '__main__':
    ROOT = Path(sys.argv.pop(1)).resolve()
    unittest.main()
