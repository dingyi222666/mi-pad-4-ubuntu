#!/usr/bin/env python3
import ast
from pathlib import Path
import sys
from types import SimpleNamespace
import typing
import unittest
from unittest.mock import Mock


def methods(file, class_name, names, **scope):
    tree = ast.parse((ROOT / file).read_text())
    cls = next(node for node in tree.body if isinstance(node, ast.ClassDef) and node.name == class_name)
    selected = [node for node in cls.body if isinstance(node, ast.FunctionDef) and node.name in names]
    assert len(selected) == len(names)
    scope['t'] = typing
    exec(compile(ast.Module(body=selected, type_ignores=[]), file, 'exec'), scope)
    return scope


class WifiUiTests(unittest.TestCase):
    primary = SimpleNamespace(WIFI='wifi', ETHERNET='ethernet', UNKNOWN='unknown')

    def test_primary_resets_for_absent_or_non_network_default_route(self):
        code = methods('services/network.py', 'Network', {'sync', 'update_icon'}, Primary=self.primary)
        for kind in (None, 'bridge', '802-3-ethernet'):
            with self.subTest(kind=kind):
                connection = None if kind is None else SimpleNamespace(get_connection_type=lambda: kind)
                client = SimpleNamespace(get_primary_connection=lambda: connection, get_activating_connection=lambda: None)
                network = SimpleNamespace(client=client, primary='wifi', notify=Mock(), icon=SimpleNamespace(value='old'),
                                          wifi=SimpleNamespace(icon='signal_wifi_off'))
                network.update_icon = lambda: code['update_icon'](network)
                code['sync'](network)
                self.assertEqual(network.primary, 'ethernet' if kind == '802-3-ethernet' else 'unknown')
                self.assertEqual(network.icon.value, 'cable' if kind == '802-3-ethernet' else 'signal_wifi_off')
                network.notify.assert_called_once_with('primary-changed')

    def test_disconnect_unmarks_previous_ap_and_reconnection_marks_it_again(self):
        code = methods('modules/settings/network.py', 'WifiList', {'on_active'})
        row = SimpleNamespace(set_is_active=Mock())
        wifi = SimpleNamespace(active_access_point=None, state='activated')
        page = SimpleNamespace(wifi=wifi, _last_active_ap=('fixture', row), items={'fixture': row},
                               reorder_child_after=Mock(), set_active_description=Mock())
        code['on_active'](page)
        row.set_is_active.assert_called_once_with(False)
        self.assertIsNone(page._last_active_ap)
        wifi.active_access_point = SimpleNamespace(ssid='fixture')
        code['on_active'](page)
        row.set_is_active.assert_called_with(True)
        self.assertEqual(page._last_active_ap, ('fixture', row))
        page.set_active_description.assert_called_once_with('activated')

    def test_quick_toggle_can_restore_radio_without_a_default_route(self):
        network = SimpleNamespace(primary='unknown', wifi=SimpleNamespace(enabled=False, active_access_point=None))
        code = methods('modules/sidebar/management.py', 'InternetButton', {'on_update', 'toggle_wifi'},
                       Primary=self.primary, get_network=lambda: network)
        button = SimpleNamespace(state=SimpleNamespace(set_label=Mock()), set_activated=Mock())
        code['on_update'](button)
        button.state.set_label.assert_called_with('Off')
        code['toggle_wifi'](button)
        self.assertTrue(network.wifi.enabled)
        code['on_update'](button)
        button.state.set_label.assert_called_with('Disconnected')
        network.primary = 'ethernet'
        code['on_update'](button)
        button.state.set_label.assert_called_with('Ethernet')


if __name__ == '__main__':
    ROOT = Path(sys.argv.pop(1)).resolve() / 'src'
    unittest.main()
