"""
What: Unit tests for the checker: output parsers, the topgrade.toml → category
      mapping, custom checks, and the state file a run writes.
Why: The checker runs unattended; a parser that silently returns nothing would
     show "up to date" when it is not.
Design notes: Standard library unittest; the checker has no .py suffix, so it
     is loaded with SourceFileLoader. Commands are never run here: `which` and
     the fisher probe are injected, and run_category tests use custom
     "command" checks that only echo.
Run: `make test` (or `python3 -m unittest discover -s tests`).
"""

import importlib.machinery
import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True  # keep __pycache__ out of package/

ROOT = Path(__file__).resolve().parent.parent
CHECKER = ROOT / "package" / "contents" / "code" / "topgrade-tray-check"
FIX = Path(__file__).resolve().parent / "fixtures"

loader = importlib.machinery.SourceFileLoader("tt_check", str(CHECKER))
spec = importlib.util.spec_from_loader("tt_check", loader)
tc = importlib.util.module_from_spec(spec)
loader.exec_module(tc)


def which_of(*present):
    return lambda name: f"/usr/bin/{name}" if name in present else None


class Parsers(unittest.TestCase):
    def test_arrows(self):
        items = tc.parse_arrows((FIX / "checkupdates.txt").read_text())
        self.assertEqual(items[0], {"name": "firefox", "current": "158.0-1", "new": "161.0-1"})
        self.assertEqual(len(items), 2)

    def test_arrows_ignores_noise(self):
        self.assertEqual(tc.parse_arrows(":: Searching AUR for updates...\n\n"), [])

    def test_zypper_packages_only(self):
        items = tc.parse_zypper((FIX / "zypper.xml").read_text())
        self.assertEqual(items, [{"name": "openSUSE-build-key", "current": "1.0-68.1", "new": "1.0-69.1"}])

    def test_zypper_empty(self):
        self.assertEqual(tc.parse_zypper(""), [])

    def test_mise_skips_never_installed(self):
        items = tc.parse_mise((FIX / "mise.json").read_text())
        self.assertEqual(items, [{"name": "aqua:anomalyco/opencode", "current": "2.4.0", "new": "2.4.1"}])

    def test_flatpak(self):
        items = tc.parse_flatpak((FIX / "flatpak.txt").read_text())
        self.assertEqual([i["name"] for i in items], ["org.mozilla.firefox", "com.example.App"])
        self.assertEqual(items[0]["new"], "146.0")

    def test_fwupd_only_devices_with_releases(self):
        items = tc.parse_fwupd((FIX / "fwupd.json").read_text())
        self.assertEqual(items, [{"name": "System Firmware", "current": "1.0", "new": "1.2"}])

    def test_aur_warning_only_is_not_a_failure(self):
        self.assertIsNone(tc.aur_failed(1, "", "warning: mypkg: not in the AUR\n"))
        self.assertIsNone(tc.aur_failed(1, "", ""))

    def test_aur_error_is_a_failure(self):
        self.assertEqual(tc.aur_failed(1, "", "error: could not connect\n"), "error: could not connect")

    def test_version_tuple(self):
        self.assertGreater(tc.version_tuple("1.3.1"), tc.version_tuple("1.3.0"))
        self.assertEqual(tc.version_tuple("1.1.1-rc5"), (1, 1, 1))


