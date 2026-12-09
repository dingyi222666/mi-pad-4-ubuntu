#!/usr/bin/env python3
import ast
import io
from pathlib import Path
import sys
import types
import unittest


UPSTREAM = Path(sys.argv.pop(1))


class CpuNameTest(unittest.TestCase):
    def cpu_name(self, files, architecture='aarch64'):
        source = ast.parse((UPSTREAM / 'hypryou/utils/system.py').read_text())
        name, = (node for node in source.body if isinstance(node, ast.FunctionDef) and node.name == 'get_cpu_name')

        def open_fixture(path, *args, **kwargs):
            if path not in files:
                raise FileNotFoundError(path)
            return io.StringIO(files[path])

        scope = dict(open=open_fixture, os=types.SimpleNamespace(uname=lambda: types.SimpleNamespace(machine=architecture)))
        exec(compile(ast.Module(body=[name], type_ignores=[]), '<get_cpu_name>', 'exec'), scope)
        return scope['get_cpu_name']()

    def test_arm_soc_without_model_name(self):
        self.assertEqual(self.cpu_name({'/proc/cpuinfo': 'processor : 0\nCPU part : 0x800\n',
                                        '/sys/devices/soc0/family': 'Snapdragon\n',
                                        '/sys/devices/soc0/machine': 'SDM660\n'}), 'Snapdragon SDM660')

    def test_existing_model_name_still_wins(self):
        self.assertEqual(self.cpu_name({'/proc/cpuinfo': 'model name\t: Intel Core CPU @ 2.00 GHz\n',
                                        '/sys/devices/soc0/machine': 'Other'}), 'Intel Core CPU')

    def test_architecture_without_readable_metadata(self):
        self.assertEqual(self.cpu_name({}), 'aarch64')


if __name__ == '__main__':
    unittest.main()
