#!/usr/bin/env python3
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader("display_hotplug_sync", str(ROOT / "bin/display-hotplug-sync"))
spec = importlib.util.spec_from_loader(loader.name, loader)
assert spec is not None
module = importlib.util.module_from_spec(spec)
loader.exec_module(module)


class DisplayHotplugSyncTests(unittest.TestCase):
    def test_virtual_outputs_are_left_to_their_owner(self):
        laptop = {"name": "eDP-1", "make": "Apple", "model": "Retina", "serial": "",
                  "fingerprint": "Apple|Retina", "mode": "3456x2234@120", "x": 0, "y": 0,
                  "scale": 2, "transform": 0}
        remote = {"name": "gliff-4242", "make": "", "model": "", "serial": "",
                  "fingerprint": "gliff-4242", "mode": "2560x1600@60", "x": 1728, "y": 0,
                  "scale": 2, "transform": 0}
        self.assertFalse(module.is_virtual(laptop))
        self.assertTrue(module.is_virtual(remote))
        # A built-in panel without EDID identity (Apple eDP-1 under Asahi) is
        # still physical: the connector name decides, or display-manager's
        # `virtual` flag derived from the kernel's DRM connectors when present.
        bare_laptop = {"name": "eDP-1", "make": "", "model": "", "serial": ""}
        self.assertFalse(module.is_virtual(bare_laptop))
        self.assertTrue(module.is_virtual({"name": "HEADLESS-1", "make": "", "model": "", "serial": ""}))
        self.assertFalse(module.is_virtual({"name": "HDMI-A-1", "make": "", "model": "", "serial": ""}))
        self.assertFalse(module.is_virtual({"name": "eDP-1"}))
        self.assertTrue(module.is_virtual(dict(bare_laptop, virtual=True)))
        self.assertFalse(module.is_virtual(dict(remote, virtual=False)))
        replies = {"state": [laptop, remote], "monitors": [{"name": "eDP-1"}, {"name": "gliff-4242"}]}
        original = module.run_json
        module.run_json = lambda command: replies["state" if "state" in command else "monitors"]
        try:
            current, active_names, connected = module.physical_state("display-manager")
        finally:
            module.run_json = original
        self.assertEqual([row["name"] for row in current], ["eDP-1"])
        self.assertEqual(active_names, {"eDP-1"})
        self.assertEqual(module.display_topology(connected), "Apple|Retina")
        plan = module.workspace_assignments(connected, 10, 5)
        self.assertEqual({rule["monitor"] for rule in plan}, {"eDP-1"})
        lua = module.rewrite_lua("", connected, plan)
        self.assertNotIn("gliff-4242", lua)

    def test_active_profile_display_map(self):
        profiles = {
            "activeProfileId": "desk",
            "profiles": [
                {"id": "other", "settings": {"displays": {"DP-1": {"x": 0}}}},
                {"id": "desk", "settings": {"displays": {"eDP-1": {"x": 1920, "scale": 2}}}},
            ],
        }
        self.assertEqual(module.active_display_map(profiles), {"eDP-1": {"x": 1920, "scale": 2}})

    def test_prefers_exact_physical_monitor_combination(self):
        current = [
            {"name": "eDP-1", "fingerprint": "BOE|Panel|ABC", "disabled": False},
            {"name": "HDMI-A-1", "fingerprint": "Dell|U2723QE|XYZ", "disabled": False},
        ]
        profiles = {"activeProfileId": "desk", "profiles": [{"id": "desk", "settings": {
            "displays": {"HDMI-A-1": {"x": 0}},
            "displayLayouts": {"BOE|Panel|ABC::Dell|U2723QE|XYZ": {
                "BOE|Panel|ABC": {"x": 0}, "Dell|U2723QE|XYZ": {"x": 1728}
            }}
        }}]}
        selected = module.active_display_map(profiles, current)
        self.assertEqual(selected["Dell|U2723QE|XYZ"]["x"], 1728)

    def test_merge_uses_saved_geometry_only_for_connected_monitors(self):
        current = [
            {"name": "eDP-1", "fingerprint": "BOE|Panel|ABC", "x": 0, "y": 0, "scale": 1, "mode": "preferred", "transform": 0, "mirror": "", "disabled": False},
            {"name": "HDMI-A-1", "x": 100, "y": 0, "scale": 1, "mode": "preferred", "transform": 0, "mirror": "", "disabled": True},
        ]
        saved = {
            "BOE|Panel|ABC": {"x": 1920, "y": 50, "scale": 2, "mode": "3456x2234@120", "transform": 0, "mirror": ""},
            "HDMI-A-1": {"x": 0, "y": 0, "scale": 1, "mode": "1920x1080@60", "transform": 0, "mirror": ""},
        }
        result = module.merge_layout(current, {"eDP-1"}, saved)
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0]["name"], "eDP-1")
        self.assertEqual(result[0]["x"], 1920)
        self.assertEqual(result[0]["y"], 50)
        self.assertEqual(result[0]["scale"], 2)
        self.assertFalse(result[0]["disabled"])

    def test_workspace_plan_follows_physical_order(self):
        displays = [
            {"name": "eDP-1", "x": 1920, "y": 0, "disabled": False},
            {"name": "HDMI-A-1", "x": 0, "y": 0, "disabled": False},
            {"name": "DP-1", "x": 0, "y": 0, "disabled": True},
        ]
        plan = module.workspace_assignments(displays, 10, 3)
        self.assertEqual([(r["workspace"], r["monitor"], r["default"]) for r in plan], [
            (1, "HDMI-A-1", True), (2, "HDMI-A-1", False), (3, "HDMI-A-1", False),
            (4, "eDP-1", True), (5, "eDP-1", False), (6, "eDP-1", False)])
        self.assertEqual(len(module.workspace_assignments(displays[:1], 7, 3)), 7)

    def test_rewrite_lua_drops_absent_monitor_and_keeps_other_settings(self):
        lua = "\n".join([
            "-- Generated by Omarchy Control Panel. Safe to delete.",
            "hl.config({ input = { sensitivity = 0.80 } })",
            "-- Display layout",
            'hl.monitor({ output = "eDP-1", mode = "3456x2234@120.00000", position = "0x0", scale = 2, transform = 0 })',
            'hl.monitor({ output = "HDMI-A-1", mode = "1920x1080@60.00000", position = "1728x0", scale = 1, transform = 0 })',
            "-- Workspace distribution by monitor topology",
            'hl.workspace_rule({ workspace = "1", monitor = "eDP-1", default = true, persistent = true })',
            'hl.workspace_rule({ workspace = "6", monitor = "HDMI-A-1", default = true, persistent = true })',
            'hl.unbind("SUPER + SHIFT + up")',
        ]) + "\n"
        displays = [{"name": "eDP-1", "mode": "3456x2234@120.00000", "x": 0, "y": 0, "scale": 2,
                     "transform": 0, "mirror": "", "disabled": False}]
        result = module.rewrite_lua(lua, displays, module.workspace_assignments(displays, 2, 5))
        self.assertNotIn("HDMI-A-1", result)
        self.assertIn("sensitivity = 0.80", result)
        self.assertIn('workspace = "2", monitor = "eDP-1", default = false', result)
        self.assertLess(result.index("-- Display layout"), result.index('hl.unbind("SUPER + SHIFT + up")'))
        # Idempotent: an up-to-date file is never rewritten (a rewrite reloads Hyprland).
        self.assertEqual(module.rewrite_lua(result, displays, module.workspace_assignments(displays, 2, 5)), result)

    def test_unsaved_overlapping_monitor_moves_flush_right(self):
        layout = [
            {"name": "eDP-1", "fingerprint": "eDP-1", "mode": "3456x2234@120", "x": 0, "y": 0, "scale": 2, "transform": 0, "disabled": False},
            {"name": "HDMI-A-1", "fingerprint": "LG|X|1", "mode": "1920x1080@60", "x": 500, "y": 0, "scale": 1, "transform": 0, "disabled": False},
        ]
        placed = module.place_unsaved(layout, {"eDP-1": {"x": 0}})
        self.assertEqual((placed[1]["x"], placed[1]["y"]), (1728, 0))
        self.assertEqual(placed[0]["x"], 0)

    def test_visuals_use_saved_or_palette_colors(self):
        displays = [{"name": "eDP-1", "x": 0, "y": 0}, {"name": "HDMI-A-1", "x": 1728, "y": 0}]
        visuals = module.workspace_visuals(displays, {"multiMonitorWorkspaces": 1, "monitorColors": {"HDMI-A-1": "red"}})
        self.assertEqual(visuals, {"1": {"monitor": "eDP-1", "colorRole": "accent"},
                                   "2": {"monitor": "HDMI-A-1", "colorRole": "red"}})


    def test_omarchy_blocks_parse_connected_rows_only(self):
        text = "\n".join([
            "0\teDP-1\tApple Computer Inc Apple Panel fd089739",
            "0\t\teDP-1",
            "2\tHDMI-A-1\tLG Electronics LG HDR QHD 102NTDV7Y202",
            "3\t\tgliff-4242",
            "garbage",
        ])
        self.assertEqual(module.omarchy_blocks(text), {"eDP-1": 0, "HDMI-A-1": 2})
        self.assertEqual(module.omarchy_blocks(None), {})

    def test_omarchy_visuals_follow_blocks(self):
        displays = [{"name": "eDP-1", "x": 0, "y": 0}, {"name": "HDMI-A-1", "x": 1728, "y": 0}]
        visuals = module.omarchy_visuals(displays, {"eDP-1": 0, "HDMI-A-1": 2},
                                         {"monitorColors": {"HDMI-A-1": "red"}})
        self.assertEqual(len(visuals), 20)
        self.assertEqual(visuals["1"], {"monitor": "eDP-1", "colorRole": "accent"})
        self.assertEqual(visuals["30"], {"monitor": "HDMI-A-1", "colorRole": "red"})
        self.assertNotIn("11", visuals)

    def sync_in(self, root, omarchy):
        """Run sync() against files in root with two settled monitors."""
        omarchy_path = root / "omarchy"
        (omarchy_path / "default/hypr").mkdir(parents=True)
        if omarchy:
            (omarchy_path / "default/hypr/monitor-workspaces.lua").write_text("-- blocks\n")
        laptop = {"name": "eDP-1", "fingerprint": "Apple|Panel|fd089739", "make": "Apple", "model": "Panel",
                  "serial": "fd089739", "mode": "3456x2234@120.00000", "x": 0, "y": 0, "scale": 2,
                  "transform": 0, "mirror": "", "disabled": False}
        lg = {"name": "HDMI-A-1", "fingerprint": "LG|HDR QHD|102", "make": "LG", "model": "HDR QHD",
              "serial": "102", "mode": "1920x1080@60.00000", "x": 1728, "y": 0, "scale": 1,
              "transform": 0, "mirror": "", "disabled": False}
        paths = {
            "profiles": root / "profiles.json",
            "prefs": root / "prefs.json",
            "lua": root / "control-panel.lua",
            "topology": root / "topology",
            "omarchy": omarchy_path,
            "blocks": root / "blocks",
        }
        paths["prefs"].write_text(json.dumps({"multiMonitorWorkspaces": 5}))
        paths["blocks"].write_text("0\teDP-1\tApple Panel\n2\tHDMI-A-1\tLG\n")
        paths["topology"].write_text(module.display_topology([laptop, lg]) + "\n")
        paths["lua"].write_text("\n".join([
            "-- Generated by Omarchy Control Panel. Safe to delete.",
            "-- Display layout",
            'hl.monitor({ output = "eDP-1", mode = "3456x2234@120.00000", position = "0x0", scale = 2, transform = 0 })',
            'hl.monitor({ output = "HDMI-A-1", mode = "1920x1080@60.00000", position = "1728x0", scale = 1, transform = 0 })',
            "-- Workspace distribution by monitor topology",
            'hl.workspace_rule({ workspace = "1", monitor = "eDP-1", default = true, persistent = true })',
            'hl.workspace_rule({ workspace = "6", monitor = "HDMI-A-1", default = true, persistent = true })',
            'hl.unbind("SUPER + SHIFT + up")',
        ]) + "\n")
        replies = {"state": [laptop, lg], "monitors": [{"name": "eDP-1"}, {"name": "HDMI-A-1"}]}
        original = module.run_json
        module.run_json = lambda command: replies["state" if "state" in command else "monitors"]
        try:
            report = module.sync(True, paths, "display-manager")
        finally:
            module.run_json = original
        return report, paths["lua"].read_text(), json.loads(paths["prefs"].read_text())

    def test_sync_leaves_workspaces_to_omarchy_blocks(self):
        with tempfile.TemporaryDirectory() as directory:
            report, lua, prefs = self.sync_in(Path(directory), omarchy=True)
        # The rules an older panel wrote are dropped; the monitors stay.
        self.assertTrue(report["luaChanged"])
        self.assertNotIn("hl.workspace_rule", lua)
        self.assertNotIn(module.WORKSPACE_MARKER, lua)
        self.assertIn('hl.monitor({ output = "HDMI-A-1"', lua)
        self.assertEqual(prefs["workspaceVisuals"]["21"]["monitor"], "HDMI-A-1")
        self.assertEqual(prefs["workspaceVisuals"]["6"]["monitor"], "eDP-1")
        self.assertNotIn("11", prefs["workspaceVisuals"])

    def test_sync_still_distributes_without_omarchy_blocks(self):
        with tempfile.TemporaryDirectory() as directory:
            report, lua, prefs = self.sync_in(Path(directory), omarchy=False)
        self.assertIn('hl.workspace_rule({ workspace = "6", monitor = "HDMI-A-1", default = true', lua)
        self.assertIn('hl.workspace_rule({ workspace = "5", monitor = "eDP-1"', lua)
        self.assertEqual(prefs["workspaceVisuals"]["6"]["monitor"], "HDMI-A-1")

    def test_rewrite_lua_handles_intermediate_scales_flag(self):
        base = "\n".join([
            "-- Generated by Omarchy Control Panel. Safe to delete.",
            "hl.config({ input = { sensitivity = 0.80 } })",
            "-- Display layout",
            'hl.monitor({ output = "eDP-1", mode = "3456x2234@120", position = "0x0", scale = 2, transform = 0 })',
            'hl.unbind("SUPER + SHIFT + up")',
        ]) + "\n"
        displays = [{"name": "eDP-1", "mode": "3456x2234@120", "x": 0, "y": 0, "scale": 1.5,
                     "transform": 0, "mirror": "", "disabled": False}]
        enabled = module.rewrite_lua(base, displays, [], intermediate_scales=True)
        self.assertIn(module.SCALE_CHECKS_LINE, enabled)
        self.assertLess(enabled.index(module.SCALE_CHECKS_LINE), enabled.index(module.DISPLAY_MARKER))
        self.assertEqual(enabled.count("disable_scale_checks"), 1)
        # Idempotent when rewritten again.
        self.assertEqual(module.rewrite_lua(enabled, displays, [], intermediate_scales=True), enabled)
        # Disabling removes the line cleanly.
        disabled = module.rewrite_lua(enabled, displays, [], intermediate_scales=False)
        self.assertNotIn("disable_scale_checks", disabled)

    def test_monitor_lines_and_overlay_color_match_canonical_hdr_lua(self):
        displays = [
            {"name": "eDP-1", "fingerprint": "Apple|Panel|1", "mode": "3456x2234@120", "x": 0, "y": 0, "scale": 2,
             "transform": 0, "mirror": "", "disabled": False},
            {"name": "HDMI-A-1", "fingerprint": "LG|HDR|2", "mode": "2560x1440@74.96", "x": 1728, "y": 0, "scale": 1.25,
             "transform": 0, "mirror": "", "disabled": False},
        ]
        color_store = {
            "LG|HDR|2": {"cm": "hdr", "bitdepth": 10, "sdrBrightness": 1.20, "sdrSaturation": 1.00, "sdrMaxLuminance": 200, "sdrEotf": "gamma22"}
        }
        overlaid = module.overlay_color(displays, color_store)
        lines = module.monitor_lines(overlaid)
        self.assertEqual(
            lines[0],
            'hl.monitor({ output = "eDP-1", mode = "3456x2234@120", position = "0x0", scale = 2, transform = 0 })'
        )
        self.assertEqual(
            lines[1],
            'hl.monitor({ output = "HDMI-A-1", mode = "2560x1440@74.96", position = "1728x0", scale = 1.25, transform = 0, bitdepth = 10, cm = "hdr", sdrbrightness = 1.2, sdrsaturation = 1, sdr_max_luminance = 200, sdr_eotf = "gamma22" })'
        )
        lua = module.rewrite_lua("-- Generated\n-- Display layout\n", overlaid, [])
        self.assertIn(module.HDR_COPY_LINE, lua)
        self.assertLess(lua.index(module.HDR_COPY_LINE), lua.index(module.DISPLAY_MARKER))
        sdr_lua = module.rewrite_lua(lua, displays, [])
        self.assertNotIn("keep_unmodified_copy", sdr_lua)


if __name__ == "__main__":
    unittest.main()