class Plan(unittest.TestCase):
    def ids(self, config, custom=None, which=which_of(), fisher=False):
        return [(c["id"], c["label"]) for c in tc.plan(config, custom or {}, which=which, has_fisher=lambda: fisher)]

    def test_arch_system(self):
        got = self.ids({"misc": {"only": ["system"]}}, which=which_of("pacman"))
        self.assertEqual(got, [("pacman", "System packages"), ("aur", "AUR")])

    def test_opensuse_system(self):
        got = self.ids({"misc": {"only": ["system"]}}, which=which_of("zypper"))
        self.assertEqual(got, [("zypper", "System packages")])

    def test_unknown_distro_is_na(self):
        cats = tc.plan({"misc": {"only": ["system"]}}, {}, which=which_of(), has_fisher=lambda: False)
        self.assertEqual(cats[0]["note"], "no check for this distro yet")

    def test_missing_tools_are_skipped(self):
        got = self.ids({"misc": {"only": ["flatpak", "mise", "firmware"]}}, which=which_of("mise"))
        self.assertEqual(got, [("mise", "mise tools")])

    def test_omarchy_post_command(self):
        got = self.ids({"misc": {"only": ["flatpak", "shell"]}, "post_commands": {"Omarchy": "omarchy update"}},
                       which=which_of("flatpak", "pacman"))
        self.assertEqual(got, [("pacman", "System packages"), ("aur", "AUR"), ("flatpak", "Flatpak"), ("mise", "mise tools"),
                               ("na:shell", "Fish plugins")])

    def test_shell_note_follows_fisher(self):
        cats = tc.plan({"misc": {"only": ["shell"]}}, {}, which=which_of(), has_fisher=lambda: False)
        self.assertEqual(cats[0]["note"], "fisher not installed")
        cats = tc.plan({"misc": {"only": ["shell"]}}, {}, which=which_of(), has_fisher=lambda: True)
        self.assertEqual(cats[0]["note"], "no preview")

    def test_custom_command_with_and_without_check(self):
        config = {"misc": {"only": ["custom_commands"]}, "commands": {"Voxtype": "voxtype-install.fish", "Other": "x"}}
        custom = {"Voxtype": {"type": "github-release", "repo": "a/b", "version_command": "b --version"}}
        cats = tc.plan(config, custom, which=which_of(), has_fisher=lambda: False)
        self.assertEqual(cats[0]["id"], "custom:Voxtype")
        self.assertEqual(cats[1], {"id": "na:Other", "label": "Other", "note": "command, no check in checks.toml"})

    def test_no_only_list(self):
        cats = tc.plan({}, {}, which=which_of(), has_fisher=lambda: False)
        self.assertEqual(cats[0]["label"], "Other topgrade steps")


class Categories(unittest.TestCase):
    def test_custom_command_check(self):
        cat = {"id": "custom:My", "label": "My", "custom": {"type": "command", "command": "echo 'mytool 2.0 -> 2.1'"}}
        src = tc.run_category(cat)
        self.assertEqual((src["status"], src["items"]), ("updates", [{"name": "mytool", "current": "2.0", "new": "2.1"}]))

    def test_custom_unknown_type_is_error(self):
        src = tc.run_category({"id": "custom:X", "label": "X", "custom": {"type": "nope"}})
        self.assertEqual(src["status"], "error")

    def test_custom_missing_key_is_error(self):
        src = tc.run_category({"id": "custom:X", "label": "X", "custom": {"type": "command"}})
        self.assertEqual(src["status"], "error")
        self.assertIn("missing", src["error"])

    def test_na(self):
        src = tc.run_category({"id": "na:shell", "label": "Fish plugins", "note": "fisher not installed"})
        self.assertEqual((src["status"], src["note"]), ("na", "fisher not installed"))


class EndToEnd(unittest.TestCase):
    def test_run_writes_state(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            (d / "topgrade.toml").write_text('[misc]\nonly = ["custom_commands"]\n[commands]\n"My" = "x"\n')
            (d / "checks.toml").write_text('[checks."My"]\ntype = "command"\ncommand = "echo \'a 1 -> 2\'"\n')
            p = subprocess.run([sys.executable, str(CHECKER), "--config", str(d / "topgrade.toml"),
                                "--checks", str(d / "checks.toml"), "--state", str(d / "s.json")],
                               capture_output=True, text=True)
            self.assertEqual(p.returncode, 0, p.stderr)
            state = json.loads((d / "s.json").read_text())
            self.assertEqual((state["version"], state["status"], state["count"]), (2, "ok", 1))

    def test_missing_config_is_error_state(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            p = subprocess.run([sys.executable, str(CHECKER), "--config", str(d / "none.toml"), "--state", str(d / "s.json")],
                               capture_output=True, text=True)
            self.assertEqual(p.returncode, 1)
            self.assertEqual(json.loads((d / "s.json").read_text())["status"], "error")


if __name__ == "__main__":
    unittest.main()
