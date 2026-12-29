"""Regression: the 3-finger swipe must cycle existing workspaces.

A bare "+1" made Hyprland create a new numbered workspace on every swipe,
so windows ended up on workspaces like 261 and 264.
"""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import unittest

PROJECT = Path(__file__).resolve().parents[1]
SCRIPT = PROJECT / 'bin/sync-gestures-file.py'


def generate(*extra):
    with tempfile.TemporaryDirectory(prefix='cp-swipe-') as folder:
        root = Path(folder)
        (root / 'input.lua').write_text('-- input\n')
        output = root / 'control-panel-gestures.lua'
        subprocess.run(['python3', str(SCRIPT), '--enabled', 'true', '--no-reload',
                        '--input', str(root / 'input.lua'), '--output', str(output),
                        *extra],
                       check=True, capture_output=True, text=True, timeout=30)
        return output.read_text()


def swipe_targets(text):
    return re.findall(r'ocp_swipe\("([^"]+)"\)', text)


class SwipeWorkspaceTargetsTest(unittest.TestCase):
    def test_defaults_cycle_existing_workspaces(self):
        text = generate()
        self.assertEqual(swipe_targets(text), ['e+1', 'e-1'])
        self.assertNotIn('quickview', text.lower())
        self.assertNotIn('SUPER + SHIFT + up', text)
        self.assertNotIn('direction = "up"', text)

    def test_bare_relative_targets_are_rewritten(self):
        self.assertEqual(swipe_targets(generate('--left', '+1', '--right', '-1')), ['e+1', 'e-1'])

    def test_explicit_existing_targets_are_kept(self):
        self.assertEqual(swipe_targets(generate('--left', 'e-1', '--right', 'e+1')), ['e-1', 'e+1'])

    def test_monitor_relative_targets_are_kept(self):
        # "Swipe also goes to empty workspaces": r±1, like Omarchy's gesture.
        self.assertEqual(swipe_targets(generate('--left', 'r+1', '--right', 'r-1')), ['r+1', 'r-1'])

    def test_core_prefixes_every_target_with_e_or_r(self):
        source = (PROJECT / 'desktop/Core.qml').read_text()
        self.assertIn('var kind = saved.swipeEmpty === false ? "e" : "r"', source)
        targets = [l for l in source.splitlines() if re.search(r'var (left|right)Target = ', l)]
        self.assertEqual(len(targets), 2)
        for line in targets:
            self.assertRegex(line, r'= kind \+ ', line.strip())

    def test_omarchy_default_swipes_are_unset_only_when_loaded(self):
        text = generate()
        guard = text.index('if package.loaded["default.hypr.gestures"] then')
        end = text.index('\nend\n', guard)
        for direction in ('left', 'right'):
            unset = f'hl.gesture({{ fingers = 3, direction = "{direction}", action = "unset" }})'
            self.assertEqual(text.count(unset), 1)
            self.assertTrue(guard < text.index(unset) < end)
            self.assertGreater(text.index(f'direction = "{direction}", action = ocp_swipe('), end)

    def test_unchanged_file_is_not_rewritten(self):
        with tempfile.TemporaryDirectory(prefix='cp-swipe-') as folder:
            root = Path(folder)
            (root / 'input.lua').write_text('-- input\n')
            output = root / 'control-panel-gestures.lua'
            command = ['python3', str(SCRIPT), '--enabled', 'true', '--no-reload',
                       '--input', str(root / 'input.lua'), '--output', str(output)]
            subprocess.run(command, check=True, timeout=30)
            os.utime(output, (1, 1))
            subprocess.run(command, check=True, timeout=30)
            self.assertEqual(output.stat().st_mtime, 1)

    def test_natural_scroll_toggle_updates_the_swipe(self):
        source = (PROJECT / 'desktop/Core.qml').read_text()
        body = source.split('function setNaturalScroll(', 1)[1].split('\n  }\n', 1)[0]
        self.assertIn('if (saved.swipe3) syncGesturesFile()', body)

    def test_generated_lua_is_required_exactly_once(self):
        for start, added in (('-- config\n', 1),
                             ('-- require("control-panel")\n', 1),
                             ('require("control-panel")\n', 0),
                             ('require("hypr.control-panel")\n', 0),
                             ("  require 'hypr.control-panel'\n", 0),
                             ('require("hypr.control-panel-gestures")\n', 1)):
            with self.subTest(start=start), tempfile.TemporaryDirectory(prefix='cp-req-') as folder:
                root = Path(folder)
                real = root / 'dotfiles.lua'
                real.write_text(start)
                link = root / 'hyprland.lua'
                link.symlink_to(real)
                for content in ('-- a', '-- a', '-- b'):
                    subprocess.run(['bash', str(PROJECT / 'write-lua-atomic.sh'),
                                    str(root / 'control-panel.lua'), content], check=True, timeout=30)
                self.assertTrue(link.is_symlink())
                self.assertTrue(real.read_text().startswith(start))
                self.assertEqual(real.read_text().count('pcall(require, "hypr.control-panel")'), added)


if __name__ == '__main__':
    unittest.main()
