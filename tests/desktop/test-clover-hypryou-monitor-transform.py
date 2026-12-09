#!/usr/bin/env python3
import ast
from pathlib import Path
import sys
from types import SimpleNamespace
import typing
import unittest


def method(path, class_name, method_name, scope):
    tree = ast.parse(path.read_text())
    cls = next(node for node in tree.body if isinstance(node, ast.ClassDef) and node.name == class_name)
    tree.body = [next(node for node in cls.body if isinstance(node, ast.FunctionDef) and node.name == method_name)]
    exec(compile(tree, str(path), 'exec'), scope)
    return scope[method_name]


class MonitorTransformTests(unittest.TestCase):
    def setUp(self):
        choices = [SimpleNamespace(value=str(value)) for value in range(8)]
        model = SimpleNamespace(get_n_items=choices.__len__, get_item=choices.__getitem__)
        self.selected = []
        dropdown = SimpleNamespace(get_model=lambda: model, set_selected=self.selected.append)
        row = SimpleNamespace(dropdown=dropdown)
        self.control = SimpleNamespace(set_current=lambda value: select_dropdown(row, value))

    def test_unconfigured_monitor_uses_live_transform(self):
        page = SimpleNamespace(transform=self.control, get_setting=lambda *_: None)
        for value in range(8):
            update_transform(page, {'transform': value})
        self.assertEqual(self.selected, list(range(8)))

    def test_pending_unrotated_choice_takes_precedence(self):
        page = SimpleNamespace(transform=self.control, get_setting=lambda *_: '0')
        update_transform(page, {'transform': 1})
        self.assertEqual(self.selected, [0])


if __name__ == '__main__':
    root = Path(sys.argv.pop(1)) / 'src/modules/settings'
    select_dropdown = method(root / 'base.py', 'DropdownRowTemplate', 'set_current', {'t': typing, 'DropdownItem': object})
    update_transform = method(root / 'monitors.py', 'MonitorsPage', 'update_transform', {'MonitorDict': dict})
    unittest.main()
