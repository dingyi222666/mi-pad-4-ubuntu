import argparse
import ast
from math import ceil
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import Mock


HYPRYOU_ROOT = None


def method(path, class_name, name, **scope):
    tree = ast.parse((HYPRYOU_ROOT / path).read_text())
    definition, = (node for node in tree.body if isinstance(node, ast.ClassDef) and node.name == class_name)
    implementation, = (node for node in definition.body if isinstance(node, ast.FunctionDef) and node.name == name)
    exec(compile(ast.Module(body=[implementation], type_ignores=[]), str(path), 'exec'), scope)
    return scope[name]


class BrightnessUiTest(unittest.TestCase):
    def test_manual_control_releases_automatic_mode_only_for_internal_panel(self):
        events = []
        settings = SimpleNamespace(get=lambda key: True, set=lambda *args: events.append(args))
        panel = SimpleNamespace(set_brightness=lambda *args: events.append(args))
        other = SimpleNamespace(set_brightness=lambda *args: events.append(args))
        manager = SimpleNamespace(auto_brightness=SimpleNamespace(device=panel))
        brightness = method('src/services/backlight.py', 'BacklightDeviceView', 'set_brightness',
                            Settings=lambda: settings, get_backlight_manager=lambda: manager,
                            CLOVER_AUTO_BRIGHTNESS='clover.auto_brightness')
        brightness(SimpleNamespace(_device=panel, view_id=100), 0)
        brightness(SimpleNamespace(_device=other, view_id=200), 0)
        self.assertEqual(events, [('clover.auto_brightness', False), (1, 100), (0, 200)])

    def test_automatic_source_is_tagged_but_keeps_other_brightness_views_current(self):
        view = SimpleNamespace(view_id=100, notify=Mock())
        forward = method('src/services/backlight.py', 'BacklightDeviceView', '_on_changed_external',
                         AUTOMATIC_BRIGHTNESS_SOURCE=-2)
        forward(view, 1000, 100)
        view.notify.assert_not_called()
        forward(view, 1200, -2)
        forward(view, 1400, 201)
        self.assertEqual([call.args for call in view.notify.call_args_list], [
            ('changed-external', 1200), ('changed-external-origin', 1200, True),
            ('changed-external', 1400), ('changed-external-origin', 1400, False),
        ])

    def test_ambient_steps_refresh_popup_without_revealing_or_rearming_it(self):
        visibility = Mock(return_value=False)
        popup = SimpleNamespace(device=SimpleNamespace(max_brightness=4095), max=512, scale=Mock(),
                                scale_handler=42, update_percent=Mock(), reveal=Mock(),
                                un_reveal=Mock(), revealed=True)
        update = method('src/modules/popups.py', 'BrightnessPopup', 'update_scale_value',
                        ceil=ceil, opened_windows=SimpleNamespace(is_visible=visibility))
        for step in (900, 940, 980):
            update(popup, step, automatic=True)
        popup.scale.set_value.assert_called_with(ceil(980 / 4095 * 512))
        self.assertEqual(popup.scale.handler_block.call_count, 3)
        self.assertEqual(popup.scale.handler_unblock.call_count, 3)
        self.assertEqual(popup.update_percent.call_count, 3)
        popup.reveal.assert_not_called()
        popup.un_reveal.assert_not_called()
        visibility.assert_not_called()
        update(popup, 1200, automatic=False)
        popup.reveal.assert_called_once_with()
        visibility.return_value = True
        update(popup, 1500, automatic=False)
        popup.un_reveal.assert_called_once_with()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--hypryou-root', required=True, type=Path)
    options, remaining = parser.parse_known_args()
    HYPRYOU_ROOT = options.hypryou_root
    unittest.main(argv=[sys.argv[0], *remaining])
