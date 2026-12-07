"""Verify setup_forma.py check and installation validation."""

import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


CADOPS_ROOT = Path(__file__).resolve().parents[1]
SETUP_SCRIPT = CADOPS_ROOT / "scripts" / "setup_forma.py"
DEFAULT_INSTALL_DIR = Path(os.environ.get("LOCALAPPDATA", "")) / "Luciansvon" / "forma"


class SetupFormaTest(unittest.TestCase):
    def test_check_passes_when_valid_install_present(self):
        if not (DEFAULT_INSTALL_DIR / "bin" / "forma.exe").is_file():
            self.skipTest("forma.exe not installed in default LOCALAPPDATA")
        res = subprocess.run(
            [sys.executable, str(SETUP_SCRIPT), "--check", "--install-dir", str(DEFAULT_INSTALL_DIR)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        self.assertIn("FORMA_SETUP_OK", res.stdout)

    def test_check_fails_when_missing_or_digest_mismatched(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing = subprocess.run(
                [sys.executable, str(SETUP_SCRIPT), "--check", "--install-dir", str(root)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(missing.returncode, 0)

            bin_dir = root / "bin"
            bin_dir.mkdir(parents=True)
            (bin_dir / "forma.exe").write_bytes(b"MZ_FAKE_FORMA")
            (bin_dir / "forma-mcp.exe").write_bytes(b"MZ_FAKE_MCP")
            (bin_dir / "LICENSE").write_text("GPL", encoding="utf-8")
            (bin_dir / "README-LICENSE.txt").write_text("GPL", encoding="utf-8")
            (bin_dir / "manifest.json").write_text(
                json.dumps(
                    {
                        "schema_version": 1,
                        "version": "0.4.5",
                        "binaries": {
                            "forma.exe": {"sha256": "a" * 64},
                            "forma-mcp.exe": {"sha256": "b" * 64},
                        },
                    }
                ),
                encoding="utf-8",
            )
            mismatch = subprocess.run(
                [sys.executable, str(SETUP_SCRIPT), "--check", "--install-dir", str(root)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(mismatch.returncode, 0)
            self.assertIn("mismatch", (mismatch.stdout + mismatch.stderr).lower())


if __name__ == "__main__":
    unittest.main()
