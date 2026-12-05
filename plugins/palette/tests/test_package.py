import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"


class RbzTests(unittest.TestCase):
    def test_build_reproducible_rbz_with_exact_extension_tree(self):
        with tempfile.TemporaryDirectory() as folder:
            first = Path(folder) / "first.rbz"
            second = Path(folder) / "second.rbz"
            for archive in (first, second):
                subprocess.run(
                    [sys.executable, "scripts/build_rbz.py", "--output", str(archive)],
                    cwd=ROOT,
                    check=True,
                    capture_output=True,
                )
            expected = sorted(path.relative_to(SRC).as_posix() for path in SRC.rglob("*") if path.is_file())
            with zipfile.ZipFile(first) as archive:
                self.assertIsNone(archive.testzip())
                self.assertEqual(sorted(archive.namelist()), expected)
                self.assertEqual(archive.namelist()[0], "palette_craft_su.rb")
                for required_member in (
                    "palette_craft_su/main.rb",
                    "palette_craft_su/core/selection_context.rb",
                    "palette_craft_su/core/role_mapper.rb",
                    "palette_craft_su/core/color_harmony.rb",
                    "palette_craft_su/core/grain_engine.rb",
                    "palette_craft_su/core/material_engine.rb",
                    "palette_craft_su/core/snapshot_manager.rb",
                    "palette_craft_su/core/spec_exporter.rb",
                    "palette_craft_su/core/preset_store.rb",
                    "palette_craft_su/core/texture_generator.rb",
                    "palette_craft_su/core/ecosystem_bridge.rb",
                    "palette_craft_su/data/presets.json",
                    "palette_craft_su/data/production_catalog.json",
                    "palette_craft_su/ui/web/index.html",
                    "palette_craft_su/ui/web/color_science.js",
                ):
                    self.assertIn(required_member, archive.namelist())
                for member in archive.namelist():
                    source = (SRC / member).read_bytes()
                    if Path(member).suffix != ".png":
                        self.assertFalse(source.startswith(b"\xef\xbb\xbf"), f"BOM found in {member}")
                        self.assertNotIn(b"\r\n", source, f"CRLF found in {member}")
                    self.assertEqual(archive.read(member), source, member)
            self.assertEqual(hashlib.sha256(first.read_bytes()).digest(), hashlib.sha256(second.read_bytes()).digest())

    def test_install_local_copies_all_runtime_files_to_target(self):
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder)
            expected = sorted(path.relative_to(SRC).as_posix() for path in SRC.rglob("*") if path.is_file())
            proc = subprocess.run(
                [sys.executable, "scripts/install_local.py", "--target", str(target)],
                cwd=ROOT,
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertIn(f"Installed and verified {len(expected)} files", proc.stdout)
            installed = sorted(path.relative_to(target).as_posix() for path in target.rglob("*") if path.is_file())
            self.assertEqual(installed, expected)
            self.assertTrue((target / "palette_craft_su.rb").is_file())
            for member in expected:
                source = (SRC / member).read_bytes()
                if Path(member).suffix in {".rb", ".html", ".js", ".css", ".json"}:
                    source = source.replace(b"\r\n", b"\n")
                self.assertEqual((target / member).read_bytes(), source, member)


if __name__ == "__main__":
    unittest.main()
