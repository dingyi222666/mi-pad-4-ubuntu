#!/usr/bin/env python3
import importlib.util
import logging
import os
from pathlib import Path
import shutil
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from gi.repository import Gio, GLib


class StylesheetTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.css = self.root / 'style.css'
        self.calls = []
        config = SimpleNamespace(
            styles_output=str(self.css), main_scss='', scss_variables='',
            TEMP_DIR=str(self.root), color_templates=str(self.root), Settings=None,
        )
        logger = logging.getLogger('hypryou-css-test')
        modules = {
            'config': config,
            'repository': SimpleNamespace(gtk=SimpleNamespace(Widget=object), gdk=None, gio=Gio, glib=GLib),
            'src.variables': SimpleNamespace(Globals=SimpleNamespace()),
            'utils.logger': SimpleNamespace(logger=logger),
        }
        spec = importlib.util.spec_from_file_location('clover_styles', SOURCE)
        self.styles = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, modules):
            spec.loader.exec_module(self.styles)
        self.styles.generate_scss_variables = lambda: None

    def compile(self, name, source):
        scss = self.root / f'{name}.scss'
        scss.write_text(source)
        self.styles.main_scss = str(scss)
        self.styles.compile_scss(lambda: self.calls.append(name))

    def wait(self, completed=lambda: True):
        context = GLib.MainContext.default()
        deadline = time.monotonic() + 8
        while (not completed() or any(self.root.glob('.style-*.css'))) and time.monotonic() < deadline:
            while context.pending():
                context.iteration(False)
            time.sleep(0.01)
        self.assertTrue(completed())
        self.assertEqual(list(self.root.glob('.style-*.css')), [])

    def test_success_writes_css_and_notifies(self):
        self.compile('valid', '.settings { background-color: #191112; }')
        self.wait()
        self.assertIn('#191112', self.css.read_text())
        self.assertEqual(self.calls, ['valid'])

    def test_startup_refreshes_cached_style_from_the_installed_assets(self):
        original = 'button { border: 1px solid white; }\n'
        self.css.write_text(original)
        source = self.root / 'updated.scss'
        source.write_text('button { border: none; }')
        self.styles.main_scss = str(source)
        self.styles.gtk = SimpleNamespace(
            CssProvider=lambda: SimpleNamespace(load_from_path=lambda path: self.calls.append(Path(path).read_text())),
            StyleContext=SimpleNamespace(add_provider_for_display=lambda *_: None),
            STYLE_PROVIDER_PRIORITY_USER=800,
        )
        self.styles.gdk = SimpleNamespace(Display=SimpleNamespace(get_default=lambda: object()))
        self.styles.apply_css()
        self.assertEqual(self.calls, [original])
        self.wait(lambda: len(self.calls) == 2)
        self.assertIn('border: none', self.calls[-1])

    def test_sass_error_keeps_cache_and_skips_notification(self):
        original = '.settings { background-color: #191112; }\n'
        self.css.write_text(original)
        with self.assertLogs('hypryou-css-test', level='ERROR') as logs:
            self.compile('invalid', '@use "missing-colors";')
            self.wait(lambda: bool(logs.records))
        self.assertEqual(self.css.read_text(), original)
        self.assertEqual(self.calls, [])

    def test_older_compiler_cannot_replace_latest_result(self):
        sass = shutil.which('sass')
        self.assertIsNotNone(sass)
        launcher = self.root / 'sass'
        launcher.write_text(
            '#!/bin/sh\n'
            'for argument; do case "$argument" in */slow.scss) sleep 1 ;; esac; done\n'
            'exec "$CLOVER_TEST_SASS" "$@"\n'
        )
        launcher.chmod(0o700)
        with patch.dict(os.environ, CLOVER_TEST_SASS=sass, PATH=f'{self.root}:{os.environ["PATH"]}'):
            self.compile('slow', '.settings { background-color: #222222; }')
            self.compile('latest', '.settings { background-color: #333333; }')
            self.wait()
        self.assertIn('#333333', self.css.read_text())
        self.assertEqual(self.calls, ['latest'])


if __name__ == '__main__':
    SOURCE = Path(sys.argv.pop(1)).resolve()
    unittest.main()
