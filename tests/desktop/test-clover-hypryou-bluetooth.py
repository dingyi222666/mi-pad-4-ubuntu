#!/usr/bin/env python3
import ast
from pathlib import Path
import sys
from types import SimpleNamespace
import typing as t
import unittest

import gi

gi.require_version('Gtk', '4.0')
from gi.repository import GObject, Gtk


class Adapter(GObject.Object):
    powered = GObject.Property(type=bool, default=False)
    discovering = GObject.Property(type=bool, default=False)

    def get_powered(self):
        return self.powered

    def set_powered(self, enabled):
        self.powered = enabled

    def get_discovering(self):
        return self.discovering

    def start_discovery(self):
        self.discovering = True

    def stop_discovery(self):
        self.discovering = False


class Bluetooth(GObject.Object):
    adapters = GObject.Property(type=object)
    devices = GObject.Property(type=object)

    def get_adapter(self):
        return self.adapters

    def get_devices(self):
        return self.devices or ()

    def get_is_powered(self):
        return bool(self.adapters and self.adapters.powered)

    def get_is_connected(self):
        return False


class Row(Gtk.Box):
    def __init__(self, *_args, **kwargs):
        super().__init__(**kwargs)

    def destroy(self):
        pass


class Management(Row):
    def __init__(self, *_args):
        super().__init__()
        self.state = Gtk.Label()
        self.icon = Gtk.Label()

    def set_activated(self, activated):
        self.activated = activated


def classes(path, names, scope):
    tree = ast.parse(path.read_text())
    tree.body = [node for node in tree.body if isinstance(node, ast.ClassDef) and node.name in names]
    assert {node.name for node in tree.body} == set(names)
    exec(compile(tree, str(path), 'exec'), scope)


class BluetoothTests(unittest.TestCase):
    def setUp(self):
        self.manager = Bluetooth()
        get_default = SimpleNamespace(get_default=lambda: self.manager)
        SETTING_SCOPE['bluetooth'] = SIDEBAR_SCOPE['bluetooth'] = get_default

    def test_controls_recover_on_adapter_appearance_and_removal(self):
        toggle = SETTING_SCOPE['BluetoothToggle']()
        self.addCleanup(toggle.destroy)
        self.assertFalse(toggle.get_sensitive())
        toggle.on_click()
        self.assertFalse(toggle.switch.get_active())
        adapter = Adapter()
        self.manager.adapters = adapter
        self.assertTrue(toggle.get_sensitive())
        self.assertFalse(toggle.discover.get_sensitive())
        toggle.on_discover()
        self.assertFalse(adapter.get_discovering())
        adapter.set_powered(True)
        self.assertTrue(toggle.switch.get_active())
        self.assertTrue(toggle.discover.get_sensitive())
        toggle.on_discover()
        self.assertEqual(toggle.discover_icon.get_label(), 'cancel')
        self.manager.adapters = None
        adapter.start_discovery()
        self.assertEqual(toggle.discover_icon.get_label(), 'search')
        self.assertFalse(toggle.get_sensitive())
        self.assertFalse(toggle.switch.get_active())

    def test_open_device_list_updates_without_reopening(self):
        listing = SETTING_SCOPE['BluetoothList']()
        self.addCleanup(listing.destroy)
        self.assertEqual(listing.status.get_label(), 'Bluetooth not available')
        adapter = Adapter()
        self.manager.adapters = adapter
        self.assertEqual(listing.status.get_label(), 'Bluetooth is off')
        adapter.set_powered(True)
        self.assertIn('No devices found', listing.status.get_label())
        adapter.start_discovery()
        self.assertIn('Scanning', listing.status.get_label())
        self.manager.devices = [SimpleNamespace(get_address=lambda: 'fixture')]
        self.assertEqual(set(listing.items), {'fixture'})
        self.assertFalse(listing.status.get_visible())
        self.manager.devices = []
        self.assertIn('Scanning', listing.status.get_label())
        adapter.stop_discovery()
        self.assertIn('No devices found', listing.status.get_label())
        self.manager.adapters = None
        adapter.start_discovery()
        self.assertFalse(listing.items)
        self.assertTrue(listing.status.get_visible())
        self.assertEqual(listing.status.get_label(), 'Bluetooth not available')

    def test_sidebar_does_not_toggle_absent_adapter(self):
        button = SIDEBAR_SCOPE['BluetoothButton']()
        self.addCleanup(button.destroy)
        button.toggle_bluetooth()
        self.assertEqual(button.state.get_label(), 'Unavailable')
        adapter = Adapter()
        self.manager.adapters = adapter
        button.toggle_bluetooth()
        self.assertTrue(adapter.get_powered())
        self.manager.adapters = None
        self.assertFalse(button.activated)
        self.assertEqual(button.state.get_label(), 'Unavailable')


if __name__ == '__main__':
    root = Path(sys.argv.pop(1)) / 'src/modules'
    SETTING_SCOPE = dict(gtk=Gtk, t=t, RowTemplate=Row, BluetoothDevice=Row,
                         widget=SimpleNamespace(Switch=Gtk.Switch, Icon=lambda label: Gtk.Label(label=label)))
    SIDEBAR_SCOPE = dict(t=t, ManagementButton=Management)
    classes(root / 'settings/bluetooth.py', ('BluetoothToggle', 'BluetoothList'), SETTING_SCOPE)
    classes(root / 'sidebar/management.py', ('BluetoothButton',), SIDEBAR_SCOPE)
    unittest.main()
