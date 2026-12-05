"""Exercise discovery and install selection without using a SketchUp profile."""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class EcosystemLayoutTest(unittest.TestCase):
    def setUp(self):
        workspace = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="mcp-layout-")))
        self.repo = workspace / "Plugin-MCP-Sket"
        self.caller = workspace
        self.target = workspace / "isolated target"
        self.target.mkdir()
        self.make_installer(self.repo, "hub")
        for name in ("stress-test", "bom"):
            self.make_installer(self.repo / "plugins" / name, name)
        self.make_installer(self.repo / "plugins" / "bom" / "nested", "nested")
        self.make_installer(self.repo / "templates" / "example", "template")
        self.make_installer(self.repo / "legacy-plugin", "legacy")
        self.make_installer(workspace / "old-sibling", "sibling")
        self.entry = self.repo / "scripts" / "install_ecosystem.py"
        shutil.copyfile(ROOT / "scripts" / self.entry.name, self.entry)

    def make_installer(self, path: Path, name: str):
        script = path / "scripts" / "install_local.py"
        script.parent.mkdir(parents=True)
        script.write_text(
            "import argparse\n"
            "from pathlib import Path\n"
            "parser = argparse.ArgumentParser()\n"
            "parser.add_argument('--target', required=True, type=Path)\n"
            "parser.add_argument('--version')\n"
            "args = parser.parse_args()\n"
            f"(args.target / {name!r}).write_text(args.version or '', encoding='utf-8')\n",
            encoding="utf-8",
        )

    def run_installer(self, *args: str, check: bool = True):
        return subprocess.run(
            [sys.executable, str(self.entry), *args],
            cwd=self.caller,
            capture_output=True,
            text=True,
            check=check,
        )

    def test_read_only_inventory_stays_inside_repository_plugins(self):
        result = self.run_installer("--list")
        self.assertEqual(
            result.stdout.splitlines(),
            [
                "hub\tscripts/install_local.py",
                "bom\tplugins/bom/scripts/install_local.py",
                "stress-test\tplugins/stress-test/scripts/install_local.py",
            ],
        )
        self.assertEqual(list(self.target.iterdir()), [])

    def test_selected_installer_receives_target_and_version(self):
        result = self.run_installer("--plugin", "stress-test", "--version", "2027", "--target", self.target.name)
        self.assertIn("ECOSYSTEM_INSTALL_VERIFIED_OK", result.stdout)
        self.assertEqual([path.name for path in self.target.iterdir()], ["stress-test"])
        self.assertEqual((self.target / "stress-test").read_text(encoding="utf-8"), "2027")

    def test_unknown_plugin_is_rejected_before_install(self):
        result = self.run_installer("--plugin", "old-sibling", "--target", str(self.target), check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("old-sibling", result.stderr)
        self.assertEqual(list(self.target.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
